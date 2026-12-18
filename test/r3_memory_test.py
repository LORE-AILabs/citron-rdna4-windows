"""Portable tests: synthetic DRM counters and native traces, not GPU evidence."""
import contextlib
import io
import json
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "diagnostics"))
import r3_memory as r3

PDEV = "selected-device"
MIB = r3.MIB


def client(vram="8 MiB", gtt="2 MiB", pdev=PDEV):
    return {"drm-pdev": pdev, "drm-resident-vram": vram, "drm-memory-gtt": gtt}


def sample(phase, stamp, clients=None, used=1024*MIB):
    return {"phase": phase, "monotonic_s": stamp, "vram_used": used,
            "vram_total": 16*1024*MIB, "gtt_used": 4*MIB, "gtt_total": 32*1024*MIB,
            "rss_kib": 20, "drm_clients": clients if clients is not None else {"one": client()}}


def event(line, stamp=1, phase="load"):
    return {"line": line, "monotonic_s": stamp, "phase": phase}


def allocation(label, local, size=64, heap=0, stamp=1):
    return [event(f"citron memory {label}: bytes={size} heap={heap} local={local} "
                  "type_flags=0x1 budget_known=1 usage=100 budget=1000", stamp),
            event(f"citron memory {label}: allocated bytes={size} status=0", stamp)]


def fixture():
    events = allocation("mapped", 0, heap=1)+allocation("resident", 1)
    events += [event("citron r3 phase: prefill", 2, "prefill"),
               event("citron r3 phase: decode", 3, "decode"),
               event("citron r3 phase: cleanup", 5, "cleanup"),
               event("citron memory freed resident: bytes=64", 5),
               event("citron memory freed mapped: bytes=64", 5)]
    samples = [sample("baseline", 0, {}), sample("prefill", 2.5),
               sample("decode", 3.5), sample("decode", 4.5),
               sample("post_exit", 6, {})]
    return samples, events


class AttributionTest(unittest.TestCase):
    def test_units_alias_and_selected_client(self):
        clients = {"one": client("8 MiB", "2048 KiB"),
                   "other": dict(client("10 KiB", "100"), **{"drm-memory-vram": "10240"}),
                   "igpu": client("999 MiB", "999 MiB", "other-device")}
        self.assertEqual(r3.resident_bytes(sample("decode", 1, clients), PDEV),
                         {"vram": 8*MIB+10240, "gtt": 2*MIB+100})
        self.assertIsNone(r3.resident_bytes(sample("decode", 1, {"other": client(pdev="other")}), PDEV))

    def test_requested_size_is_not_residency(self):
        c = {"drm-pdev": PDEV, "drm-total-vram": "8 MiB", "drm-total-gtt": "2 MiB"}
        self.assertIsNone(r3.resident_bytes(sample("decode", 1, {"one": c}), PDEV))

    def test_bad_unit_and_conflicting_alias(self):
        for value in ("-1 KiB", "8 GB", "bad", "9 MiB"):
            c = dict(client(), **{"drm-memory-vram": value})
            with self.subTest(value=value), self.assertRaises(RuntimeError):
                r3.resident_bytes(sample("decode", 1, {"one": c}), PDEV)

    def test_valid_evidence_not_certification(self):
        samples, events = fixture()
        summary, timeline, correlated = r3.summarize(samples, events, PDEV)
        self.assertEqual(summary["status"], "REVIEW_REQUIRED")
        self.assertEqual(summary["peak_traced_allocation_bytes"], {"local": 64, "host": 64})
        self.assertEqual(timeline[-1]["live_host_bytes"], 0)
        self.assertEqual(timeline[-1]["live_local_bytes"], 0)
        self.assertEqual(correlated[2]["live_local_bytes"], 64)
        self.assertEqual(summary["decode_same_allocation_shift_samples"], 0)

    def test_shift_is_flagged_for_review_not_parity_claim(self):
        samples, events = fixture()
        samples[3]["drm_clients"]["one"] = client("7 MiB", "3 MiB")
        summary, _, _ = r3.summarize(samples, events, PDEV)
        self.assertEqual(summary["decode_same_allocation_shift_samples"], 1)
        self.assertEqual(summary["decode_same_allocation_max_shift_bytes"], MIB)
        self.assertEqual(summary["status"], "REVIEW_REQUIRED")

    def test_post_exit_headroom_does_not_replace_inference_reserve(self):
        samples, events = fixture()
        samples[4]["vram_used"] = samples[4]["vram_total"] - 1024*1024
        summary, _, _ = r3.summarize(samples, events, PDEV)
        self.assertEqual(summary["min_headroom_bytes"], 15*1024*MIB)
        self.assertEqual(summary["post_exit_min_headroom_bytes"], 1024*1024)

    def test_phase_missing_telemetry_and_guard(self):
        for defect in ("missing phase", "wrong GPU", "missing RSS", "reserve"):
            samples, events = fixture()
            if defect == "missing phase":
                events.pop(4)
            elif defect == "wrong GPU":
                samples[2]["drm_clients"] = {"one": client(pdev="other")}
            elif defect == "missing RSS":
                samples[2]["rss_kib"] = None
            else:
                samples[2]["vram_used"] = samples[2]["vram_total"] - r3.RESERVE + 1
            with self.subTest(defect=defect), self.assertRaises(RuntimeError):
                r3.summarize(samples, events, PDEV)

    def test_trace_failures(self):
        for defect in ("leak", "wrong placement", "missing budget", "unexpected host",
                       "failure", "ambiguous heaps"):
            _, events = fixture()
            if defect == "leak":
                events.pop()
            elif defect == "wrong placement":
                events[2]["line"] = events[2]["line"].replace("local=1", "local=0")
            elif defect == "missing budget":
                events[0]["line"] = events[0]["line"].replace("budget_known=1", "budget_known=0")
            elif defect == "unexpected host":
                events = [dict(e, line=e["line"].replace("mapped", "sparse-host-kv")) for e in events]
            elif defect == "failure":
                events[3]["line"] = "citron memory resident: allocation failed bytes=64 status=-2"
                events.pop(7)
            else:
                events[4:4] = allocation("resident", 1, heap=2)
                events.append(event("citron memory freed resident: bytes=64", 6))
            with self.subTest(defect=defect), self.assertRaises(RuntimeError):
                r3.trace_timeline(events)

    def test_process_sampler_deduplicates_fdinfo(self):
        # The same shared sampler is used by the recovery harness, with a fake proc tree.
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            device = root / "device"
            device.mkdir()
            for k in ("vram_used", "vram_total", "gtt_used", "gtt_total"):
                (device / ("mem_info_" + k)).write_text("1024")
            proc = root / "proc" / "42"
            (proc / "fdinfo").mkdir(parents=True)
            (proc / "status").write_text("VmRSS:\t2 kB\n")
            content = "drm-client-id: 7\ndrm-pdev: selected-device\ndrm-memory-vram: 4 KiB\ndrm-memory-gtt: 8 KiB\n"
            for fd in ("3", "4"):
                (proc / "fdinfo" / fd).write_text(content)
            # Only substitute the /proc root; exercise the real parsing/deduplication.
            import gpu_recovery
            def path(value):
                return root / "proc" if value == "/proc" else Path(value)
            with patch.object(gpu_recovery, "Path", path):
                data = r3.mem_sample(device, 42)
            self.assertEqual(len(data["drm_clients"]), 1)
            self.assertEqual(r3.resident_bytes(data, PDEV), {"vram": 4096, "gtt": 8192})


class CollectorTest(unittest.TestCase):
    def test_child_failure_retains_no_success_summary(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            card = root / "card"
            device = card / "device"
            device.mkdir(parents=True)
            (device / "vendor").write_text("0x1002")
            (device / "device").write_text("0x7550")
            evidence = root / "run"
            def fake_sample(_device, pid):
                return sample("", time.monotonic(), {})
            with patch.object(r3, "mem_sample", fake_sample), \
                 self.assertRaisesRegex(RuntimeError, "inference exited 7"):
                r3.collect(card, evidence, [sys.executable, "-c", "raise SystemExit(7)"])
            self.assertTrue((evidence / "samples.jsonl").is_file())
            self.assertFalse((evidence / "summary.json").exists())

    def test_normal_owned_subprocess_and_artifacts(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            card = root / "card"
            device = card / "device"
            device.mkdir(parents=True)
            (device / "vendor").write_text("0x1002")
            (device / "device").write_text("0x7550")
            def fake_sample(_device, pid):
                return sample("", time.monotonic(), {"one": client(pdev="device")} if pid else {})
            _, events = fixture()
            child = ("import os,sys,time\n"
                     "assert os.environ['CITRON_MEMORY_TRACE']=='1'\n"
                     "assert os.environ['CITRON_R3_PHASES']=='1'\n")
            for e in events:
                child += f"print({e['line']!r}, file=sys.stderr, flush=True)\n"
                if e["line"].startswith("citron r3 phase:"):
                    child += "time.sleep(0.25)\n"
            evidence = root / "run"
            with patch.object(r3, "mem_sample", fake_sample), \
                 contextlib.redirect_stderr(io.TextIOWrapper(io.BytesIO())):
                r3.collect(card, evidence, [sys.executable, "-c", child])
            summary = json.loads((evidence / "summary.json").read_text())
            self.assertEqual(summary["status"], "REVIEW_REQUIRED")
            for name in ("events", "samples", "allocations", "correlation"):
                self.assertTrue((evidence / (name + ".jsonl")).stat().st_size)
            with self.assertRaises(FileExistsError):
                r3.collect(card, evidence, [sys.executable, "-c", child])


if __name__ == "__main__":
    unittest.main()

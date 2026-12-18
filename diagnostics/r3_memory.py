#!/usr/bin/env python3
"""Opt-in normal-inference memory evidence collector (Linux, no fault injection)."""
import argparse
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from bisect import bisect_right
from collections import Counter
from pathlib import Path

from gpu_recovery import FREE, MIB, OUTCOME, RESERVE, Ledger, mem_sample, require

SAMPLE_SECONDS = 0.1
PHASES = ("prefill", "decode", "cleanup")
MEMORY_VALUE = re.compile(r"(\d+)(?:\s+(KiB|MiB))?")


def bytes_value(value):
    match = MEMORY_VALUE.fullmatch(value)
    require(match is not None, "invalid DRM memory value")
    return int(match[1]) * {None: 1, "KiB": 1024, "MiB": MIB}[match[2]]


def resident_bytes(sample, pdev):
    """Use actual resident counters, not requested sizes; count alias only once."""
    clients = [c for c in sample["drm_clients"].values()
               if c.get("drm-pdev") == pdev]
    if not clients:
        return None
    totals = {}
    for region in ("vram", "gtt"):
        values = []
        for client in clients:
            keys = [k for k in (f"drm-resident-{region}", f"drm-memory-{region}")
                    if k in client]
            if not keys:
                return None
            value = bytes_value(client[keys[0]])
            # Both names can describe the same counter; never sum them.
            require(all(bytes_value(client[k]) == value for k in keys),
                    "conflicting DRM resident aliases")
            values.append(value)
        totals[region] = sum(values)
    return totals


def trace_timeline(events):
    """Reuse the recovery ledger's strict intent/outcome/free validation."""
    ledger = Ledger()
    attempts, injections = ledger.consume("\n".join(e["line"] for e in events))
    ledger.empty()
    require(not injections and attempts, "missing normal allocation trace or unexpected injection")
    require(all(a["action"] == "allocated" for a in attempts),
            "normal inference had a rejected or failed allocation")
    require(any(a["label"] == "resident" for a in attempts) and
            any(a["label"] == "mapped" for a in attempts),
            "ordinary resident/upload allocations not observed")
    require(all(a["label"] in ("resident", "workspace", "mapped", "transfer") and
                (a["label"] not in ("resident", "workspace") or a["local"] == 1) and
                (a["label"] != "mapped" or a["local"] == 0) for a in attempts),
            "unexpected ordinary allocation placement")
    # A free only identifies label and size. Reject ambiguity across heaps.
    live = {}
    totals = Counter()
    peak = Counter()
    timeline = []
    next_attempt = iter(attempts)
    for event in events:
        line = event["line"]
        if OUTCOME.fullmatch(line):
            a = next(next_attempt)
            key = (a["label"], a["size"])
            placement = ("local" if a["local"] else "host", a["heap"], a["flags"])
            previous = live.get(key)
            require(previous is None or previous[0] == placement,
                    "ambiguous free attribution across live heaps/types")
            live[key] = (placement, previous[1] + 1 if previous else 1)
            delta = a["size"]
            details = a
        elif freed := FREE.fullmatch(line):
            key = (freed[1], int(freed[2]))
            placement, count = live[key]
            if count == 1:
                del live[key]
            else:
                live[key] = (placement, count - 1)
            delta = -key[1]
            details = {"label": key[0], "size": key[1], "heap": placement[1],
                       "flags": placement[2], "action": "freed"}
        else:
            continue
        totals[placement[0]] += delta
        require(totals[placement[0]] >= 0, "negative allocation balance")
        peak[placement[0]] = max(peak[placement[0]], totals[placement[0]])
        timeline.append({**event, **details, "live_local_bytes": totals["local"],
                         "live_host_bytes": totals["host"]})
    require(not live and not any(totals.values()), "unreleased allocation timeline")
    return timeline, dict(peak)


def summarize(samples, events, pdev):
    require(samples and samples[0]["phase"] == "baseline" and
            samples[-1]["phase"] == "post_exit", "missing board boundaries")
    phases = [e["phase"] for e in events if e["line"].startswith("citron r3 phase:")]
    require(phases == list(PHASES), "missing or out-of-order inference phases")
    timeline, peak = trace_timeline(events)
    # The acceptance reserve applies to inference, not to teardown: post-exit
    # samples can include unrelated driver/other-process retention.
    active = [s for s in samples if s["phase"] in ("load", *PHASES)]
    headroom = min(s["vram_total"] - s["vram_used"] for s in active)
    require(headroom >= RESERVE, "sampled VRAM reserve below 512 MiB")
    post_exit_headroom = min(s["vram_total"] - s["vram_used"] for s in samples
                            if s["phase"] == "post_exit")
    # Match timestamps from one monotonic clock. stderr receipt/sampling are
    # asynchronous, so these are observational comparisons, not BO identities.
    times = [e["monotonic_s"] for e in timeline]
    correlated = []
    for sample in samples:
        index = bisect_right(times, sample["monotonic_s"]) - 1
        allocation = timeline[index] if index >= 0 else {}
        correlated.append({
            "monotonic_s": sample["monotonic_s"], "phase": sample["phase"],
            "board_vram_bytes": sample["vram_used"], "board_gtt_bytes": sample["gtt_used"],
            "rss_kib": sample["rss_kib"], "resident": resident_bytes(sample, pdev),
            "allocation_event_index": index,
            "live_local_bytes": allocation.get("live_local_bytes", 0),
            "live_host_bytes": allocation.get("live_host_bytes", 0),
        })
    summaries = {}
    for phase in ("load", *PHASES):
        active = [s for s in samples if s["phase"] == phase]
        resident = [s["resident"] for s in correlated if s["phase"] == phase]
        values = [r for r in resident if r is not None]
        if phase in ("prefill", "decode"):
            require(values, f"no selected GPU resident telemetry during {phase}")
            require(all(r is not None for r in resident),
                    f"incomplete selected GPU resident telemetry during {phase}")
            require(all(s["rss_kib"] is not None for s in active),
                    f"missing process RSS during {phase}")
        summaries[phase] = {
            "samples": len(active), "resident_samples": len(values),
            "board_peak_bytes": {k: max((s[k + "_used"] for s in active), default=None)
                                 for k in ("vram", "gtt")},
            "resident_range_bytes": {k: [min(r[k] for r in values), max(r[k] for r in values)]
                                     for k in ("vram", "gtt")} if values else None,
            "rss_peak_kib": max((s["rss_kib"] or 0 for s in active), default=None),
        }
    # Flag a simultaneous drop/rise in resident regions during stable traced
    # allocation lifetimes. This is a review hint, never proof of migration.
    shifts = [min(a["resident"]["vram"] - b["resident"]["vram"],
                  b["resident"]["gtt"] - a["resident"]["gtt"])
              for a, b in zip(correlated, correlated[1:])
              if a["phase"] == b["phase"] == "decode" and
              a["allocation_event_index"] == b["allocation_event_index"] and
              a["resident"] is not None and b["resident"] is not None]
    return {
        # Collection passed, not residency certification.
        "status": "REVIEW_REQUIRED", "sample_ms": int(SAMPLE_SECONDS*1000),
        "sample_count": len(samples), "min_headroom_bytes": headroom,
        "post_exit_min_headroom_bytes": post_exit_headroom,
        "peak_traced_allocation_bytes": peak, "phases": summaries,
        "post_exit_delta_bytes": {k: samples[-1][k + "_used"] - samples[0][k + "_used"]
                                 for k in ("vram", "gtt")},
        "allocation_events": len(timeline),
        "decode_same_allocation_shift_samples": sum(delta > 0 for delta in shifts),
        "decode_same_allocation_max_shift_bytes": max([0, *shifts]),
    }, timeline, correlated


def collect(card, output, command):
    device = card / "device"
    require((device / "vendor").read_text().strip() == "0x1002" and
            (device / "device").read_text().strip() == "0x7550",
            "select the verified RX 9070 DRM board")
    pdev = device.resolve().name
    require(not os.environ.get("LD_PRELOAD") and not os.environ.get("CITRON_GPU_RECOVERY_ARM"),
            "do not combine R3 with fault injection/preloads")
    output.mkdir(parents=True, exist_ok=False)
    samples, events, errors = [], [], []
    stop = threading.Event()
    phase = "load"

    def capture(pid, label, stream):
        sample = mem_sample(device, pid)
        sample["phase"] = label
        if label in ("load", *PHASES) and phase != label:
            sample.update(phase="transition", phase_from=label, phase_to=phase)
        samples.append(sample)
        stream.write(json.dumps(sample) + "\n")
        stream.flush()

    def sample_loop(pid, stream):
        try:
            while not stop.is_set():
                capture(pid, phase, stream)
                stop.wait(SAMPLE_SECONDS)
        except Exception as exc:  # noqa: BLE001 - sampler must record any /proc failure
            errors.append(str(exc))
            stop.set()

    env = dict(os.environ, CITRON_MEMORY_TRACE="1", CITRON_R3_PHASES="1")
    with (output / "samples.jsonl").open("x") as sample_file, \
         (output / "events.jsonl").open("x") as event_file:
        capture(None, "baseline", sample_file)
        child = subprocess.Popen(command, env=env, stderr=subprocess.PIPE)
        sampler = threading.Thread(target=sample_loop, args=(child.pid, sample_file))
        try:
            sampler.start()
            for raw in child.stderr:
                line = raw.decode("utf-8", errors="replace").rstrip("\r\n")
                if line.startswith("citron r3 phase:"):
                    phase = line.split(":", 1)[1].strip()
                if line.startswith(("citron memory ", "citron r3 phase:",
                                    "citron recovery injection")) or "citron graph cleanup failed:" in line:
                    event = {"monotonic_s": time.monotonic(), "phase": phase, "line": line}
                    events.append(event)
                    event_file.write(json.dumps(event) + "\n")
                    event_file.flush()
                # Preserve the normal benchmark stderr/log contract verbatim.
                sys.stderr.buffer.write(raw)
                sys.stderr.buffer.flush()
            code = child.wait()
        finally:
            # Only the child owned by this diagnostic may be stopped.
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            stop.set()
            if sampler.ident is not None:
                sampler.join()
            child.stderr.close()
        for delay in (0, 0.25, 0.75):
            time.sleep(delay)
            capture(None, "post_exit", sample_file)
    require(code == 0, f"inference exited {code}")
    require(not errors, "memory sampler failed: " + "; ".join(errors))
    summary, timeline, correlated = summarize(samples, events, pdev)
    for name, rows in (("allocations.jsonl", timeline), ("correlation.jsonl", correlated)):
        with (output / name).open("x") as stream:
            for row in rows:
                stream.write(json.dumps(row) + "\n")
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--drm-card", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command
    if command[:1] == ["--"]:
        command = command[1:]
    root = Path(__file__).resolve().parents[1]
    if not command or Path(command[0]).resolve() != root / "bin/citron":
        parser.error("expected ordinary bin/citron command")
    forbidden = ("--experimental", "--draft", "--listen", "--allow-remote")
    if "--raw-prompt" not in command or any(
            arg.split("=", 1)[0] in forbidden for arg in command[1:]):
        parser.error("expected ordinary raw-prompt inference")
    os.umask(0o077)
    def interrupted(signum, _frame):
        raise KeyboardInterrupt(f"signal {signum}")
    signal.signal(signal.SIGTERM, interrupted)
    try:
        collect(args.drm_card, args.output, command)
        return 0
    except (OSError, ValueError, RuntimeError, KeyboardInterrupt) as exc:
        print(f"R3 incomplete: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

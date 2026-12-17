#!/usr/bin/env python3
"""Opt-in, isolated RX 9070 ordinary graph recovery validation (Linux)."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.request

MIB = 1024**2
RESERVE = 512 * MIB
ALIAS = "qwen4-35b-a3b-rdna4"
MODEL_HASHES = (
    "6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033",
    "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4",
)
INTENT = re.compile(r"citron memory (\S+): bytes=(\d+) heap=(\d+) local=([01]) type_flags=(0x[0-9a-f]+) budget_known=([01]) usage=(\d+) budget=(\d+)")
OUTCOME = re.compile(r"citron memory (\S+): (allocated|allocation failed|guard rejected) bytes=(\d+)(?: status=(-?\d+))?")
FREE = re.compile(r"citron memory freed (\S+): bytes=(\d+)")
INJECTION = re.compile(r"citron recovery injection case=(\d+) op=(\w+) ordinal=(\d+) status=(-?\d+)")
PLAN = re.compile(
    r"citron memory plan MiB: target=\d+\.\d{2} \(weights=\d+\.\d{2}\) workspace=\d+\.\d{2} "
    r"draft=\d+\.\d{2} resident=\d+\.\d{2} host_selector=\d+\.\d{2} kv_payload=\d+\.\d{2} "
    r"host_kv=\d+\.\d{2} planning_overhead=\d+\.\d{2}; payload estimate only; "
    r"runtime guard remains authoritative; excludes host PLE page cache")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


class Ledger:
    """Reconcile each native intent/outcome and free, not board-wide deltas."""

    def __init__(self):
        self.live = Counter()
        self.pending = None

    def consume(self, log):
        attempts, injections = [], []
        for line in log.splitlines():
            if m := INTENT.fullmatch(line):
                require(self.pending is None, "overlapping allocation intents")
                label, size, heap, local, flags, known, usage, budget = m.groups()
                require(known == "1", "VK_EXT_memory_budget unavailable")
                self.pending = dict(label=label, size=int(size), heap=int(heap),
                                    local=int(local), flags=flags, usage=int(usage),
                                    budget=int(budget))
            elif m := OUTCOME.fullmatch(line):
                label, action, size, status = m.groups()
                item = self.pending
                require(item is not None and (label, int(size)) ==
                        (item["label"], item["size"]), "allocation outcome mismatch")
                require((action == "allocated" and status == "0") or
                        (action == "allocation failed" and status is not None and
                         int(status) < 0) or
                        (action == "guard rejected" and status is None),
                        "invalid native allocation outcome")
                item.update(action=action, status=int(status) if status is not None else None)
                if action == "allocated":
                    # Free traces identify allocations by label and size, not handle.
                    self.live[label, int(size)] += 1
                attempts.append(item)
                self.pending = None
            elif m := FREE.fullmatch(line):
                key = (m[1], int(m[2]))
                require(self.live[key] > 0, f"unmatched free: {key}")
                self.live[key] -= 1
                if self.live[key] == 0:
                    del self.live[key]
            elif m := INJECTION.fullmatch(line):
                injections.append((int(m[1]), m[2], int(m[3]), int(m[4])))
            elif PLAN.fullmatch(line):
                # Ruby-side memory-planning estimate (lib/citron/memory_plan.rb):
                # "payload estimate only; runtime guard remains authoritative", so it
                # carries no native allocation for the ledger to reconcile.
                pass
            elif line.startswith("citron memory ") and not line.startswith("citron memory guard:"):
                raise RuntimeError(f"unrecognized memory trace: {line}")
            elif line.startswith("citron recovery injection"):
                raise RuntimeError(f"unrecognized injection: {line}")
            elif "citron graph cleanup failed:" in line:
                raise RuntimeError("native graph cleanup failed")
        require(self.pending is None, "incomplete allocation trace")
        return attempts, injections

    def empty(self):
        require(not self.live, f"unreleased traced allocations: {self.live}")


def plan(attempts):
    """Use a successful graph of the *same* sampling configuration to choose ordinals."""
    require(attempts and all(a["action"] == "allocated" for a in attempts),
            "calibration must allocate successfully")
    def first(predicate):
        return next(((i, a) for i, a in enumerate(attempts, 1) if predicate(a)), None)
    local = first(lambda a: a["local"] == 1)
    mapped = first(lambda a: a["label"] == "mapped" and a["local"] == 0)
    mappable = first(lambda a: a["label"] in ("mapped", "transfer"))
    resident = first(lambda a: a["label"] == "resident")
    require(local and mapped and mappable and resident, "ordinary graph calibration missing required stages")
    # Guard queries and ordinary bind calls follow traced allocation order.
    # Map is called only for mapped/transfer allocations. Target the first.
    return [
        ("guard", local[0], local[1]["label"], 0, 10),
        ("allocate", local[0], local[1]["label"], -2, 10),
        ("allocate", mapped[0], mapped[1]["label"], -1, 5),
        ("bind", resident[0], resident[1]["label"], -2, 5),
        ("map", 1, mappable[1]["label"], -5, 5),
    ]


def verify_failure(attempts, injections, case, operation, ordinal, label, status):
    require(injections == [(case, operation, ordinal, status)], "missing or extra injection")
    require(attempts and attempts[-1]["label"] == label, "fault reached wrong allocation stage")
    target = attempts[-1]
    if operation == "guard":
        require(target["action"] == "guard rejected" and target["local"] == 1 and
                target["budget"] == target["usage"] and len(attempts) == ordinal,
                "native local budget guard was not reached")
    elif operation == "allocate":
        require(target["action"] == "allocation failed" and target["status"] == status and
                len(attempts) == ordinal and target["local"] == int(status == -2),
                "wrong native allocation failure")
    else:
        require(target["action"] == "allocated", "partial allocation was not successful")
        if operation == "bind":
            require(len(attempts) == ordinal, "wrong bind ordinal")
        else:
            require(sum(a["label"] in ("mapped", "transfer") for a in attempts) == ordinal,
                    "wrong map ordinal")


def run_git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def clean(root):
    require(not run_git(root, "status", "--porcelain", "--untracked-files=normal"),
            "commit reviewed sources first; tracked tree and submodules must be clean")
    return run_git(root, "rev-parse", "HEAD")


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(8 * MIB), b""):
            digest.update(block)
    return digest.hexdigest()


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")


def mem_sample(device, pid):
    sample = {"monotonic_s": time.monotonic(), "pid": pid}
    for key in ("vram_used", "vram_total", "gtt_used", "gtt_total"):
        sample[key] = int((device / ("mem_info_" + key)).read_text())
    proc = Path("/proc") / str(pid)
    sample["rss_kib"] = None
    sample["drm_clients"] = {}
    try:
        for line in (proc / "status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                sample["rss_kib"] = int(line.split()[1])
        for fd in (proc / "fdinfo").iterdir():
            try:
                fields = dict(line.split(":", 1) for line in fd.read_text().splitlines()
                              if ":" in line)
            except FileNotFoundError:
                continue
            client = fields.get("drm-client-id")
            if client is not None:
                # Deduplicate file descriptors for the same DRM client.
                key = fields.get("drm-pdev", "").strip() + "/" + client.strip()
                sample["drm_clients"][key] = {k: v.strip() for k, v in fields.items()
                                              if k.startswith("drm-")}
    except FileNotFoundError:
        pass  # The final process exit is sampled by the caller separately.
    return sample


class Server:
    def __init__(self, args, root, evidence, library):
        self.args, self.evidence = args, evidence
        self.arm = evidence / "arm"
        self.log = evidence / "server.log"
        self.offset, self.ledger = 0, Ledger()
        self.sample_error = None
        self.sample_count = 0
        self.min_headroom = None
        self.peak_gtt = self.peak_rss = 0
        self.selected_client_seen = False
        self.selected_pdev = (args.drm_card / "device").resolve().name
        self.stop = threading.Event()
        self.phase = "startup"
        # Never inherit experimental tuning or an unrelated preload into this child.
        env = {k: v for k, v in os.environ.items()
               if not k.startswith("CITRON_") and k != "LD_PRELOAD"}
        env.update(CITRON_HOST_STAGING="1", CITRON_VRAM_GUARD_MIB="512",
                   CITRON_VRAM_RESERVE_MIB="512", CITRON_MEMORY_TRACE="1",
                   CITRON_GPU_RECOVERY_ARM=str(self.arm), LD_PRELOAD=str(library))
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        self.url = f"http://127.0.0.1:{port}"
        # Disable proxy resolution for the owned loopback server.
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        command = [str(root / "bin/citron"), "--listen", f"127.0.0.1:{port}",
                   "--model", str(args.model), "--gpu", str(args.gpu),
                   "--context-size", "32768", "--prefill-batch", "4096",
                   "--cache-sessions", "1", "--cache-ram", "0",
                   "--reasoning", "off", "--alias", ALIAS]
        with self.log.open("wb") as out:
            self.proc = subprocess.Popen(command, cwd=root, env=env, stdout=out,
                                         stderr=subprocess.STDOUT)
        self.sampler = threading.Thread(target=self.sample_loop, daemon=True)
        self.sampler.start()

    def sample_loop(self):
        try:
            with (self.evidence / "memory.jsonl").open("w") as out:
                while not self.stop.is_set():
                    sample = mem_sample(self.args.drm_card / "device", self.proc.pid)
                    sample["phase"] = self.phase
                    self.sample_count += 1
                    headroom = sample["vram_total"] - sample["vram_used"]
                    self.min_headroom = headroom if self.min_headroom is None else min(self.min_headroom, headroom)
                    self.peak_gtt = max(self.peak_gtt, sample["gtt_used"])
                    self.peak_rss = max(self.peak_rss, sample["rss_kib"] or 0)
                    self.selected_client_seen |= any(
                        client.get("drm-pdev") == self.selected_pdev
                        for client in sample["drm_clients"].values())
                    out.write(json.dumps(sample) + "\n")
                    out.flush()
                    self.stop.wait(0.1)
        except Exception as e:
            self.sample_error = e

    def request(self, route, payload=None, timeout=600, parse_json=True):
        require(self.proc.poll() is None, "owned server exited")
        data = None if payload is None else json.dumps(payload).encode()
        req = urllib.request.Request(self.url + route, data=data,
                                     headers={"Content-Type": "application/json"})
        try:
            response = self.opener.open(req, timeout=timeout)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            body = response.read().decode()
            return response.code, json.loads(body) if parse_json else body

    def ready(self):
        until = time.monotonic() + 120
        while time.monotonic() < until:
            try:
                require(self.proc.poll() is None, "owned server exited during startup")
                if f"API at {self.url}/" not in self.log.read_text(errors="replace"):
                    time.sleep(0.25)
                    continue
                code, data = self.request("/status", timeout=2)
                if code == 200:
                    require(data["model"] == ALIAS and data["context_size"] == 32768
                            and not data["draft_enabled"] and not data["graph_ready"],
                            "unexpected startup configuration")
                    return
            except (urllib.error.URLError, TimeoutError):
                time.sleep(0.25)
        raise RuntimeError("server did not become ready")

    def trace(self):
        with self.log.open("rb") as f:
            f.seek(self.offset)
            data = f.read()
            self.offset = f.tell()
        return self.ledger.consume(data.decode(errors="replace"))

    def state(self, ready, outcome):
        code, health = self.request("/health")
        require(code == 200 and health["status"] == "ok", "health check failed")
        code, status = self.request("/status")
        require(code == 200 and status["graph_ready"] is ready
                and status["last_outcome"] == outcome and not status["busy"]
                and status["queued_requests"] == 0, "unexpected server state")
        code, readyz = self.request("/readyz")
        require(code == 200 and readyz["graph_ready"] is ready, "readiness mismatch")
        code, body = self.request("/metrics", parse_json=False)
        require(code == 200, "metrics unavailable")
        metrics = {k: float(v) for k, v in (line.split() for line in body.splitlines()
                                            if line and not line.startswith("#"))}
        require(metrics["citron_graph_ready"] == int(ready)
                and metrics["citron_active_requests"] == 0
                and metrics["citron_queued_requests"] == 0, "metrics state mismatch")
        return status, metrics

    def boundary_sample(self):
        sample = mem_sample(self.args.drm_card / "device", self.proc.pid)
        require(sample["vram_total"] - sample["vram_used"] >= RESERVE,
                "boundary VRAM reserve below 512 MiB")
        require(sample["rss_kib"] is not None, "missing owned-process RSS")
        return sample

    def generate(self, penalty=0):
        return self.request("/v1/chat/completions", {
            "model": ALIAS, "messages": [{"role": "user", "content":
            "List the integers from one to twenty, separated by commas. Do not explain."}],
            "max_tokens": 16, "temperature": 0, "seed": 42, "reasoning_effort": "off",
            "presence_penalty": penalty, "repetition_penalty": 1,
            "cache_prompt": False, "stream": False})

    def close(self):
        self.arm.unlink(missing_ok=True)
        self.phase = "shutdown"
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGINT)
        try:
            code = self.proc.wait(timeout=60)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
            raise RuntimeError("server shutdown timed out; killed owned process")
        finally:
            self.stop.set()
            self.sampler.join(timeout=10)
        require(code == 0, f"server did not exit cleanly: {code}")
        self.trace()
        self.ledger.empty()
        write_json(self.evidence / "shutdown-memory.json",
                   mem_sample(self.args.drm_card / "device", self.proc.pid))
        require(self.sample_error is None and self.sample_count, f"memory sampler failed: {self.sample_error}")
        require(not self.sampler.is_alive(), "sampler did not stop")
        require(self.min_headroom >= RESERVE,
                "sampled board VRAM reserve below 512 MiB")
        require(self.peak_rss > 0, "no process RSS samples")
        require(self.selected_client_seen, "no DRM client for selected physical device")


def signature(code, data):
    require(code == 200, f"expected generation success: {data}")
    choice = data["choices"][0]
    text = choice["message"]["content"]
    tokens = data["usage"]["completion_tokens"]
    require(isinstance(text, str) and text.strip() and tokens > 0
            and data["timings"]["cache_n"] == 0, "empty or cached generation")
    return text, choice["finish_reason"], tokens


def exercise(server, evidence):
    server.ready()
    server.trace()
    server.phase = "baseline"
    baseline = signature(*server.generate())
    attempts, hits = server.trace()
    require(attempts and not hits, "baseline graph trace missing")
    previous_status, previous_metrics = server.state(True, "completed")
    baseline_sample = server.boundary_sample()
    require(any(c.get("drm-pdev") == server.selected_pdev
                for c in baseline_sample["drm_clients"].values()),
            "no selected-card DRM client after baseline; verify Vulkan index")
    write_json(evidence / "baseline.json", {"signature": baseline, "attempts": attempts,
                                            "memory": baseline_sample})
    # Calibrate using the alternate penalty; then return to the baseline graph.
    server.phase = "calibration"
    signature(*server.generate(0.1))
    calibration, hits = server.trace()
    require(not hits, "unexpected calibration injection")
    cases = plan(calibration)
    write_json(evidence / "calibration.json", calibration)
    require(signature(*server.generate()) == baseline, "baseline rebuild diverged")
    server.trace()
    previous_status, previous_metrics = server.state(True, "completed")
    case = 0
    with (evidence / "cycles.jsonl").open("w") as result:
        for operation, ordinal, label, status, repeat in cases:
            for _ in range(repeat):
                case += 1
                server.phase = f"case-{case}-failure"
                tmp = server.arm.with_suffix(".tmp")
                tmp.write_text(f"{case} {operation} {ordinal} {status}\n")
                tmp.replace(server.arm)
                code, body = server.generate(0.1)
                require(not server.arm.exists(), "fault was not consumed")
                write_json(evidence / f"failure-{case:03}.json", {"http": code, "body": body})
                require(code == 500, "expected HTTP 500")
                error = body["error"]
                require(bool(error["request_id"]), "missing request correlation")
                if operation == "guard":
                    require(error["code"] == "memory_guard_error"
                            and error["internal_status"] == -1000000, "wrong guard classification")
                else:
                    require(error["code"] == "vulkan_error"
                            and error["vulkan_status"] == status, "wrong Vulkan classification")
                attempts, hits = server.trace()
                verify_failure(attempts, hits, case, operation, ordinal, label, status)
                server.ledger.empty()
                failed_status, failed_metrics = server.state(False, "failed")
                failed_memory = server.boundary_sample()
                require(failed_status["uptime_seconds"] >= previous_status["uptime_seconds"],
                        "uptime regressed")
                require(failed_metrics["citron_requests_failed_total"] ==
                        previous_metrics["citron_requests_failed_total"] + 1 and
                        failed_metrics["citron_requests_started_total"] ==
                        previous_metrics["citron_requests_started_total"] + 1 and
                        failed_metrics["citron_requests_completed_total"] ==
                        previous_metrics["citron_requests_completed_total"], "failure counters mismatch")
                server.phase = f"case-{case}-recovery"
                require(signature(*server.generate()) == baseline, "same-process response parity failed")
                recovery, hits = server.trace()
                require(recovery and not hits and all(a["action"] == "allocated" for a in recovery),
                        "fresh graph allocation was not demonstrated")
                previous_status, previous_metrics = server.state(True, "completed")
                recovered_memory = server.boundary_sample()
                require(any(c.get("drm-pdev") == server.selected_pdev
                            for c in recovered_memory["drm_clients"].values()),
                        "selected-card DRM client missing after recovery")
                require(previous_status["uptime_seconds"] >= failed_status["uptime_seconds"] and
                        previous_metrics["citron_requests_completed_total"] ==
                        failed_metrics["citron_requests_completed_total"] + 1 and
                        previous_metrics["citron_requests_failed_total"] ==
                        failed_metrics["citron_requests_failed_total"] and
                        previous_metrics["citron_requests_started_total"] ==
                        failed_metrics["citron_requests_started_total"] + 1, "recovery counters mismatch")
                result.write(json.dumps({"case": case, "pid": server.proc.pid,
                                         "operation": operation, "ordinal": ordinal,
                                         "label": label, "status": status,
                                         "failed": failed_status, "recovered": previous_status,
                                         "failure_memory": failed_memory,
                                         "recovery_memory": recovered_memory,
                                         "failure_metrics": failed_metrics,
                                         "recovery_metrics": previous_metrics,
                                         "attempts": attempts, "recovery_attempts": recovery}) + "\n")
                result.flush()
                print(f"PASS cycle {case}: {operation}/{label} -> same-process recovery", flush=True)
    return case


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", required=True, type=Path)
    parser.add_argument("--gpu", required=True, type=int, help="verified Vulkan device index")
    parser.add_argument("--drm-card", required=True, type=Path, help="matching RX 9070 sysfs DRM card")
    parser.add_argument("--confirm-exclusive-gpu", required=True, action="store_true",
                        help="confirm selected card/index match and other engines are stopped")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    args.model = args.model.resolve()
    args.drm_card = args.drm_card.resolve()
    require(args.gpu >= 0, "GPU index must be nonnegative")
    require(os.access(root / "bin/citron", os.X_OK), "build the reviewed candidate first")
    device = args.drm_card / "device"
    require((device / "vendor").read_text().strip() == "0x1002" and
            (device / "device").read_text().strip() == "0x7550", "not the expected AMD RDNA4 device")
    commit = clean(root)
    require(args.model.name.endswith("-00001-of-00002.gguf"), "expected split model first shard")
    second = args.model.with_name(args.model.name.replace("-00001-of-00002.gguf",
                                                            "-00002-of-00002.gguf"))
    hashes = [sha256(path) for path in (args.model, second)]
    require(tuple(hashes) == MODEL_HASHES, "model hash mismatch")
    evidence = root / "build" / "gpu-recovery" / (time.strftime("%Y%m%d-%H%M%S") + f"-{os.getpid()}")
    evidence.mkdir(parents=True, mode=0o700)
    evidence.chmod(0o700)
    print(f"Evidence: {evidence}", flush=True)
    write_json(evidence / "provenance.json", {
        "commit": commit, "submodules": run_git(root, "submodule", "status", "--recursive"),
        "kernel": os.uname().release, "model_sha256": hashes, "gpu": args.gpu,
        "drm_card": str(args.drm_card), "reserve_mib": 512,
        "idle_memory": mem_sample(device, os.getpid()),
        "vulkaninfo": subprocess.check_output(["vulkaninfo", "--summary"], text=True),
    })
    library = evidence / "gpu-fault-injection.so"
    subprocess.run(["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-O2",
                    "-fPIC", "-shared", "-o", str(library),
                    str(root / "diagnostics/gpu-fault-injection.c"), "-ldl", "-pthread"], check=True)
    server = Server(args, root, evidence, library)
    try:
        try:
            cycles = exercise(server, evidence)
        except BaseException:
            # Preserve the original diagnostic failure even if shutdown also fails.
            try:
                server.close()
            except Exception as cleanup_error:
                print(f"Additional cleanup failure: {cleanup_error}", flush=True)
            raise
        else:
            server.close()
    except BaseException as error:
        write_json(evidence / "summary.json", {"status": "failed", "reason": str(error)})
        raise
    require(clean(root) == commit, "source revision changed during validation")
    require([sha256(path) for path in (args.model, second)] == hashes, "model changed during validation")
    write_json(evidence / "summary.json", {
        "status": "passed", "cycles": cycles, "pid": server.proc.pid,
        "min_sampled_vram_headroom_bytes": server.min_headroom,
        "peak_sampled_gtt_bytes": server.peak_gtt,
        "peak_sampled_rss_kib": server.peak_rss,
        "scope": "controlled native fault injection; not physical OOM or device-loss validation",
    })
    print("PASS: controlled same-process recovery; complete R3 matrix separately", flush=True)


if __name__ == "__main__":
    main()

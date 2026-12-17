"""Portable recovery assertions and fake-loader C interposition tests.

This fixture declares only the Vulkan ABI subset used by the interposer.
It is not a substitute for compiling the diagnostic with the real SDK and
running the physical RX 9070 validation.
"""
from pathlib import Path
import importlib.util
import os
import subprocess
import tempfile
import unittest
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("gpu_recovery", ROOT / "diagnostics/gpu_recovery.py")
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)


def intent(label, size=64, local=1, budget=1000, usage=100, known=1):
    return (f"citron memory {label}: bytes={size} heap=0 local={local} type_flags=0x1 "
            f"budget_known={known} usage={usage} budget={budget}")


def allocated(label, size=64):
    return f"citron memory {label}: allocated bytes={size} status=0"


def freed(label, size=64):
    return f"citron memory freed {label}: bytes={size}"


def traces(*lines):
    return "\n".join(lines)


class LedgerTest(unittest.TestCase):
    def test_balanced_repeated_same_size(self):
        ledger = recovery.Ledger()
        for _ in range(100):
            entries, hits = ledger.consume(traces(intent("resident"), allocated("resident"),
                                                  intent("resident"), allocated("resident")))
            self.assertEqual(len(entries), 2)
            self.assertFalse(hits)
            ledger.consume(traces(freed("resident"), freed("resident")))
            ledger.empty()

    def test_guard_and_allocate_failure_not_counted_as_live(self):
        ledger = recovery.Ledger()
        entries, hits = ledger.consume(traces(
            "citron recovery injection case=1 op=guard ordinal=1 status=0",
            intent("resident", budget=100),
            "citron memory resident: guard rejected bytes=64"))
        recovery.verify_failure(entries, hits, 1, "guard", 1, "resident", 0)
        ledger.empty()
        entries, hits = ledger.consume(traces(intent("mapped", local=0),
            "citron recovery injection case=2 op=allocate ordinal=1 status=-1",
            "citron memory mapped: allocation failed bytes=64 status=-1"))
        recovery.verify_failure(entries, hits, 2, "allocate", 1, "mapped", -1)
        ledger.empty()

    def test_bind_and_map_partial_cleanup(self):
        for op, status in (("bind", -2), ("map", -5)):
            with self.subTest(op=op):
                ledger = recovery.Ledger()
                entries, hits = ledger.consume(traces(intent("mapped", local=0), allocated("mapped"),
                    f"citron recovery injection case=3 op={op} ordinal=1 status={status}",
                    freed("mapped")))
                recovery.verify_failure(entries, hits, 3, op, 1, "mapped", status)
                ledger.empty()

    def test_duplicate_free_rejected(self):
        ledger = recovery.Ledger()
        ledger.consume(traces(intent("mapped"), allocated("mapped"), freed("mapped")))
        with self.assertRaisesRegex(RuntimeError, "unmatched free"):
            ledger.consume(freed("mapped"))

    def test_leak_detected(self):
        ledger = recovery.Ledger()
        ledger.consume(traces(intent("mapped"), allocated("mapped")))
        with self.assertRaisesRegex(RuntimeError, "unreleased"):
            ledger.empty()

    def test_bad_trace_rejected(self):
        for log in (intent("mapped"), allocated("mapped"), intent("mapped", known=0),
                    traces(intent("mapped"), allocated("resident")),
                    traces(intent("mapped"), "citron memory mapped: allocated bytes=64 status=-2"),
                    "citron memory mapped: unknown", "citron graph cleanup failed: example"):
            with self.subTest(log=log), self.assertRaises(RuntimeError):
                recovery.Ledger().consume(log)

    def test_wrong_fault_stage_or_marker_rejected(self):
        entries, hits = recovery.Ledger().consume(traces(intent("mapped"),
            "citron recovery injection case=4 op=allocate ordinal=1 status=-2",
            "citron memory mapped: allocation failed bytes=64 status=-2"))
        for case, ordinal, label, status in ((5, 1, "mapped", -2),
            (4, 2, "mapped", -2), (4, 1, "resident", -2), (4, 1, "mapped", -1)):
            with self.subTest(case=case, ordinal=ordinal, label=label, status=status):
                with self.assertRaises(RuntimeError):
                    recovery.verify_failure(entries, hits, case, "allocate", ordinal, label, status)

    def test_wrong_guard_budget_rejected(self):
        entries, hits = recovery.Ledger().consume(traces(intent("resident"),
            "citron recovery injection case=1 op=guard ordinal=1 status=0",
            "citron memory resident: guard rejected bytes=64"))
        with self.assertRaises(RuntimeError):
            recovery.verify_failure(entries, hits, 1, "guard", 1, "resident", 0)

    def test_calibration_ordinals(self):
        entries, _ = recovery.Ledger().consume(traces(
            intent("mapped", local=0), allocated("mapped"),
            intent("workspace"), allocated("workspace"),
            intent("resident"), allocated("resident")))
        plan = recovery.plan(entries)
        self.assertEqual([(p[0], p[1], p[2]) for p in plan], [
            ("guard", 2, "workspace"), ("allocate", 2, "workspace"),
            ("allocate", 1, "mapped"), ("bind", 3, "resident"), ("map", 1, "mapped")])
        self.assertEqual(sum(p[4] for p in plan), 35)
        with self.assertRaises(RuntimeError):
            recovery.plan(entries[:1])

    def test_signature_requires_uncached_nonempty_success(self):
        data = {"choices": [{"message": {"content": "one"}, "finish_reason": "stop"}],
                "usage": {"completion_tokens": 1}, "timings": {"cache_n": 0}}
        self.assertEqual(recovery.signature(200, data), ("one", "stop", 1))
        data["timings"]["cache_n"] = 1
        with self.assertRaises(RuntimeError):
            recovery.signature(200, data)
        with self.assertRaises(RuntimeError):
            recovery.signature(500, data)

    def test_plan_estimate_line_is_recognized_and_skipped(self):
        # The engine's Ruby memory planner emits an informational MiB estimate
        # (lib/citron/memory_plan.rb report): "payload estimate only; runtime guard
        # remains authoritative". It is not a native allocation trace, so the ledger
        # recognizes its exact shape, skips it, and leaves `live` untouched.
        ledger = recovery.Ledger()
        plan = ("citron memory plan MiB: target=13802.44 (weights=13373.37) "
                "workspace=538.20 draft=0.00 resident=14340.64 host_selector=0.00 "
                "kv_payload=360.00 host_kv=0.00 planning_overhead=0.00; payload estimate only; "
                "runtime guard remains authoritative; excludes host PLE page cache")
        entries, hits = ledger.consume(traces(plan, intent("resident"), allocated("resident"),
                                              freed("resident")))
        self.assertEqual(len(entries), 1)
        self.assertFalse(hits)
        self.assertEqual(dict(ledger.live), {})
        ledger.empty()

    def test_malformed_plan_line_still_rejected(self):
        # Strictness is preserved: a plan-prefixed line that does not match the known
        # estimate shape is still an unrecognized trace (no memory-guard weakening).
        for log in ("citron memory plan MiB: garbage",
                    "citron memory plan MiB: target=13802.44 (weights=x) workspace=0.00 "
                    "draft=0.00 resident=0.00 host_selector=0.00 kv_payload=0.00 host_kv=0.00 "
                    "planning_overhead=0.00; payload estimate only; runtime guard remains "
                    "authoritative; excludes host PLE page cache"):
            with self.subTest(log=log), self.assertRaises(RuntimeError):
                recovery.Ledger().consume(log)


class MockServer:
    """State/trace fixture, not a real server or GPU validation."""
    def __init__(self, directory, corrupt=False):
        self.arm = directory / "arm"
        self.proc = SimpleNamespace(pid=123)
        self.selected_pdev = "fixture"
        self.ledger = recovery.Ledger()
        self.started = self.completed = self.failed = 0
        self.pending = ""
        self.live = False
        self.corrupt = corrupt

    def ready(self):
        pass

    def trace(self):
        data, self.pending = self.pending, ""
        return self.ledger.consume(data)

    def boundary_sample(self):
        return {"drm_clients": {"fixture": {"drm-pdev": "fixture"}}}

    def state(self, ready, outcome):
        if ready != self.live or outcome != ("completed" if self.live else "failed"):
            raise RuntimeError("wrong simulated state")
        return {"uptime_seconds": self.started}, {
            "citron_requests_started_total": self.started,
            "citron_requests_completed_total": self.completed,
            "citron_requests_failed_total": self.failed}

    def generate(self, penalty=0):
        self.started += 1
        if self.live:
            self.pending = traces(freed("mapped"), freed("resident")) + "\n"
        self.live = False
        if self.arm.exists():
            case, op, ordinal, status = self.arm.read_text().split()
            self.arm.unlink()
            self.failed += 1
            ordinal, status = int(ordinal), int(status)
            if ordinal == 2:
                self.pending += traces(intent("mapped", local=0), allocated("mapped")) + "\n"
            label = "mapped" if ordinal == 1 else "resident"
            self.pending += intent(label, local=int(ordinal == 2),
                                   budget=100 if op == "guard" else 1000) + "\n"
            self.pending += f"citron recovery injection case={case} op={op} ordinal={ordinal} status={status}\n"
            if op == "guard":
                self.pending += f"citron memory {label}: guard rejected bytes=64\n"
            elif op == "allocate":
                self.pending += f"citron memory {label}: allocation failed bytes=64 status={status}\n"
            else:
                self.pending += traces(allocated(label), freed(label)) + "\n"
            if ordinal == 2:
                self.pending += freed("mapped") + "\n"
            error = ({"code": "memory_guard_error", "internal_status": -1000000}
                     if op == "guard" else {"code": "vulkan_error", "vulkan_status": status})
            return 500, {"error": dict(error, request_id=case)}
        self.pending += traces(intent("mapped", local=0), allocated("mapped"),
                               intent("resident"), allocated("resident"))
        self.live = True
        self.completed += 1
        text = "wrong" if self.corrupt and self.failed else "one"
        return 200, {"choices": [{"message": {"content": text}, "finish_reason": "stop"}],
                     "usage": {"completion_tokens": 1}, "timings": {"cache_n": 0}}


class ExerciseTest(unittest.TestCase):
    def test_all_cycles_require_recovery(self):
        with tempfile.TemporaryDirectory() as directory:
            d = Path(directory)
            server = MockServer(d)
            # Silence the expected per-cycle progress output.
            from contextlib import redirect_stdout
            from io import StringIO
            with redirect_stdout(StringIO()):
                self.assertEqual(recovery.exercise(server, d), 35)
            self.assertEqual(server.failed, 35)
            self.assertEqual(server.completed, 38)
            self.assertEqual(len((d / "cycles.jsonl").read_text().splitlines()), 35)

    def test_parity_failure_is_not_a_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            d = Path(directory)
            with self.assertRaisesRegex(RuntimeError, "parity"):
                recovery.exercise(MockServer(d, corrupt=True), d)


# Mock header: only enough ABI to run the real C source against a fake loader.
HEADER = r"""
#ifndef MOCK_VULKAN_H
#define MOCK_VULKAN_H
#include <stdint.h>
#define VKAPI_ATTR
#define VKAPI_CALL
#define VK_NULL_HANDLE 0
#define VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT 1000237000
typedef int32_t VkResult;
typedef uint64_t VkDeviceSize, VkDeviceMemory, VkBuffer;
typedef void *VkDevice, *VkPhysicalDevice;
typedef uint32_t VkMemoryMapFlags;
typedef struct VkAllocationCallbacks VkAllocationCallbacks;
typedef struct VkMemoryAllocateInfo VkMemoryAllocateInfo;
typedef struct VkBaseOutStructure {
    int sType;
    struct VkBaseOutStructure *pNext;
} VkBaseOutStructure;
typedef struct { uint32_t memoryHeapCount; } MockMemoryProperties;
typedef struct {
    int sType;
    void *pNext;
    MockMemoryProperties memoryProperties;
} VkPhysicalDeviceMemoryProperties2;
typedef struct {
    int sType;
    void *pNext;
    VkDeviceSize heapBudget[16], heapUsage[16];
} VkPhysicalDeviceMemoryBudgetPropertiesEXT;
typedef void (*PFN_vkGetPhysicalDeviceMemoryProperties2)(VkPhysicalDevice, VkPhysicalDeviceMemoryProperties2 *);
typedef VkResult (*PFN_vkAllocateMemory)(VkDevice, const VkMemoryAllocateInfo *, const VkAllocationCallbacks *, VkDeviceMemory *);
typedef VkResult (*PFN_vkBindBufferMemory)(VkDevice, VkBuffer, VkDeviceMemory, VkDeviceSize);
typedef VkResult (*PFN_vkMapMemory)(VkDevice, VkDeviceMemory, VkDeviceSize, VkDeviceSize, VkMemoryMapFlags, void **);
void vkGetPhysicalDeviceMemoryProperties2(VkPhysicalDevice, VkPhysicalDeviceMemoryProperties2 *);
VkResult vkAllocateMemory(VkDevice, const VkMemoryAllocateInfo *, const VkAllocationCallbacks *, VkDeviceMemory *);
VkResult vkBindBufferMemory(VkDevice, VkBuffer, VkDeviceMemory, VkDeviceSize);
VkResult vkMapMemory(VkDevice, VkDeviceMemory, VkDeviceSize, VkDeviceSize, VkMemoryMapFlags, void **);
#endif
"""

DRIVER = r"""
#include <vulkan/vulkan.h>
void vkGetPhysicalDeviceMemoryProperties2(VkPhysicalDevice device, VkPhysicalDeviceMemoryProperties2 *p) {
    (void)device;
    p->memoryProperties.memoryHeapCount = 2;
    if (p->pNext) {
        VkPhysicalDeviceMemoryBudgetPropertiesEXT *b = p->pNext;
        b->heapBudget[0] = 1000; b->heapUsage[0] = 100;
        b->heapBudget[1] = 2000; b->heapUsage[1] = 200;
    }
}
VkResult vkAllocateMemory(VkDevice d, const VkMemoryAllocateInfo *i, const VkAllocationCallbacks *c, VkDeviceMemory *m) {
    (void)d; (void)i; (void)c; *m = 17; return 0;
}
VkResult vkBindBufferMemory(VkDevice d, VkBuffer b, VkDeviceMemory m, VkDeviceSize o) {
    (void)d; (void)b; (void)m; (void)o; return 0;
}
VkResult vkMapMemory(VkDevice d, VkDeviceMemory m, VkDeviceSize o, VkDeviceSize s, VkMemoryMapFlags f, void **p) {
    (void)d; (void)m; (void)o; (void)s; (void)f; static char x; *p = &x; return 0;
}
"""

CLIENT = r"""
#define _POSIX_C_SOURCE 200809L
#include <vulkan/vulkan.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static void arm(const char *text) {
    FILE *f = fopen(getenv("CITRON_GPU_RECOVERY_ARM"), "w");
    assert(f); assert(fputs(text, f) >= 0); assert(fclose(f) == 0);
}
static void consumed(void) { assert(access(getenv("CITRON_GPU_RECOVERY_ARM"), F_OK) != 0); }
int main(void) {
    VkDeviceMemory m = 0;
    void *p = NULL;
    VkPhysicalDeviceMemoryBudgetPropertiesEXT b = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT
    };
    VkPhysicalDeviceMemoryProperties2 props = {.pNext = &b};
    VkPhysicalDeviceMemoryProperties2 no_budget = {0};
    /* No arm: transparent passthrough. */
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == 0 && m == 17);
    /* Guard only counts calls requesting memory-budget data. */
    arm("1 guard 2 0\n");
    vkGetPhysicalDeviceMemoryProperties2(NULL, &no_budget);
    vkGetPhysicalDeviceMemoryProperties2(NULL, &props);
    assert(b.heapBudget[0] == 1000 && b.heapBudget[1] == 2000);
    vkGetPhysicalDeviceMemoryProperties2(NULL, &props);
    assert(b.heapBudget[0] == 100 && b.heapBudget[1] == 200);
    consumed();
    vkGetPhysicalDeviceMemoryProperties2(NULL, &props);
    assert(b.heapBudget[0] == 1000 && b.heapBudget[1] == 2000);
    arm("2 allocate 2 -2\n");
    assert(vkBindBufferMemory(NULL, 0, 0, 0) == 0);
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == 0 && m == 17);
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == -2 && m == 0);
    consumed();
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == 0 && m == 17);
    arm("3 allocate 1 -1\n");
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == -1 && m == 0);
    consumed();
    arm("4 bind 1 -2\n");
    assert(vkBindBufferMemory(NULL, 0, 0, 0) == -2);
    consumed();
    assert(vkBindBufferMemory(NULL, 0, 0, 0) == 0);
    arm("5 map 2 -5\n");
    assert(vkMapMemory(NULL, 0, 0, 0, 0, &p) == 0 && p);
    assert(vkMapMemory(NULL, 0, 0, 0, 0, &p) == -5 && !p);
    consumed();
    assert(vkMapMemory(NULL, 0, 0, 0, 0, &p) == 0 && p);
    /* Malformed arm must not perform an injection. */
    arm("6 allocate 1 -2 unexpected\n");
    assert(vkAllocateMemory(NULL, NULL, NULL, &m) == 0 && m == 17);
    assert(unlink(getenv("CITRON_GPU_RECOVERY_ARM")) == 0);
    return 0;
}
"""


class InterposerTest(unittest.TestCase):
    def test_one_shot_real_preload_against_mock_loader(self):
        with tempfile.TemporaryDirectory() as directory:
            d = Path(directory)
            (d / "vulkan").mkdir()
            (d / "vulkan/vulkan.h").write_text(HEADER)
            (d / "driver.c").write_text(DRIVER)
            (d / "client.c").write_text(CLIENT)
            flags = ["cc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", str(d)]
            subprocess.run(flags + ["-shared", "-fPIC", "-o", str(d / "fake.so"),
                                    str(d / "driver.c")], check=True)
            # GCC -fanalyzer is optional; warnings are mandatory for any compiler.
            analyzer = subprocess.run(["cc", "-fanalyzer", "-x", "c", "-fsyntax-only", "-"],
                                      input="int main(void) { return 0; }", text=True,
                                      capture_output=True).returncode == 0
            subprocess.run(flags + (["-fanalyzer"] if analyzer else []) +
                           ["-shared", "-fPIC", "-o", str(d / "inject.so"),
                            str(ROOT / "diagnostics/gpu-fault-injection.c"), "-ldl", "-pthread"],
                           check=True)
            subprocess.run(flags + ["-o", str(d / "client"), str(d / "client.c"),
                                    str(d / "fake.so")], check=True)
            env = dict(os.environ, LD_PRELOAD=str(d / "inject.so"),
                       CITRON_GPU_RECOVERY_ARM=str(d / "arm"))
            result = subprocess.run([str(d / "client")], env=env, capture_output=True,
                                    text=True, check=True)
            self.assertEqual(result.stderr.splitlines(), [
                "citron recovery injection case=1 op=guard ordinal=2 status=0",
                "citron recovery injection case=2 op=allocate ordinal=2 status=-2",
                "citron recovery injection case=3 op=allocate ordinal=1 status=-1",
                "citron recovery injection case=4 op=bind ordinal=1 status=-2",
                "citron recovery injection case=5 op=map ordinal=2 status=-5",
            ])


if __name__ == "__main__":
    unittest.main()

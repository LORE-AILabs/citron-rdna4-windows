"""Portable control-flow tests for the focused and full issue8 modes.

The backend evidence is synthetic. These are not reference/model/GPU results.
"""
import contextlib
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "diagnostics/issue8"))
spec = importlib.util.spec_from_file_location("issue8_run", ROOT / "diagnostics/issue8/run.py")
driver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(driver)


class ArgsTest(unittest.TestCase):
    def test_cpu_only_does_not_require_gpu(self):
        args = driver.parse_args(["--model", "fixture-00001-of-00002.gguf", "--cpu-isolation-only"])
        self.assertTrue(args.cpu_isolation_only)
        self.assertIsNone(args.gpu)
        self.assertFalse(args.confirm_exclusive_gpu)

    def test_invalid_modes(self):
        for options in ([], ["--gpu", "0"], ["--confirm-exclusive-gpu"],
                        ["--gpu", "-1", "--confirm-exclusive-gpu"],
                        ["--cpu-isolation-only", "--layers"],
                        ["--cpu-isolation-only", "--gpu", "0"],
                        ["--cpu-isolation-only", "--confirm-exclusive-gpu"]):
            with self.subTest(options=options), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as caught:
                    driver.parse_args(["--model", "fixture-00001-of-00002.gguf", *options])
                self.assertEqual(caught.exception.code, 2)

    def test_invalid_model_is_a_usage_error_before_any_run(self):
        for model in ("", ".", "fixture.gguf", "fixture-00002-of-00002.gguf"):
            for mode in (["--cpu-isolation-only"],
                         ["--gpu", "0", "--confirm-exclusive-gpu"]):
                with self.subTest(model=model, mode=mode):
                    err = io.StringIO()
                    with contextlib.redirect_stderr(err), \
                         patch.object(driver, "command") as command, \
                         patch.object(driver, "run") as run, \
                         patch.object(driver.os, "umask") as umask:
                        with self.assertRaises(SystemExit) as caught:
                            driver.main(["--model", model, *mode])
                    self.assertEqual(caught.exception.code, 2)
                    self.assertIn("--model must name the target first shard", err.getvalue())
                    command.assert_not_called()
                    run.assert_not_called()
                    umask.assert_not_called()

    def test_full_mode_keeps_explicit_gpu_confirmation(self):
        args = driver.parse_args(["--model", "fixture-00001-of-00002.gguf", "--gpu", "0",
                                  "--confirm-exclusive-gpu", "--layers"])
        self.assertFalse(args.cpu_isolation_only)
        self.assertTrue(args.layers)


def digest(data):
    return hashlib.sha256(data).hexdigest()


class ModeTest(unittest.TestCase):
    def scenario(self, defect=None, full=False):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for name in ("build/reference-logits", "build/reference-greedy",
                         "build/example.spv", "build/iq-tables.bin",
                         "build/citron-native/citron_native.so",
                         "diagnostics/reference-logits.cpp", "diagnostics/reference-greedy.cpp",
                         "diagnostics/issue8/example.py"):
                p = root / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(b"fixture")
            model = root / "fixture-00001-of-00002.gguf"
            ple = root / "fixture-00002-of-00002.gguf"
            model.write_bytes(b"model")
            ple.write_bytes(b"ple")
            fixture = struct.pack("<II", 1, 2)
            logits = struct.pack("<64f", *range(64))
            if defect == "truncated":
                logits = logits[:-4]
            if defect == "nonfinite":
                logits = struct.pack("<f", float("nan")) + logits[4:]
            calls, commands = [], []

            def fake_command(*args):
                commands.append(args)
                if args[0] == "vulkaninfo":
                    if not full:
                        raise AssertionError("CPU-only mode enumerated Vulkan")
                    return "GPU0:\n deviceName = RX 9070\n driverName = radv\n"
                if args == ("git", "-C", "deps/llama.cpp", "rev-parse", "HEAD"):
                    return driver.PIN
                if args == ("git", "rev-parse", "HEAD"):
                    return "fixture-source"
                if args[0] == "git":
                    return ""
                return "fixture"

            def audit_log(count):
                row = {"status":"ok", "count":1, "device":"CPU",
                       "host_buffer":True, "compute_bytes":16}
                if defect == "gpu-backend":
                    row["device"] = "GPU"
                return ("reference context: requested=32768 actual=32768 kv=Q8_0\n" +
                        ("issue8-scheduler " + json.dumps(row) + "\n")*count)

            def fake_run(out, name, args, env, permitted=(0,)):
                calls.append(name)
                stdout = out / f"{name}.stdout"
                stderr = out / f"{name}.stderr"
                stdout.write_bytes(b"")
                stderr.write_text("")
                if name == "fixture":
                    (out / "fixed.bin").write_bytes(fixture)
                elif name == "build-audit":
                    pass
                elif name in ("cpu-audited", "cpu-baseline"):
                    if name == "cpu-audited":
                        self.assertIn("LD_PRELOAD", env)
                        self.assertNotIn("CITRON_REFERENCE_VULKAN", env)
                        stderr.write_text(audit_log(2))
                    else:
                        self.assertNotIn("LD_PRELOAD", env)
                    stdout.write_bytes(logits)
                elif name == "cpu-greedy":
                    stderr.write_text(audit_log(17) + "reference-greedy summary: " +
                                      json.dumps({"requested":16,"emitted":16,
                                                  "termination":"count","mode":"strict"}) + "\n")
                    stdout.write_text("1\n"*16)
                    if defect == "mutation":
                        (root/"build/example.spv").write_bytes(b"changed")
                elif full and name in ("gpu-production", "gpu-split32", "gpu-split0"):
                    pass
                elif full and name == "ordinary-continuation":
                    stdout.write_text(json.dumps({"results":{k:{"parity":False} for k in
                                                           ("cli","server_cold","server_warm")}}))
                    self.assertEqual(permitted, (0,2))
                else:
                    self.fail(f"unexpected run: {name}")
                return stdout

            args = ["--model", str(model)]
            args += ["--gpu", "0", "--confirm-exclusive-gpu"] if full else ["--cpu-isolation-only"]
            output = io.StringIO()
            err = io.StringIO()
            old_umask = os.umask(0o077)
            try:
                with patch.multiple(driver, ROOT=root, MODEL1=digest(b"model"),
                                    MODEL2=digest(b"ple"), FIXTURE=digest(fixture),
                                    POSITIONS=2, VOCAB=32, command=fake_command, run=fake_run), \
                     patch.object(driver,"compare",return_value={"status":"INVESTIGATE",
                                    "mismatches":[1],"grouped_production_mismatches":[]}) as compare, \
                     contextlib.redirect_stdout(output), contextlib.redirect_stderr(err):
                    code = driver.main(args)
                    self.assertEqual(compare.call_count, int(full))
            finally:
                os.umask(old_umask)
            if not full:
                self.assertNotIn("gpu-production",calls)
                self.assertFalse(any(c[0]=="vulkaninfo" for c in commands))
            if defect:
                self.assertEqual(code,1)
                self.assertNotIn("CPU_ONLY_ISOLATION_VERIFIED",output.getvalue())
                self.assertIn("issue8 incomplete",err.getvalue())
            else:
                report = json.loads(output.getvalue())
                provenance = json.loads((Path(report["evidence"])/"provenance.json").read_text())
                if full:
                    self.assertEqual(code,2)
                    self.assertEqual(report["status"],"INVESTIGATE")
                    self.assertEqual(report["r2"],"BLOCKED_PENDING_DISPOSITION")
                else:
                    self.assertEqual(code,0)
                    self.assertEqual(report["status"],"CPU_ONLY_ISOLATION_VERIFIED")
                    self.assertEqual(report["r2"],"FUNCTIONAL_CHECKS_AND_DISPOSITION_REQUIRED")
                    self.assertIsNone(provenance["vulkan_device"])
                    self.assertFalse(provenance["explicit_gpu_exclusivity_confirmation"])

    def test_cpu_only_stops_after_verified_audit(self):
        self.scenario()

    def test_cpu_only_rejects_invalid_evidence(self):
        for defect in ("gpu-backend","truncated","nonfinite","mutation"):
            with self.subTest(defect=defect):
                self.scenario(defect=defect)

    def test_full_mode_preserves_numerical_failure(self):
        self.scenario(full=True)


if __name__ == "__main__":
    unittest.main()

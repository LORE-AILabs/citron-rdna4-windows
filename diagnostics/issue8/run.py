#!/usr/bin/env python3
"""Serial RX 9070 reproduction. Never changes kernels, starts/stops other
processes, downloads weights, or claims R2 acceptance."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from datetime import datetime, timezone
from analyze import check_audit, compare, trace_compare, routing_compare, vectors

ROOT=Path(__file__).resolve().parents[2]
FIXTURE="328338bc8cdcf1289572c30eb3f432b02e05f3c2ff104d2a511b62ee7ccf3c40"
MODEL1="6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033"
MODEL2="419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4"
PIN="7258196bf3df9cd7d78e8a00111f5412cf8c55da"
MODEL_SUFFIX="-00001-of-00002.gguf"
CAP=32768
POSITIONS=23
VOCAB=248320

def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for chunk in iter(lambda:f.read(8*1024*1024),b""):
            h.update(chunk)
    return h.hexdigest()

def command(*cmd):
    return subprocess.check_output(cmd,cwd=ROOT,text=True).strip()

def runtime_env():
    return {k:v for k,v in os.environ.items() if not k.startswith("CITRON_") and k!="LD_PRELOAD"} | {
        "CITRON_HOST_STAGING":"1","CITRON_VRAM_GUARD_MIB":"512","CITRON_VRAM_RESERVE_MIB":"512"}

def run(out, name, args, env, permitted=(0,)):
    print(f"[issue8] {name}",flush=True)
    with (out/f"{name}.stderr").open("wb") as err, (out/f"{name}.stdout").open("wb") as stdout:
        child=subprocess.run([str(x) for x in args],cwd=ROOT,env=env,stdout=stdout,stderr=err)
        if child.returncode not in permitted: raise subprocess.CalledProcessError(child.returncode,args)
    return out/f"{name}.stdout"

def parse_args(argv=None):
    p=argparse.ArgumentParser(description=__doc__, epilog=(
        "Use --cpu-isolation-only for the focused CPU regression. The optional full comparison "
        "still returns 2 for numeric mismatches. No mode by itself closes R2."))
    p.add_argument("--model",type=Path,required=True,help=f"validated first GGUF shard (*{MODEL_SUFFIX})")
    p.add_argument("--gpu",type=int,help="required for the full GPU comparison")
    p.add_argument("--confirm-exclusive-gpu",action="store_true")
    p.add_argument("--cpu-isolation-only",action="store_true",
                   help="audit CPU-only reference scheduling and noninterference; do not run GPU comparisons")
    p.add_argument("--allow-dirty",action="store_true",help="record a diagnostic working-tree run only")
    p.add_argument("--layers",action="store_true",help="optional deeper layer capture (post-beta research unless needed to diagnose a blocker)")
    args=p.parse_args(argv)
    if args.cpu_isolation_only:
        if args.layers or args.gpu is not None or args.confirm_exclusive_gpu:
            p.error("--cpu-isolation-only cannot be combined with GPU or layer options")
    elif args.gpu is None or not args.confirm_exclusive_gpu:
        p.error("full comparison requires --gpu and --confirm-exclusive-gpu")
    if args.gpu is not None and args.gpu<0: p.error("GPU must be nonnegative")
    if not str(args.model).endswith(MODEL_SUFFIX):
        p.error(f"--model must name the target first shard (*{MODEL_SUFFIX}); check CITRON_MODEL")
    return args

def verify_unchanged(source,status,subs,artifact_hashes,diagnostic_hashes):
    if source!=command("git","rev-parse","HEAD") or status!=command("git","status","--porcelain","--ignore-submodules=none") or subs!=command("git","submodule","status","--recursive"):
        raise ValueError("source identity changed during run")
    if any(sha(ROOT/name)!=digest for name,digest in (artifact_hashes|diagnostic_hashes).items()):
        raise ValueError("diagnostic or compiled artifact changed during run")

def main(argv=None):
    args=parse_args(argv)
    os.umask(0o077)
    model=args.model.absolute()
    shard2=Path(str(model)[:-len(MODEL_SUFFIX)]+"-00002-of-00002.gguf")
    out=ROOT/"build"/"issue8"/datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    out.mkdir(parents=True,exist_ok=False)
    try:
        source=command("git","rev-parse","HEAD")
        status=command("git","status","--porcelain","--ignore-submodules=none")
        subs=command("git","submodule","status","--recursive")
        if status and not args.allow_dirty: raise ValueError("clean committed source required (or --allow-dirty for nonfinal evidence)")
        if any(line.startswith(("+","-","U")) for line in subs.splitlines()): raise ValueError("unpinned submodule")
        if command("git","-C","deps/llama.cpp","rev-parse","HEAD")!=PIN: raise ValueError("llama.cpp pin differs")
        device=None
        if not args.cpu_isolation_only:
            vulkan=command("vulkaninfo","--summary")
            device=re.search(rf"(?ms)^GPU{args.gpu}:\s*(.*?)(?=^GPU\d+:|\Z)",vulkan)
            if not device or not re.search(r"\bRX 9070\b(?!\s+XT\b)",device.group(1)) or not re.search(r"driverName\s*=\s*radv\b",device.group(1),re.I):
                raise ValueError("selected Vulkan device is not RX 9070 RADV")
        if (sha(model),sha(shard2))!=(MODEL1,MODEL2): raise ValueError("model or PLE hash mismatch")
        env=runtime_env()
        exe=ROOT/"build/reference-logits"
        greedy=ROOT/"build/reference-greedy"
        if not exe.is_file() or not greedy.is_file(): raise ValueError("build references first: JOBS=8 rake reference")
        artifacts=sorted((ROOT/"build").glob("*.spv"))+sorted((ROOT/"build/citron-native").glob("citron_native.*"))
        artifacts += [ROOT/"build/iq-tables.bin",exe,greedy]
        if not any(f.suffix==".spv" for f in artifacts) or not any(f.name.startswith("citron_native.") for f in artifacts):
            raise ValueError("native extension and compiled shaders required")
        artifact_hashes={str(f.relative_to(ROOT)):sha(f) for f in artifacts if f.is_file()}
        diagnostic_paths=[f for f in sorted((ROOT/"diagnostics/issue8").glob("*")) if f.is_file()]
        diagnostic_paths += [ROOT/"diagnostics/reference-logits.cpp",ROOT/"diagnostics/reference-greedy.cpp"]
        diagnostic_hashes={str(f.relative_to(ROOT)):sha(f) for f in diagnostic_paths}
        meta={"source":source,"dirty":bool(status),"submodules":subs,"vulkan_device":device.group(1) if device else None,
              "mode":"cpu-isolation-only" if args.cpu_isolation_only else "full-comparison",
              "gpu":args.gpu,"model_shard_hashes":[MODEL1,MODEL2],"reference_sha256":sha(exe),
              "reference_greedy_sha256":sha(greedy),"compiler":command(os.environ.get("CXX","c++"),"--version").splitlines()[0],
              "capacity":CAP,"positions":POSITIONS,"vocab":VOCAB,"candidate_count":20,
              "fixture_sha256":FIXTURE,"explicit_gpu_exclusivity_confirmation":args.confirm_exclusive_gpu,
              "citron_env":{k:v for k,v in env.items() if k.startswith("CITRON_")},
              "diagnostic_files":diagnostic_hashes,"compiled_artifacts":artifact_hashes,
              "reference_ldd":command("ldd",str(exe)),"greedy_ldd":command("ldd",str(greedy))}
        (out/"provenance.json").write_text(json.dumps(meta,indent=2))
        fixture=out/"fixed.bin"
        run(out,"fixture",["ruby","diagnostics/make-fixed-23-tokens.rb",model,fixture],env)
        if fixture.stat().st_size!=4*POSITIONS or sha(fixture)!=FIXTURE: raise ValueError("fixture hash or geometry mismatch")
        audit=out/"cpu-scheduler-audit.so"
        run(out,"build-audit",[os.environ.get("CXX","c++"),"-std=c++17","-Wall","-Wextra","-Werror","-shared","-fPIC",
            "-Ideps/llama.cpp/ggml/include","diagnostics/issue8/cpu-scheduler-audit.cpp","-ldl","-o",audit],env)
        cpu_env=env|{"CITRON_REFERENCE_CONTEXT":str(CAP)}
        audited=cpu_env|{"LD_PRELOAD":str(audit)}
        # Require actual successful scheduler calls, then confirm interposition
        # does not change the normal CPU output.
        cpu=run(out,"cpu-audited",[exe,model,fixture],audited)
        audit_result=check_audit((out/"cpu-audited.stderr").read_text(errors="replace"),CAP,POSITIONS)
        baseline=run(out,"cpu-baseline",[exe,model,fixture],cpu_env)
        if sha(cpu)!=sha(baseline): raise ValueError("auditor changed CPU output or CPU is unstable")
        g=run(out,"cpu-greedy",[greedy,model,fixture,str(CAP),"16","strict"],audited)
        greedy_audit=check_audit((out/"cpu-greedy.stderr").read_text(errors="replace"),CAP,POSITIONS+15)
        greedy_summary=[line for line in (out/"cpu-greedy.stderr").read_text(errors="replace").splitlines() if line.startswith("reference-greedy summary: ")]
        if len(greedy_summary)!=1 or json.loads(greedy_summary[0].split(": ",1)[1])!={"requested":16,"emitted":16,"termination":"count","mode":"strict"}:
            raise ValueError("greedy summary mismatch")
        greedy_ids=[int(x) for x in g.read_text().splitlines()]
        if len(greedy_ids)!=16 or any(not 0<=x<VOCAB for x in greedy_ids): raise ValueError("invalid greedy reference IDs")
        (out/"cpu-isolation.json").write_text(json.dumps({"logits":audit_result,"greedy":greedy_audit,"noninterference":True},indent=2))
        if args.cpu_isolation_only:
            # The full comparison performs these geometry/finite checks while
            # comparing vectors. Preserve them in the focused CPU-only path.
            for _ in vectors(cpu,VOCAB,POSITIONS):
                pass
            verify_unchanged(source,status,subs,artifact_hashes,diagnostic_hashes)
            print(json.dumps({"status":"CPU_ONLY_ISOLATION_VERIFIED","dirty":bool(status),
                              "evidence":str(out),"r2":"FUNCTIONAL_CHECKS_AND_DISPOSITION_REQUIRED"}))
            return 0
        common=["ruby","diagnostics/issue8/gpu-trace.rb","--gpu",str(args.gpu),"--capacity",str(CAP)]
        prod=run(out,"gpu-production",common+["--mode","production",model,fixture],env)
        sparse=run(out,"gpu-split32",common+["--mode","grouped",model,fixture],env)
        dense=run(out,"gpu-split0",common+["--mode","grouped",model,fixture],env|{"CITRON_ATTN_SPLIT":"0"})
        result=compare(cpu,sparse,prod,VOCAB,POSITIONS,20,dense)
        (out/"comparison.json").write_text(json.dumps(result,indent=2,allow_nan=False))
        if result["grouped_production_mismatches"]:
            raise ValueError("grouped full logits fail production-candidate equivalence; do not reason from grouped trace")
        if args.layers:
            captures=out/"cpu-captures"
            captures.mkdir()
            traced_cpu=run(out,"cpu-traced",[exe,model,fixture,captures,
                "l_last-[0-9]+|hc_mixed-0|linear_attn_qkvz-0"],audited)
            check_audit((out/"cpu-traced.stderr").read_text(errors="replace"),CAP,POSITIONS)
            if sha(traced_cpu)!=sha(cpu): raise ValueError("CPU callback instrumentation changes logits")
            cpu_layer=out/"cpu-layers.f32"
            with cpu_layer.open("xb") as f:
                for layer in range(40):
                    for pos in range(POSITIONS):
                        raw=(captures/f"{pos}-l_last-{layer}.bin").read_bytes()
                        if len(raw)!=8192*4: raise ValueError("CPU residual capture geometry mismatch")
                        f.write(raw)
            for split,expected in [(32,sparse),(0,dense)]:
                captured=run(out,f"layer-split{split}",common+["--mode","grouped","--group","1","--trace",
                    out/f"layer-split{split}.f32",model,fixture],env|{"CITRON_ATTN_SPLIT":str(split)})
                if sha(captured)!=sha(expected): raise ValueError(f"group=1 instrumentation differs for split {split}")
            rows=trace_compare(out/"layer-split0.f32",out/"layer-split32.f32",40,POSITIONS,8192)
            (out/"layer-comparison.json").write_text(json.dumps(rows,indent=2,allow_nan=False))
            rows=trace_compare(cpu_layer,out/"layer-split32.f32",40,POSITIONS,8192)
            (out/"cpu-gpu-layer-comparison.json").write_text(json.dumps(rows,indent=2,allow_nan=False))
            # The first hc_mixed-0 capture is attention; second is FFN. Fail
            # closed if the pinned naming/occurrence contract was not observed.
            for pos in (0,2,14,19):
                if not (captures/f"{pos}-hc_mixed-0.1.bin").is_file():
                    raise ValueError("missing second layer-0 mixer; verify the attention capture")
            run(out,"qkv-reconstruction",["ruby","diagnostics/check-qkv-reference.rb",model,captures,captures,str(args.gpu)],env)
            # Each replay verifies its full layer-7 output is byte-identical to
            # the corresponding original trace before reporting route/codes.
            routing=[]
            for split in (0,32):
                routing.append(run(out,f"routing-split{split}",["ruby","diagnostics/check-layer-routing.rb",
                    model,fixture,out/f"layer-split{split}.f32",str(args.gpu)],env|{"CITRON_ATTN_SPLIT":str(split)}))
            rows=routing_compare(*routing,POSITIONS)
            (out/"routing-comparison.json").write_text(json.dumps(rows,indent=2,allow_nan=False))
        continuation=run(out,"ordinary-continuation",["ruby","diagnostics/issue8/continuation.rb",
            model,fixture,g,str(args.gpu),str(CAP),"4096","16"],env,permitted=(0,2))
        continued=json.loads(continuation.read_text())
        parity=all(continued["results"][name]["parity"] is True for name in ("cli","server_cold","server_warm"))
        verify_unchanged(source,status,subs,artifact_hashes,diagnostic_hashes)
        print(json.dumps({"status":result["status"],"mismatches":result["mismatches"],"evidence":str(out),
                          "continuation_parity":parity,"r2":"BLOCKED_PENDING_DISPOSITION"}))
        return 2 if result["mismatches"] or not parity else 0
    except (OSError,ValueError,subprocess.CalledProcessError,TypeError) as e:
        print(f"issue8 incomplete: {e}; evidence retained: {out}",file=sys.stderr)
        return 1
if __name__=="__main__": sys.exit(main())

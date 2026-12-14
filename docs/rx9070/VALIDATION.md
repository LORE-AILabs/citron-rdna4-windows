# Validation protocol

## Reproduction (local)
```sh
git clone https://github.com/tmasabari/citron-rdna4.git
cd citron-rdna4
git submodule update --init
git rev-parse HEAD
git submodule status
vulkaninfo --summary
rake compile
rake test
bin/citron --help
bin/citron-bench --help
```
After G1, use actual GPU index and exact compatible model:
```sh
export MODEL=/absolute/path/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
vulkaninfo --summary
read -r -p 'Vulkan index of the discrete GPU: ' GPU
export GPU
printf 'Write a Python function to merge sorted lists.\n' | bin/citron --model "$MODEL" --gpu "$GPU" --context-size 8192 --max-output-tokens 256 --temperature 0
bin/citron-bench ordinary --gpu "$GPU" --model "$MODEL" --context-size 16384 --prompt /absolute/path/preformatted-prompt.txt --prefill-batch 256
```
Check benchmark GPU selection/options in pinned source; ensure selected device matches. Built-in python/english prompts may be ~65K and do not fit an 8K context; use appropriately sized preformatted prompt files. Draft benchmark only after fit:
```sh
bin/citron-bench dflash --gpu "$GPU" --model "$MODEL" --draft "$DRAFT" --context-size 16384 --prompt /absolute/path/preformatted-prompt.txt
```
Server after stable smoke test: rake chat_ui if needed; bin/citron --listen 8080 --model "$MODEL" --gpu "$GPU" --context-size 16384 --cache-sessions 1 --cache-ram 4096. Engine tuning flags --prefill-batch and --dflash2-* are now accepted with --listen; --raw-prompt remains stdin-only. Use the consolidated handover for the current one-shot workflow.

## Matrix
| Workload | Context | Output | Modes |
|---|---:|---:|---|
| Short correctness | 8192 | 256 | ordinary greedy, reference |
| Short decode | 8192 | 4096 | ordinary, draft, Strata |
| 8K prompt | 16384 | 256/1024 | ordinary, draft |
| 22K agent prompt | 32768 | 1024/4096 | ordinary, draft, Strata |
| 32K prompt | 65536 | 256/1024 | only after fit |
| 65K prompt | 131072 | 256 | ordinary, DFlash2 after fit |
| Near 128K (e.g. 127K tokens) | 131072 | 256+ | mandatory ordinary and DFlash2 |
| Near 256K (e.g. 261K tokens) | 262144 | 256+ | mandatory ordinary and DFlash2; streamed if needed |
| Sustained long generation | 131072 / 262144 | 4096 | mandatory DFlash2; prompt sized to leave room |
| Boundary/rollback | minimum fitting | varied | draft widths, sessions |

Run warm-up then at least 3 measured repeats per configuration, same input and settings, distinguish cold/warm cache, report median and spread. Record prompt tokens, emitted tokens including reasoning, prefill/decode elapsed, TTFT, peak dedicated VRAM and host RAM, driver budget, GPU clocks/power/temperature if available, draft acceptance and verifier times. Use sysfs amdgpu memory counters where available plus allocation logs; do not infer VRAM fit solely from successful output. Avoid concurrent workloads.

## Acceptance
G0: build/test logs, pinned environment and model hashes.
G1: correct discrete GPU selected, feature checks and smoke test; upstream behavior preserved by tests/review (physical XTX validation may be unavailable).
G2: no allocation failure, no unplanned system-memory spill, measured headroom >= configured reserve, deterministic budget error and cleanup tests.
G3: numerical tolerance justified against reference; greedy exact token equality on stable fixtures (investigate near-ties), correct expert routing/tails; no regressions outside measurement noise. Promote only meaningful median improvement (proposed >=5% targeted workload, no >3% regression on agreed secondary workloads unless documented and accepted).
G4: accepted prefix and rollback correctness, greedy match on stable fixtures, sampling distribution tests rather than same-seed text guarantee, net speedup over ordinary. Both 128K and 256K total context must pass actual near-capacity generation and sustained output; short-prompt allocation is insufficient. Preserve strict existing diagnostics, investigate first divergent tensor and legitimate rounding separately.
G5: repeated sessions and cache correctness, API smoke/streaming, no OOM or stale state, reproducible comparison and known limitations. No speculative deployment before mandatory correctness/capacity gates.

Targets (not guarantees): match/exceed existing Strata ~139 tok/s short decode and ~4768 tok/s 22K prefill in controlled tests; stretch 200+ code tok/s. No requirement to reproduce XTX 300. Report failure honestly.

## Evidence schema
Store compact results under docs/rx9070/results/ with date, commit, submodule, device/driver, model hashes, command, input hash/token count, seed, context, batch, draft settings, timings, memory, test outcome and log location. Keep private prompts and large logs outside Git.

For the integrated implementation, run rake policy_test and the scripts in [CONSOLIDATED-HANDOVER.md](CONSOLIDATED-HANDOVER.md); the sweep includes exact commands, sampled memory, median/range and emitted-token counts when reported.

## Active KV validation additions
Use KV-STREAMING-DESIGN.md for residency planner, byte-exact gather, causal selection, page/slot mapping and pinning, commit/rollback, cancellation and cache isolation. Verify resident oracle on fitting contexts and reference traces at long capacity; record cold transfers, cache hits, bytes per emitted token, per-process resident VRAM/GTT, board peaks and actual system RAM. Measure near-capacity and 4096-output probes at both mandatory contexts, at least three measured repeats for promoted configs plus soak. 512 MiB guard remains baseline. No unintended weight spill, silent quality/context change or relaxed diagnostics. Exact matched Strata comparison only when available; XTX physical regression remains explicit external blocker. Performance aspirations 250–300+ speculative decode and 4500–5000+ prefill, not guarantees.

## PF06–PF08 acceptance addendum

Run the exact baseline and independent/combined flags documented in PF06-PF08-OPTIMIZATION.md. Run new check-rdna4-prefill diagnostic (strict bytes), changed shader validation, strict long/short verifier, frozen HTTP short-tail append/rewind/park/cancel tests and repeatable performance/VRAM measurements. Use no output tolerance relaxation or silent fallback. Native physical4096 only for measured baseline; 16K allocator failure remains open. Track candidate selection and any failures in STATUS.

## PF08 P0 gate (supersedes prior native16-tail acceptance)

Follow PF08-CORRECTNESS.md; mode25 retired, mode26 commits eight known tokens via existing verifier. Require strict target KV, recurrence, PLE history, all five features, confirmed draft ring/forecast and next logits hashes, then fixed greedy HTTP output parity and cache/long-context tests. Record any mismatch; no tolerance relaxation. Native slots already built, new source Ruby only.

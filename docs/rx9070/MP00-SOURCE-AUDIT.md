# MP00 source audit and profiling plan

Companion to [MP00-A-D-RDNA4-NATIVE-STUDY.md](MP00-A-D-RDNA4-NATIVE-STUDY.md), which supersedes preliminary external conclusions. Target source 59b7eb155021a74da4b3d61a2bcc3e9d1eef4447. Research only. No physical profiling performed.

## Historical baseline

See results/2026-12-14-dflash2-candidate.md, docs/release/STATUS.md. Physical candidate 3f0d685bb38c3bc0db7765d1477212d71b9ecb08; 64K allocation, logical16384/physical4096, greedy, one measured trial after warmup.

| Fixture | Ordinary | Fixed DFlash2 | Fixed + PF08 | PF08 acceptance |
|---|---:|---:|---:|---:|
| 326 input /4096 synthetic output |168.17|537.15|535.75|99.17%|
| 22014 input /624 natural EOS |166.10|322.09|321.83|63.85%|

Rates tok/s. Synthetic 516 rounds, ~7.94 emitted/round, ~14.8 ms implied round time (not component profiling). Real workload 1.94x vs 3.19x synthetic. Acceptance alone does not establish bottleneck. 256K historical 148.86 ordinary /415.31 speculative with independent reference blocked. No production promotion or new measurements.

## Existing diagnostics

- bin/citron-bench ordinary --profile decode/weights/gate-replay; dflash --profile draft; verify --profile 2 through 8; routes --fetch.
- diagnostics/bench-qwen4-verifier measures widths 1–8, discards two warmups from 13 trials, reports checkpoint+verify and restore timing and strict accepted-prefix/next-logit parity. Zero-accept synthetic restore timing is not real speculative throughput. Category replay perturbs timing. Logical active packed weight bytes / time is not physical DRAM bandwidth.
- dflash2.rb measures draft injection, verification and commit time; use existing counters before adding opt-in expert overlap instrumentation.
- Weights.load repacks at load; measure startup separately. MappedRows PLE gather, KV/recurrent state, output head and dispatch/sync are independent costs.

## Local protocol

Stop competing GPU engines. Use exact source/gitlinks, pinned target, resolved PLE and draft hashes, prompt hash and actual token counts. Record selected GPU, Vulkan/RADV driver, Ruby, power/clocks and idle VRAM/GTT. Use explicit GPU and 512 MiB guard/reserve. Run committed synthetic fixture and genuine private ~22K-token agent fixture separately. Use diagnostics/mp00-profile.sh dry run then run. One warmup + five trials per ordinary and fixed DFlash2, separately profile decode/weights/gate replay, draft, verifier widths and expert routes. Verify actual emitted counts, EOS, output hashes and strict token-ID parity using existing dflash2-acceptance.rb; script does not automatically certify parity or compute statistics. Profiler timings must not be mixed with unprofiled rates. Capture real unique experts/round, overlap and accepted prefix distribution if supported; route replay is diagnostic only. Record p50, variability, all failures and actual memory reserve; optional RADV/RGP traces if supported. Do not commit raw outputs, user prompt, logs or host paths.

| Bottleneck | Conditional next action |
|---|---|
| Unaligned load/reconstruction | Compare current compact/raw/new SoA with identical arithmetic |
| Expert verification | Improve grouping/reuse and adaptive cost after real routing measurements |
| CPU/dispatch gaps | Reduce synchronization with strict lifecycle parity |
| KV/PLE traffic | Separate memory placement experiment |
| Startup only | Persistent versioned sidecar only if worthwhile |
| Near bandwidth ceiling | Improve committed tokens per target pass |

Reference profiling: https://docs.vulkan.org/guide/latest/profiling.html ; https://gpuopen.com/rgp/ . Do not substitute HIP profiler for Vulkan workload. Existing beta and EX05/EX06 gates unchanged. No new model downloads or external source imports.

Privacy: research commit identities were rewritten to public GitHub noreply metadata during closure; the branch public-history guard passes. Raw evidence remains local; hosting-side review of older copies remains separate. Ordinary beta and EX05/EX06 gates are unchanged.

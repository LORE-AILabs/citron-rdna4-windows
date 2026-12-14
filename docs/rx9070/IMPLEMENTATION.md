# Engineering requirements and historical gate design

Historical gate design and acceptance criteria; for current single-round release use [CONSOLIDATED-HANDOVER.md](CONSOLIDATED-HANDOVER.md). Keep evidence and results separated by gate without requiring sequential handoffs.

## G0 — Reproduce and instrument
Capture git rev-parse HEAD, git submodule status, lspci, vulkaninfo --summary and full relevant Vulkan features/limits, driver/ICD, GPU memory baseline, CPU and RAM. Build rake compile and rake test; rake chat_ui only if UI required. Record build logs and dependencies. Select discrete GPU by explicit --gpu index; do not accidentally use iGPU. Verify model shard metadata and checksums. Reuse exact compatible local files with symlinks if needed.

## G1 — Compatibility
Modify src/compute.c to preserve XTX default and allow explicit RX 9070/gfx1201 (including common driver name variants); use vendor, device class and capability checks; do not let generic AMD name select iGPU inadvertently. Validate compute queue, required subgroup behavior, integer dot product, buffer/descriptor/push limits, actual cooperative matrix extension and 16x16 FP16 input / FP32 accumulation properties; fail clearly or choose a proven non-matrix path. Do not assume cooperative matrix element layout is portable. Log selected device and features. Make GGML_NATIVE configurable only if necessary; test Zen5 native path. Update CLI help. Test matching, rejection, explicit index and baseline XTX behavior. No shader changes yet.

## G2 — Memory fit (P0)
Before GPU upload calculate unique resident arena, weights subset, shared workspace once, target KV, state, draft buffers, staging placement and driver headroom. Use 64-bit byte accounting; account for arena alignment and shared/borrowed ownership. Query VK_EXT_memory_budget if supported and available; otherwise log conservative heap estimate. Track actual allocations/heap usage and failures. Start reserve 512 MiB configurable, adjust from evidence; no silent host spill. Preflight fail with actionable breakdown and reduced context/batch suggestions. Ensure cleanup of partial allocations. Test pure planner with synthetic budgets and boundary cases.
Test ordinary IQ3 at 8K/16K, then 32K/64K; compare IQ2_S if necessary. Sweep batch 128/256/512/768/1024; explicitly measure 4096 only if budget allows. Introduce opt-in bounded batch override for server through existing PromptCache.bind and validate it; server override is now implemented. Prefer minimal shared policy rather than duplicating scheduler. Do not automatically change model quality or context behind user's back. Active KV streaming is now required if full-resident 128K/256K DFlash2 cannot fit; follow KV-STREAMING-DESIGN.md. Host expert streaming and additional KV compression remain deferred until measured necessity.

## G3 — Kernel tuning (P1)
Use existing benchmark profiles and diagnostics to rank GPU time. Decode: tile_matvec, compact_dot/tile_dot, fused FFN, routing/reductions, memory coalescing. Prefill: dense/routed WMMA, expert segmentation/reuse, Q8 activation preparation, sparse attention. Evaluate existing tile and subgroup variants first. Validate exact subgroup and cooperative matrix layout via micro-tests against scalar reference. Profile registers/occupancy, LDS, useful bytes and time; choose minimal RDNA4-specific variant only for measured bottleneck. Keep original path selectable. No blanket wave32 conversion, no unverified barrier removal, no unsafe fast math. Check output tails and partial expert segments. Independently review every shader change.

## G4 — DFlash2 correctness and mandatory long context (P0)
Use official compatible BF16 conversion quantized Q8_0 while preserving selector tensors in BF16. Fit target first, then account for draft features and verifier state. CLI test widths 2/4/8, cutoff and adaptive settings; note adaptive defaults differ for greedy versus sampling. Validate accepted-prefix rollback, KV and recurrent state, session rewind and boundaries. Measure emitted tokens/pass, accepted drafts/proposals, draft and verify latency, net throughput. Server tuning is already exposed. Preserve original algorithm; fix demonstrated scalar/multi-row numerical issues and validate both 128K and 256K actual context use, with active KV streaming where necessary. Retain upstream defaults.

## G5 — Production-like benchmark and integration
Compare same model/tokenizer, prompt IDs, context, cache state, seed/sampling, output length and stopping policy against Strata and unoptimized Citron. Tune prefill separately from decode; measure 22K agent prompt and 4096 output, long context if fit. Test OpenAI endpoint and streaming, cache isolation, repeated requests and restart. Keep loopback binding; single active sequence, no authentication upstream. Document exact config, reproduction steps, results and rollback. Only promote measured improvements.

## Validation dependencies within the single release
Build and smoke before long runs; establish memory fit before full profiling and performance comparisons. Validate all gates in the same local-agent round. Do not parallelize GPU benchmarks on one GPU. Independent static review can run concurrently with implementation, but merge only after validation. Defer new HIP backend, broad architecture support, multi-request concurrency, exotic quant and large refactors.

## Active priorities (override historical proposals)
R01/R02/R03 numerical correctness and R05 capacity are P0. Implement permanent diagnostics and driver-specific layout contract, then actual active KV residency, accepted-prefix transaction semantics and guarded 128K/256K speculative support. Run one integrated local round using the active handover, not sequential approvals. Optimize measured hotspots and publish profiles only after correctness. See LOCAL-EXECUTION-REVIEW.md and KV-STREAMING-DESIGN.md.

## Current performance work PF06–PF08

Current operator baseline wave2/128/64, 64K/physical4096, 3633.99 t/s fresh Hermes prefill. PF06 direct packed FP16 operand loads; PF07 streamed IQ2/IQ3 grid unpack without weight/precision changes; PF08 dedicated 16/8 prefill modes. See PF06-PF08-OPTIMIZATION.md. All are opt-in until device parity and repeatable gains; P0 capacity and correctness remain mandatory.

## PF08 correctness before throughput

Old 16/8 ordinary tail implementation failed greedy rendered output parity. New committed mode26 reuses verified width8 arithmetic and all-accepted commit; no additional native16 execution. See PF08-CORRECTNESS.md. Prioritize physical strict parity and cache rollback before promotion; no measured gain claimed.

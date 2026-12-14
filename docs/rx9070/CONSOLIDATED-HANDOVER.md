> Historical engineering handover; superseded for public beta by [current validation](VALIDATION.md) and [beta gates](../release/BETA.md). Do not treat old branches, old commands or mandatory 128K/256K research goals as the current beta contract.

# Active local mission — correctness and 128K/256K DFlash2

Historical development handover (not current beta instructions); reviewed code revision 96bcbb59bb5bda96e10e049029edc5a342c8d813. Previous one-shot round is archived at 96bcbb5 (historical internal revision). Read AGENTS.md, STATUS.md, LOCAL-EXECUTION-REVIEW.md, KV-STREAMING-DESIGN.md, CONTEXT.md, IMPLEMENTATION.md, VALIDATION.md and results/2026-12-13-local.md before edits.

## Mission

Execute all remaining correctness, active KV residency/streaming, 128K/256K speculative inference and performance work in one autonomous consolidated round. No intermediate user approvals or handoffs. 128K minimum and 256K final required capacity, both with DFlash2 and actual near-capacity prompts. Preserve ordinary deployment and existing model quality. Do not treat a short prompt loaded into a large allocation as success. Do not merge or enable speculative production preset before acceptance.

## Execution work packages (dependencies, not separate handoffs)

1. Pin source, submodules, model hashes, driver/device, baseline rollback 947a2c8 / 0da771e and corrected e8da13d. Run portable/native builds, tests and diagnostics. Retain guarded ordinary launcher. Stop competing GPU workloads.
2. Permanent reproducible probes: fragment layout, 50-case verifier replay, layer-by-layer reference capture, batch/tail/EOS oracle. Reproduce existing mismatch before editing; compare identical histories and model files, not arbitrary prompts. Preserve strict upstream verifier and document legitimate rounding separately; no artificial tolerance relaxation. Compare scalar split/fused, multi-row and prefill. Test subgroup and reduction assumptions, Delta, expert accumulation, sparse indexer, dispatch/barrier dependencies and exact reference semantics. Confirm first divergent op before patching. XTX upstream parity reported; do not rewrite DFlash2 or claim upstream broken without matched hardware evidence. Restrict driver/layout contract or safe fallback.
3. Fix demonstrated numerical defects and validate ordinary vs speculative candidate logits, accepted-prefix/rollback, recurrent/KV/PLE state, greedy stable fixtures and sampling distribution. Keep all width 2/4/8 modes. Investigate CPU-reference and cross-batch discrepancy. Commit tests and preserve upstream defaults.
4. Implement memory plan from actual GGUF and graph layouts, recover avoidable allocation overhead. Implement bounded active KV streaming according to KV-STREAMING-DESIGN.md as needed to fit both required capacities; retain resident fast path. Full pooled indexer, hot device-local KV, exact host cold backing and selected-row/page retrieval; bounded prefill staging, speculative dedup, async transfer optimization only after correctness. Update API/CLI, cache lifecycle, telemetry and diagnostics, tests for overflow, guard, cancellation, stale state, session parking. Use existing Vulkan architecture and transfer primitives; avoid silent migration/quality changes.
5. Run actual 128K/256K near-capacity and sustained output probes, widths, cold/warm sessions, repeated and cancellation/rollback, guard and memory counters. Keep 512 MiB guard as deployment baseline. Use portable tests, full native tests, SPIR-V validation, static analyzer and independent clean-room review. Compare resident oracle where fit; use reference traces at long context. Preserve current ordinary 128K.
6. Profile and optimize measured hotspots after correctness: backbone/routed WMMA, Delta, HC, attention and streaming bottlenecks. Sweep actual batch 512/1024/4096, resident capacity 16/32/64K, width/cutoff/adaptive. Optimize PCIe transfers/cache locality and end-to-end Hermes, not synthetic throughput alone. Historical 295 t/s speculative and 4768 t/s Strata prefill are unmatched; target 250–300+ decode and 4500–5000+ prefill where justified, not hard correctness tradeoffs. Compare Strata only with identical models/PLE/token IDs/sampling/output, otherwise record blocker.
7. Create tested speculative 128K/256K standalone and llama-swap presets only on passing gates; preserve ordinary presets and loopback. Document actual memory, commands, medians/range, actual generated tokens, quality/reference findings, transfer metrics, test counts, known limits and rollback. Update STATUS, docs and compact evidence. Commit validated changes on rx9070-optimized. Do not merge main until all requirements pass.

## Practical baseline

Use existing MODEL/DRAFT and the actual locally enumerated discrete GPU index; no redundant downloads. Run `rake policy_test`, `JOBS=8 rake compile test diagnostics`; read exact --help. Current ordinary launcher: deployment/rx9070/serve-ordinary.sh and llama-swap.yaml. Preserve `CITRON_HOST_STAGING=1` and `CITRON_VRAM_GUARD_MIB=512` for guarded tests. Existing matrix tool supports contexts, batches, widths, confidence, adaptive, --gpu, --drm-card, --hash-models and --dry-run; extend to streaming params and 256K as necessary. Proposed --kv-resident / --kv-stream / --kv-host-ram-mib are not yet implemented. Do not run them as existing commands. Record actual model paths without tracking weights/private prompts.

## Local agent prompt

Complete this entire mission in one autonomous execution. Apply KISS/YAGNI/DRY/Pareto and correctness before speed. Split complex work into focused independent tasks and verify independently; parallelize CPU/static work, not GPU runs on the same board. Preserve working baselines, current models and upstream XTX behavior. Implement all feasible fixes, tests, KV streaming and deployment, profile and measure, then commit. Do not stop after ordinary inference or a successful load; mandatory DFlash2 128K and 256K must pass actual near-limit generation and correctness. Only report genuine external blockers with reproducible evidence; never hide failures, weaken tests, silently change context/precision, or promote unsafe presets.

## P0 priority patch

Read [DFLASH-RDNA4-PARITY.md](DFLASH-RDNA4-PARITY.md) first. Run the baseline and scalar-arithmetic DeltaNet variant through the strict verifier, plus the independent scalar verification control. These are candidates for isolating/fixing the multi-row discrepancy, not validated fixes. Local execution must establish GPU correctness before proceeding to performance tuning and mandatory long-context work.

## Aggressive prefill optimization pass

Use [RDNA4-PREFILL-OPTIMIZATION.md](RDNA4-PREFILL-OPTIMIZATION.md) as the integrated PF01–PF05 execution plan. Preserve the physically validated e577e1b short verifier baseline, isolate server overhead, test native 16384 batch under the guard, validate each candidate separately then combined. Fix demonstrated integration issues and keep only measured wins. Do not promote unverified variants, silently shrink batch/context or disable the guard. Continue mandatory 128K/256K work after this pass.

## Native 16K failure recovery

Operator confirmed native batch16384 fails before GPU allocation due to temporary uint32 layout exhaustion in a single layer. Preserve --prefill-batch 16384 only with explicit CITRON_PREFILL_MICROBATCH=4096 (or request physical4096 directly); set checkpoint span32768. See RDNA4-PREFILL-OPTIMIZATION.md addendum. Do not remove allocator guards. Verify direct API, then llama-swap, phase counts and strict parity with original prefill kernels before A/B experimental variants. True native16K is not a requirement for logical span and remains unvalidated. Continue mandatory 128K/256K capacity work.

## PF06–PF08 active prefill pass

Read [PF06-PF08-OPTIMIZATION.md](PF06-PF08-OPTIMIZATION.md). Operator confirms wave2/128/64 at 3633.99 t/s; preserve this configuration as measured baseline (not production certification). Validate direct FP16 operand, IQ grid streaming and 16/8 prefill-only tails individually and combined with strict numerical and memory checks. New shader source requires rebuild. Keep larger tiles, explicit 4096 physical microbatch, guard512 and parity correction. Perform all feasible local tests in one round, commit measured winners only, then continue mandatory speculative capacity/active KV work.

## Regression recovery gate

PF06–PF07 microtests pass, combined throughput regresses, PF08 16-row dispatch observed. Preserve wave2/128/64/default/default baseline. Raw benchmark baseline HTTP500 not diagnosed because server stack unavailable. Pull latest diagnostics/isolation fix, rebuild, run policy and full tests, run fixed-width raw HTTP baseline with exact prompt; capture correlated request ID, phase, Vulkan status and full server log on failure. Validate raw greedy and sampled, cold repeats, PF07/PF08 separately; do not treat generic error as confirmed GPU regression. Preserve 128K/256K correctness/capacity mandate.

## Active PF08 P0 correctness gate

Read [PF08-CORRECTNESS.md](PF08-CORRECTNESS.md) first. VRAM conflict resolved, old PF08 changed greedy text; new committed eight-row mode26 replaces old 16/8 arithmetic. Run portable/full tests and strict device diagnostic on actual target/draft with 32K then 64K long fixture. Preserve baseline flags, memory guard and SHORT_TAILS=0 until parity. If mismatches localize first state/tap, correct and rerun. Do not continue experimental throughput promotion ahead of correctness and mandatory capacity gate.

## Current PF08 and operational gate

PF08 core physical parity passed 78/78 executions and controlled HTTP matching text, +93.99% short prefill. Recommended explicit SHORT_TAILS=1 for validated RX9070 test configuration only; remaining diverse sampled/cache stress and mandatory capacity open. HTTP monitoring and alias are Ruby-only; run new portable and full server tests, verify health/status/metrics and model discovery with existing launcher. See HTTP-MONITORING.md. Next core mission remains active KV streaming and 128K/256K.

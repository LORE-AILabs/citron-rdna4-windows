# EX06 — experimental long-context acceptance

**Reduced PR #3 scope:** [EX06 PR closure evidence](EX06-PR-CLOSURE.md) supersedes the original broad research gates below for this experimental static milestone only. The original gates remain open for follow-up research and production certification. Do not repeat completed hardware tests.

Base: f1508f002a0e0795e83deb57d19560f08cf06614. Candidate is isolated from ordinary beta. Prioritize memory correctness before throughput.

## Root causes and candidate

- Full target K/V arenas grow linearly with capacity; pooled index state also grows. Existing IQ3_XXS target, IQ4_NL PLE and cache encoding are retained. Do not lower model precision or truncate history.
- At 64K the historical DFlash2 plan was 15,247.92 MiB. On a 16,304 MiB board with 512 MiB reserve, 15,792 MiB is the maximum payload budget before additional overhead. With illustrative 10 full-attention layers, 2 KV heads and 256 head dimension, growth from 64K is approximately 720 MiB at 128K and 2160 MiB at 256K, excluding scratch changes.
- Experimental Vulkan sparse buffer binds whole interior 2 MiB-aligned K/V ranges to non-device-local host memory; all other bytes remain local. No new quantizer, shader address remap, dynamic page cache, DMA overlap, eviction or migration policy. GPU access to host memory is a capacity fallback, potentially slower. SparseBinding, a compatible queue, compatible memory types and binding alignment are mandatory. Reject unsupported hardware rather than silently alter context.
- Physical 8192/16384 graph schedules now use 64-bit symbolic planning addresses before liveness packing; final shader operands remain uint32. This eliminates symbolic namespace exhaustion, not physical memory or driver limits. A requested logical 16384 with physical 4096 is not evidence for native 16384.
- Host K/V budget is separate from PLE, draft selector, upload staging and parked prompt caches; monitor aggregate RAM. Planner is payload-only, not a measured allocation.

## Portable evidence

Ruby 3.3.8: sparse_kv_test, parameter_layout_test, memory_plan_test together: 10 runs, 4296 assertions, zero failures/errors/skips. Exact source and test git blob hashes verified against branch. C partition test compiled with -std=c11 -Wall -Wextra -Werror -fsanitize=undefined,address and passed. These do not validate Vulkan integration or numerical inference. Full build/CI pending.

## Local agent execution

Use clean worktree at candidate commit; record git revision, submodule status, Mesa/Vulkan, model/PLE/draft SHA256, DRM card and idle VRAM/GTT. Stop competing GPU workloads. Run rake policy_test and JOBS=8 rake compile test; native CI and shader validation must pass. Confirm sparseBinding and sparse queue using vulkaninfo. Never disable guards.

Set MODEL, DRAFT, GPU and CARD to actual local paths/index/card. In a clean shell:

    export CITRON_HOST_STAGING=1 CITRON_VRAM_BUDGET_MIB=16304
    export CITRON_VRAM_RESERVE_MIB=512 CITRON_VRAM_GUARD_MIB=512
    export CITRON_KV_HOST_BUDGET_MIB=4096 CITRON_MEMORY_TRACE=1
    unset CITRON_PREFILL_MICROBATCH CITRON_PREFILL_SHORT_TAILS
    export CITRON_RDNA4_DELTA_PARITY=1

Run model-aware CPU graph planning (built native dependencies required, no GPU allocation) first. For each host mode 0/1, context 65536/131072/262144 and physical batch 512/1024/4096/8192/16384, run ordinary and draft:

    CITRON_KV_HOST_BACKING=1 ruby diagnostics/ex06-plan.rb --model "$MODEL" --draft "$DRAFT" --context-size 262144 --prefill-batch 4096

Retain JSON, stderr and exit status for every case; expected OOM rejections are data, not passes. Confirm actual group sizes and host bytes. Check full-resident 128K/256K if it fits. Test only feasible cases on device first, and test fail-closed behavior separately.

For each context create deterministic fixtures tokenized with the target vocabulary, with independent near-capacity 256 and 4096 output budgets; ensure prompt actually occupies context minus output budget (including anchor, template and special tokens). Include positions around 2048/4096/8192/16384/65536/131072 and host/local page transitions. Never use a short prompt to certify long context.

    CITRON_KV_HOST_BACKING=1 ruby diagnostics/rx9070-matrix.rb --experimental --modes dflash --contexts 262144 --batches 4096 --widths 8 --gpu "$GPU" --drm-card "$CARD" --model "$MODEL" --draft "$DRAFT" --prompt "$PROMPT_256K" --limit 256 --warmups 1 --repeats 3 --seed 42 --temperature 0 --output build/ex06-256k-host

Run ordinary separately (--modes ordinary, no --draft). Repeat with host backing disabled where resident fits, and compare identical input/seed/options. Record actual physical batch and emitted tokens. Use verifier audit and deterministic token-ID/logit comparison, not only text similarity. For contexts that do not fit the resident RX9070, use an independent larger-memory reference with matching weights/quantization and document numerical tolerance. Exercise sampled decoding, width 2/4/8, adaptive and fixed, speculative rejection/rollback, append, rewind, session park/restore and cancel/retry. Test small-context and 64K ordinary beta regression with all experimental env unset. Capture VRAM/GTT peak, RSS, host available RAM, prefill/decode rate, acceptance rate and TTFT. Measure host backing cost separately; no throughput guarantee.

## Release gates (all pending)

G1 native C build, shader validation, complete portable suite. G2 hardware capability and exact guard behavior; no local VRAM oversubscription. G3 64K host/local parity and beta regression. G4 actual near-capacity 128K and 256K ordinary and DFlash2, both output budgets, numerical/cancellation/session parity. G5 native 8192/16384 actual full physical dispatch, not a microbatch alias; same-output parity. G6 throughput/memory comparison against baseline. If direct host access is too slow or unsupported, do not claim active streaming complete: implement explicit selected-page gather/hot cache with fence-safe reuse and differential attention tests using the separate KV streaming design. Do not merge or promote before review of these results.

Return machine-readable plan JSON, per-case logs and summary (pass/fail/blocked with exact cause). No threshold relaxation or silent fallback.

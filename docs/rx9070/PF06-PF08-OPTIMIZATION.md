# RX 9070 PF06–PF08 implementation and validation (2026-12-14)

**Final candidate decision:** retain wave2/128/64, default operands/grid and corrected PF08; 3900.78 PP / 318.16 TG on the long smoke and 535.75 TG on the sustained synthetic fixture. No new kernel changes. [Current evidence](results/2026-12-14-dflash2-candidate.md) and [parameters](DFLASH2-PARAMETERS.md).

**Frozen EX05 reference:** retain wave2/128/64, default operands/grid, physical4096, logical16384 and corrected PF08 mode26 with fixed width8. PF08 strict short/long parity 45/45; long smoke prefill 3903.05 and decode 318.12 tok/s, short prefill 616.23 and decode 219.71. PF06/PF07 remain unpromoted. See [current measured evidence](results/2026-12-14-ex05-baseline.md); the older experimental schedules and rejected results below are historical.

Baseline source c891178dc76957b31270edd61ff743a2cd0276f2, prior corrected DFlash2 e577e1b. This is an opt-in implementation round, not a production promotion. Mandatory correct 128K/256K DFlash2 and active KV streaming if needed remain open. No allocator redesign, new quantization or model downloads.

## Operator evidence: freeze wave2 / 128 / 64

Source: operator-provided logs 2026-12-14 02:02:16–02:02:32 and 02:05:40–02:05:53, matching the existing GSQ-RCO IQ3_XXS target with IQ4_NL PLE shard and DFlash2. Both 65536 capacity, requested16384, physical4096, checkpoint32768, reusable tails, guard512, parity1 block, width8/confidence0.35; RADV GFX1201 driver109060100 Vulkan1.4.354. Both planned resident15247.92 MiB (weights13373.37; target14378.99; workspace570.20; draft298.73; host selector242.50). This is not measured peak. No same-prompt hashes for these live Hermes requests.

| Configuration | Fresh/cached | Output | Prefill t/s | Decode t/s | Accepted/proposed | Wall phase ms |
|---|---:|---:|---:|---:|---:|---:|
| Historical pre-PF baseline | 20661 / not supplied | unknown | 3073.67 | unknown | unknown | unknown |
| Reported commented-default control | 20933 / unknown | 30 | 1279.47 | 173.29 | unknown | unknown |
| wave2/64/32 (unprofiled operator report) | 20976 / unknown | 41 | 3300.31 | 249.84 | unknown | unknown |
| wave2/64/32 (profiled) | 21030/0 | 42 | 3417.32 | 244.82 | 33/75 | 6153.931 |
| wave2/128/64 (profiled) | 21085/0 | 40 | 3633.99 | 234.69 | 32/65 | 5802.153 |
| wave2/128/64 follow-up | 361/21127 | 93 | 676.98 | 198.50 | 57/127 | 533.247 |

Both full-batch profiles cover 20480 tokens in 5 x 4096. Summed 33 categories from original logs: 5640.753 vs 5108.910 ms (-531.843 ms; -9.43%). Not a controlled identical workload. Current first request throughput +18.23% vs historical 3073.67, +6.34% vs previous 3417.32. The default 1279.47 result has unresolved cause; commented exports do not prove environment state. Historical profiles are ordinary mode; do not claim exact causal delta.

| GPU category | Previous wave2/64/32 ms | Current wave2/128/64 ms |
|---|---:|---:|
| Backbone | 1168.982 | 960.855 |
| Routed | 1206.823 | 931.858 |
| DeltaNet | 465.773 | 449.206 |
| Hyperconnection | 529.050 | 530.412 |
| Sparse attention | 405.954 | 395.606 |
| Combine norm | 303.193 | 303.739 |
| Total all 33 categories | 5640.753 | 5108.910 |

Prior historical ordinary DeltaNet 689.099 ms; new wave2 449.206 is promising (-34.81%), not a controlled numerical validation. Larger tiles win the latest paired profile; reject 64/K32 for this workload, keep optional variants for rollback/experiments. PF01/PF02 observed working: latest target5749.984 ms, draft17.534 (2048 rows/92 dispatches), checkpoint10.708 (1), GPU query17.548, head6.235, wall5802.153. Target dominates, not checkpoint/injection. Follow-up reuses 21127/21488 input tokens (~98.32%). Draft prefix and cache correctness still need strict tests; one working follow-up is not release validation.

Latest first request: 20480+512+64+28 prefill rows + 1 final head token. 28 scalar tail calls; follow-up has 8 scalar tail calls. Profiling captures only full-batch kernel times, so the 641.074 ms difference between target wall and summed GPU kernels also includes embedding gathering, transfers and runtime overhead, not exclusively scalar tails.

## Implemented candidates

- PF06: direct packed FP16 fragment loading in existing 128x128 backbone/Q8 and routed K64 kernels. Reuse the gfx1201 wave32 fragment contract already used by scores/sparse shaders. Each lane reads 4 packed words; no tile shrink, no quantization/scale/accumulation changes. For other fragment layouts the candidate uses original coopMatLoad. Driver contract is still RADV-specific; hardware parity mandatory. May be equal/slower if compiler already emits optimal LDS reads. No assertion of measured VGPR/occupancy improvements.
- PF07: stream IQ2_XXS/IQ2_XS/IQ2_S/IQ3_XXS/IQ3_S metadata and grid octets straight into the K64 staged tile, separating gate/up staging to reduce simultaneously live QuantBlock arrays. Shared compact metadata/sign and scale helper prevents duplicate format logic. Other routed formats use existing load_quant_block/weight_pair. K16 FMA order unchanged. Candidate direct/stream/combined compiled separately, including shared workspace artifacts. No changed quantized payload.
- PF08: reusable 16/8 token ordinary prefill modes 25/26, separate from speculative modes 0,2,3,4,16–19, state transfers22/23 and commit24. Native EXTRA_COMMANDS increases from23 to25; original modes and restore checks unchanged. Use existing prefill scheduling/transfer/feature tap path with saving_prefix false, never run a verify command as ordinary prefill. For 28 scalar rows: 16+8+4 scalar (6 calls instead of 28); for 8 scalar rows: one 8-row call. Leaves at most 7 scalar rows in reusable-tail configuration. Existing known-length CLI tail schedule remains unchanged. The extra schedules can add parameter/pipeline memory; actual performance and state/logit parity pending. No padding with fake tokens or changed draft window.
- Portable policy tests cover all 28672 possible remainders across 4096/8192/16384, mode collision, flag/geometry selection and mathematical FP16 lane addressing. Actual execution: 4 runs, 86041 assertions, zero failures/errors/skips (Ruby 3.3.8); exact tested policy/test blobs checked against commit. The new native diagnostic was Ruby syntax-checked only. No Vulkan compiler or GPU in cloud; no claimed shader compilation or inference tests.

## Reproducible controls

Baseline (preserve other previously working settings):

```sh
export CITRON_RDNA4_DELTA_PARITY=1 CITRON_DFLASH_VERIFY=block
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512
export CITRON_VRAM_RESERVE_MIB=512
export CITRON_PREFILL_MICROBATCH=4096 CITRON_PREFILL_CHECKPOINT_TOKENS=32768
export CITRON_PREFILL_REUSABLE_TAILS=1 CITRON_PROFILE_PREFILL_PHASES=1
export CITRON_RDNA4_PREFILL_DELTA=wave2 CITRON_RDNA4_PREFILL_BACKBONE=128 CITRON_RDNA4_PREFILL_ROUTED=64
export CITRON_RDNA4_PREFILL_OPERANDS=default CITRON_RDNA4_PREFILL_GRID=default CITRON_PREFILL_SHORT_TAILS=0
unset CITRON_PROFILE_PROMPT
```

Run same server startup with --context-size 65536 --prefill-batch 16384 (explicit 4096 physical). Bind to loopback; supply local model/draft paths and use --experimental. Candidate all enabled: OPERANDS=direct, GRID=stream, SHORT_TAILS=1. Test independently before combined. Never use direct with smaller tiles or stream with K32: rejects unsupported combinations. For separate GPU profiling enable CITRON_PROFILE_PROMPT=full; turn off before throughput comparisons.

## Local execution in one integrated round

1. Stop running model, preserve baseline. Pull branch, run rake policy_test, JOBS=8 rake compile test diagnostics. Run spirv-val --target-env vulkan1.3 on five new regular/workspace variants and changed dependencies. Inspect compilation warnings and fix integration issues. Run ruby diagnostics/check-rdna4-prefill --gpu "$GPU" "$MODEL" (enumerate the discrete device locally). This compares original/direct backbone with real compact tensors (Q8 and eligible Q4/Q5/Q6/IQ4), and baseline/direct/stream/both routed variants for all available eligible formats, 1/15/16/17/31/32/33/63/64 jobs, fused gate/up Q8 and down FP32. Require byte equality and untouched padded rows; microtest uses same tensor for gate/up, one segment/expert, no shared workspace. Extend to mixed gate/up formats, multiple segments/expert IDs and shared workspace in independent validation; do not treat microtest alone as full coverage.
2. Check strict verifier with CITRON_RDNA4_DELTA_PARITY=1, baseline short.prompt, physical batch4096 and long actual 22K fixture. Unset microbatch env when invoking diagnostic directly, because diagnostic takes physical batch. For PF08 use frozen HTTP requests ending in 7/8/9/15/16/17/23/24/28/31/32/127/128/129 rows and append/cancel/edit across checkpoint/draft wrap; compare all token IDs, state/candidate logits and accepted prefix against previous schedules and scalar reference. Do not relax checks. Test ordinary and DFlash2, cached followups, both greedy and sampled. Check phase histogram confirms 16/8 modes. Fail closed if state parity differs.
3. Same frozen prompt, context65536 physical4096, same sampling/seed/output budget, 1 warmup + >=3 repetitions each: baseline, direct only, stream only, short tails only, combined. Record actual phase breakdown, kernel times separate from unprofiled throughput, actual output counts/hashes, acceptance, peak board VRAM/GTT, driver and model hashes. Short-tail focus on 361-token append as well as 22K fresh. No more 64/K32 production presets. Keep candidate only if reproducible win with parity. Resolve unexplained default1279 measurement with warm/cold PLE, explicit env, fixed prompt, batch histogram and fresh/cached counts.
4. Update status/evidence and deployment only after local gates. Continue P0 correctness/capacity work, not silently postpone mandatory 128K/256K. No physical GPU or numerical-validation claim from cloud work.

Independent integration review caught the initial mode22/23 collision with Compute::SAVE_STATE/LOAD_STATE before local execution. The follow-up commit assigns 25/26 and expands the native command array; rebuild C as well as shaders. Policy test now explicitly excludes 22/23, verifies exact partition consumption and passed 86041 assertions. No hardware integration claim.

## Physical validation and regression recovery (2026-12-14)

User physical suite: 58 Ruby runs /87843 assertions and 27 native policy checks passed. Device check-rdna4-prefill 656/656 comparisons matched baseline byte-for-byte, including 8 backbone formats/dimensions and 648 partial/full routed comparisons. Does not establish shared workspace/end-to-end parity. Combined PF06–PF08 Hermes: 21138 fresh tokens, 3442.70 t/s prefill, 193.89 decode, 44 output, 32/89 acceptance; GPU backbone direct1113.595 ms, routed direct_stream1080.443, compared to old960.855/931.858. Profile covers 20480 full rows; tail histogram {1=>1,16=>1,128=>5,4096=>5}; planned resident15249.26 MiB. Baseline 3633.99 remains faster, different prompts; disable PF06 and combined, measure PF07 and PF08 separately; neither candidate promoted. Raw benchmark first baseline request returns HTTP500 without exception details. Source review cannot prove actual cause. Restored original non-stream compact grid body, guarded experimental metadata helper, preserved exact candidate body, added structured safe error ID/status and stage/dispatch logging. Actual server prefill uses tested scheduler; validates ordinary command modes, avoids unavailable full-batch mode for batch1. New tests cover raw greedy/fixed width and JSON/SSE errors; run full native suite locally. Portable tests 13 runs/87172 assertions passed. Recompile C/GLSL artifacts; preserve memory guards. Fixed benchmark script supplied separately uses fixed-width DFlash2 for comparison, clean test env, automatic last 100 server log lines on failure. Capture request ID, phase and exact error, do not assume the root cause or silently disable parity/speculation.

## PF08 superseding correction

Old PF08 controlled output hash failed, acceptance changed43.90%→64.45%; old 274.25/353.21 t/s not accepted as equivalent. Retire mode25; mode26 now all-accepted eight-row parity verifier+state commit, separate from ordinary prefill arithmetic. New design and physical gates in [PF08-CORRECTNESS.md](PF08-CORRECTNESS.md). PF07 matched text but -3.48% short/unknown-length prefill; long benchmark pending. No promotion.

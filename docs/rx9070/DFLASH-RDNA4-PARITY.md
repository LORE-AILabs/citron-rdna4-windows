# P0 DFlash2 RDNA4 verification remediation candidate

**Later candidate evidence:** the unchanged corrected block path passed exact emitted-ID comparisons across the tested ordinary/fixed/PF08 fixtures and 535.75 tok/s over 4096 synthetic tokens with PF08 (99.17% acceptance). [Current evidence](results/2026-12-14-dflash2-candidate.md). Historical findings below remain historical; independent CPU equivalence and full sampled parity are not established.

**EX05 freeze update (2026-12-14):** 29/29 strict accepted-prefix executions on the 41-token prompt at batch32/16K and 29/29 on the genuine 22,014-token prompt at batch4096/64K. All four end-to-end greedy configurations matched the ordinary rendered-output hashes for 512 emitted tokens. Fixed long decode 318.52 tok/s; adaptive 312.27 despite 67.12% versus 62.62% acceptance. Fixed is preferred for the [frozen experimental reference](results/2026-12-14-ex05-baseline.md). Direct sampled device-distribution equivalence, repeated speed measurements and first divergent historical operation remain open. Historical work below predates this update.

Starting revision 4789da8e1f2b219f02c57feec3db35239a52c6be. Prior failure: wrong block logits at width 2, keep 1, reproduced at 947a2c8. See LOCAL-EXECUTION-REVIEW.md. Upstream XTX reported parity; RDNA4-specific root cause is not proven. Do not claim this patch closes R01–R03 before hardware verification.

## Source findings and targeted changes

- Scalar DeltaNet uses 32-lane teams, four state columns per team, FP32 scalar inverse_norm (pair FMA), explicit log2/exp2 softplus and four-term contraction order. Existing verifier/commit uses a 64-lane two-column schedule, separately generated normalization/decay coefficients. Mathematically equivalent expressions can differ numerically. Prior local coefficient-only scratch variant did not change replay, so the patch changes the entire recurrence arithmetic and layout together. This is a testable candidate, not evidence that DeltaNet is first divergence.
- Opt-in CITRON_RDNA4_DELTA_PARITY=1 compiles the scalar shader source as block verification (no live state writes) and accepted-prefix commit (state writes, no output). Fused input retains convolution and history snapshots but stores raw alpha+bias, decay weight, beta in the same coefficient buffer. Both verification and commit recompute scalar Q/K normalization and decay and use identical 32-lane recurrence expressions. Grid is 16 value channels per workgroup; local size 128, same as scalar. New shaders have regular and shared-workspace variants; verify/commit request wave32 where supported. Default upstream schedule and scalar math retained. No new quantization or shader algorithm rewrite.
- Independent opt-in CITRON_DFLASH_VERIFY=scalar walks anchor plus only accepted proposals through the existing single-token target step, injecting each feature tap before overwrite. Uses exactly the same rejection sampler and target distributions. It bypasses multi-row verification/rollback and will generally lose speculative speedup; it is a diagnostic reference, not a production performance solution. Its prefill still uses existing target graph and may differ from ordinary prefill. Default block mode unchanged.
- Diagnostic --gpu and --audit-all keep existing strict checks, report candidate top IDs and full next-token error magnitudes on failure, return nonzero if any failed. No tolerance relaxation.

## Portable tests

Tested DFlashVerification with exact pinned upstream Sampling source (blob 6f6dbee8c0efad22c468ca9c44bea6b1ce9fa3d3), fake target/draft position and tap checks: 3 runs, 383 assertions, 0 failures/errors/skips. Enumerates every accepted-prefix count for proposal lengths 0–7; 100 sampled seeds share same rejection sampler. These are algorithm/control-flow tests, not Vulkan or inference parity. Full GPU shader compilation and integration tests unavailable in cloud container.

## Local execution (highest priority)

Preserve old working references and model files. Stop other GPU engines, use existing model/DRAFT and actual GPU index. Use a fixed short preformatted prompt file and explicit batch 32 or 512. Run:

```sh
git pull --ff-only origin main
rake policy_test
JOBS=8 rake compile test diagnostics
# validate all six new binaries, plus rebuilt scalar/input variants
for f in build/qwen4_delta_parity_*.spv build/workspace/qwen4_delta_parity_*.spv; do
  spirv-val --target-env vulkan1.3 "$f" || exit 1
done
# known failure control; preserve output and exit status
CITRON_RDNA4_DELTA_PARITY=0 diagnostics/bench-qwen4-verifier --gpu "$GPU" --context-size 16384 --prefill-batch 32 --audit-all "$MODEL" "$PROMPT"
# candidate
CITRON_RDNA4_DELTA_PARITY=1 diagnostics/bench-qwen4-verifier --gpu "$GPU" --context-size 16384 --prefill-batch 32 --audit-all "$MODEL" "$PROMPT"
```

Repeat with batch 512, short/tail and long-prompt fixtures, and both workspace/no-workspace paths (1024/4096 when fit). Compare exact source/driver/weights and token histories. Keep strict verifier test with no --audit-all as acceptance. If candidate fails, locate first divergent intermediate (convolution, coefficients, recurrent result/state, then projections, FFN, attention and selection); do not weaken thresholds or claim fixed. Use CITRON_JOIN_ALL=1 as isolated diagnostic control. For end-to-end test, use identical preformatted prompt, seed, greedy settings, batch, context, and ordinary/DFlash2 modes. Run three draft controls: default block, parity block, scalar via CITRON_DFLASH_VERIFY=scalar (with parity flag unset). Verify features and cache/session correctness, accepted-prefix and phase/penalty state, and greedy stable fixture equality; sampled tests compare distributions, not same-seed text. If scalar matches ordinary but block doesn't, block verifier remains suspect; if scalar differs, first align prefill and target graph paths. Only promote validated fast variant. Do not enable scalar by default or call it a speculative performance recovery.

Record first divergent op, numerical evidence, test status and actual throughput in STATUS and results; commit targeted fixes. Then resume mandatory 128K/256K DFlash2 and KV streaming from consolidated handover. No speculative deployment prior to strict correctness and long-context gates. Physical XTX regression remains unavailable.

## Physical RX 9070 validation supplied by operator on 2026-12-14

At e577e1b the unchanged 23-token short.prompt passed all 29 strict candidate-row and full next-token logit parity cases with CITRON_RDNA4_DELTA_PARITY=1, whereas flag=0 failed 46 checks across those 29 cases. Context 16384/batch32 and context32768/batch4096 both passed with the fix; 4096 graph exercises shared workspace but prompt was only 23 tokens. A 326-token request at 32768 context with DFlash2 width8/confidence0.35 emitted 579 tokens in both runs, with 117 rounds/719 proposed/464 accepted; batch512 gave 306.60 prefill and 214.13 decode t/s; batch4096 gave 1038.55 and 328.71 t/s. No output hashes provided, so identical generation is not claimed. Planned resident 14887.86 MiB at batch4096, not peak. Long Hermes run at 65536 capacity/batch4096: 20661 prefill tokens at 3073.67 t/s (operator report). Preserve this successful opt-in baseline. Extended fixtures, full prefill numerical parity, CPU comparison and mandatory 128K/256K remain open.

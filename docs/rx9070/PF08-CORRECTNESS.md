# PF08 correctness remediation — 2026-12-14

**Later candidate evidence:** 103 strict cases passed in EX05; candidate smoke and sustained exact IDs passed, including 535.75 tok/s over 4096 synthetic tokens. PF08 remains explicit opt-in; full near-capacity/sampled/lifecycle gates deferred. [Current evidence](results/2026-12-14-dflash2-candidate.md).

**EX05 freeze update:** 27/27 strict short/ring-boundary executions (41-token cyclic fixture) and 18/18 genuine long-prefix executions (8190, 21000; original 22,014-token sequence), comparing state/KV, all five taps, draft ring/forecast, candidates and full logits. Same-output matched single trial: short prefill 337.69 to 616.23 tok/s (+82.48%); long prefill 3840.94 to 3903.05 (+1.62%); long decode 318.52 to 318.12. Cache/edit/rewind, streaming, cancellation and recovery passed the smoke fixtures; 20/20 PF08 sampled requests valid, distribution equivalence inconclusive. Keep the corrected mode26 opt-in for the [frozen EX05 reference](results/2026-12-14-ex05-baseline.md); no default change or wider-context promotion. Historical evidence follows.

Source baseline 5d5dea7d09063aef60b232d4831fb803d9ac7256. P0: do not promote PF08 until same-checkpoint target and DFlash2 state, full logits, and fixed-prompt greedy output parity pass. No new shaders, precision changes, hidden context changes or allocator/guard changes.

## Operator evidence

The previous HTTP500 was VRAM contention; after stopping the other resident server, all tested HTTP cases completed. The local recovery suite passed 64 Ruby runs/87913 assertions, native GPU policy27, native/GLSL compilation and 656 physical kernel comparisons. Operator-run directory 20261214-031650-903990, fixed width8, temperature0, 256 generated tokens per measured request:

| Case | Median prefill t/s | Median decode t/s | Acceptance | Text hash vs baseline |
|---|---:|---:|---:|---|
| baseline | 173.86 | 283.21 | 43.90% | match |
| PF07 | 167.81 | 283.16 | 43.90% | match |
| old PF08 | 274.25 | 353.21 | 64.45% | DIFFER |

PF08 apparent gains (+57.74% prefill, +24.72% decode) cannot establish equivalent-workload speed: output changed. Prompt token count absent, likely short fixture but not proven. PF07 long-prompt performance unresolved. Previous 21K Hermes performance baseline 3633.99 t/s remains separate. No claim that the new implementation has been physically measured.

## Source findings

- Old ordinary 8-row schedule follows Qwen4.short_operations with tails:true, selecting only the tail-enabled row units. It does not run the parity-corrected verification recurrent, pooled-key and normalization row units. schedule_delta uses ordinary coefficients/op34 instead of the scalar-arithmetic verification/commit variant. These are actual different arithmetic/state paths, not proof which operation first diverged.
- Old ordinary 16-row schedule bypasses short_operations entirely; it is outside SELECT_ROWS=8 and the previously validated verifier widths. No proof of an out-of-bounds access; retire the schedule rather than widening all fixed scratch arrays without validation.
- The prior 29-case accepted-prefix parity audit was verification, not ordinary prefill. Reuse that path; do not claim its earlier result establishes PF08.
- Stale pending feature readback flag is cleared on checkpoint rewind.

## Replacement implementation

Mode25 retired (native slot reserved but never recorded/dispatched by PF08). Mode26 executes exactly the existing relocated eight-row verifier dispatches, then all-accepted state commit in the same command buffer for each trunk group. The output head is excluded by normal prefill forwarding. No SAVE of an unneeded rejected suffix. Capture/copy features before commit; copy convolution/PLE/pool states from row7 (eighth row), apply all eight scalar-arithmetic DeltaNet recurrences using existing private coefficient/input ranges. Both speculative commit and PF08 use the same CommittedPrefill.record_state_mode implementation. No replay of two sets of parameters; no speculative RNG, rejection sampling, or proposal generation for these eight real prompt tokens. All groups record mode26, head does not. Existing workspace pipeline layout/relocation remains the same. Incompatible ordinary/split FFN/loop adapter/replay graphs or disabled parity flag fail closed for reusable large-batch PF08. Existing known-length CLI schedules are unchanged.

| Remainder | Old scalar calls | New committed schedule |
|---:|---:|---|
| 8 | 8 | 8 |
| 16 | 16 | 8+8 |
| 28 | 28 | 8+8+8+1+1+1+1 |
| 31 | 31 | 8+8+8+7 scalar |

No padding. At most seven scalar tail rows. This is a deliberate correctness-over-maximum-width choice. New all-accepted command may have different runtime costs from the unsafe 16-row experiment and is not guaranteed to improve throughput.

## Tests executed

Portable exact blobs verified in commit tree: prefill policy 5 runs/1099 assertions, next prefill tests 6/86065, diagnostics 3/21, committed prefill command recording 3/28. Total 17 runs/87213 assertions pass. Mocked backend verifies real recording helper's command order, reuse of same verifier dispatch array, row7 copy byte addresses, exact parity commit parameters, barrier flags, no head output, unsupported mode rejection, old save/restore/audit. Diagnostic Ruby syntax checked. Native/GPU execution of corrected command pending. No independent expert-ID trace yet; compare all states, taps and logits and localize first differing layer/tap before adding probes.

## Local physical acceptance

Stop other GPU servers. Use existing build with native slots25/26 and parity shaders from e43eb46/5d5dea7. Ruby-only changes do not require shader/native rebuild if the previous build is complete; rake policy_test and rake test, rebuild if binaries stale. Keep 512 MiB reserve and host staging. Use actual model/draft and frozen token fixture:

```sh
cd "$(git rev-parse --show-toplevel)"
git pull --ff-only origin main
rake policy_test
rake test
export CITRON_RDNA4_PREFILL_DELTA=wave2
export CITRON_RDNA4_PREFILL_BACKBONE=128 CITRON_RDNA4_PREFILL_ROUTED=64
export CITRON_RDNA4_PREFILL_OPERANDS=default CITRON_RDNA4_PREFILL_GRID=default
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512
export CITRON_VRAM_RESERVE_MIB=512
ruby diagnostics/check-pf08-parity --gpu "$GPU" --context-size 32768 --prefill-batch 4096 "$MODEL" "$DRAFT" "$PROMPT"
```

Diagnostic sets parity/reusable/short flags explicitly. 27 cases (prefixes 0,3,2045; lengths8,9,15,16,17,23,24,28,31), cyclic extension clearly labeled if short fixture. Uses actual shared workspace/device taps with diagnostic-only 8-row readback, one resident graph and draft, same target/draft checkpoint per scalar/candidate branch. Compare hashes of each token's five feature taps, target recurrent state buffers, PLE history, committed KV prefixes, confirmed draft ring, raw draft forecast, candidate bytes and all vocabulary logits after common probe; output all differences and fail if any. Prefix2045 crosses 2048 draft ring boundary. Prefix itself is common, not independently proven scalar equivalent. Extend with `--prefix 8190,21000 --context-size 65536` using real long prompt. Timing includes auditing overhead and is not throughput benchmark. If mismatch, disable PF08, use categories to localize and correct actual math; no relaxed tolerance or promotion. Then rerun accepted-prefix verifier with SHORT_TAILS=0 (split reference graph incompatible), frozen HTTP baseline/PF08 fixed greedy width8, verify text hashes, actual fresh counts, stable acceptance and cache rewind/edit/cancel. Also verify sampled and ordinary baseline regressions. Preserve default SHORT_TAILS=0 until all gates. Mandatory 128K/256K DFlash2 remains open.

## Physical acceptance evidence (2026-12-14)

Operator on RX9070: 78/78 total strict executions (45 unique), 32K and64K contexts, prefixes0,3,2045,8190,21000, cyclic 23-token fixture. Greedy HTTP baseline/PF08 median173.06/335.73 prefill (+93.99%),282.71/281.22 decode,43.90% acceptance both, matching text hash and output count256 in all three runs. Hermes live21195 fresh at3680.19 prefill, committed width8 observed. Core short-tail gates pass; enable explicitly in the RX9070 test launcher, not engine-wide default. Diverse long prompts/sampled generation and cache/cancel stress still pending. Mandatory128K/256K not closed.

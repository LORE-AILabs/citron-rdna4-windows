# Citron-RDNA4 0.1.0-beta.1 — final acceptance review

Date: 2026-12-14. Reviewed candidate: `d5dce2a60b462f96d01301e079ffb69eb75a910b`.

**Recommendation: freeze ordinary inference; accept R2 only with an explicit maintainer disposition of the remaining cross-reference differences. Publication is not yet authorized by this report.**

## Supported scope

Single RX 9070 (gfx1201), Linux RADV, verified Qwen4-35B-A3B GSQ-RCO IQ3_XXS and IQ4_NL PLE pair, ordinary text inference, one active request. 16K/32K/64K context with physical batch 32/4096/4096. Source-only prerelease. DFlash2, PF08, 128K/256K, active KV streaming, other GPUs and additional models are outside beta support.

## Evidence and gate disposition

| Gate | Evidence | Disposition |
|---|---|---|
| R0 | Sanitized reachable history, local public-tree/history and pre-push guards passed. Historical unreachable objects and old workflow metadata may persist. | Hosting privacy review/maintainer sign-off outstanding. |
| R1 | Portable and native CI [49302421512](https://github.com/tmasabari/citron-rdna4/actions/runs/49302421512) passed at reviewed SHA. Fresh recursive checkout and pinned submodules obtained; clean-environment retry reported complete by maintainer. | Pass based on operator report; retain clean-build transcript and exact SHA locally. No separate target machine claimed. |
| R2 | Both model hashes and regenerated fixture verified, production greedy/audit head agreement 23/23, selected scalar/batch checks 10/10 across two rounds, six functional API fixtures passed. CPU/GPU 20/23 on latest fixture. | Focused tests complete; accept residual numerical risk explicitly before closure. |
| R3 | Near-capacity 16K/32K/64K, 4096-output run, measured board headroom, two artificial planner-budget rejection/fresh-process recovery tests with exact deterministic text parity. | Pass within tested scope; live allocation failure in an existing process not certified. |
| R4 | All three API profiles, edit/rewind, session isolation and SSE passed. 16K→32K→64K→16K exclusive switching: 4 activations, 3 switches, original message reproduced. 64K soak: 843 completed, 844 started, 1 intentional cancellation, 0 failed, 281 samples, 1805.81 s; constant sampled VRAM/GTT. | Pass within tested scope. |
| R5 | Reviewed candidate CI and source archive, COMMIT, SUBMODULES and SHA256SUMS verified by maintainer. Source-only distribution with pinned dependency notices. | Pass for reviewed SHA subject to final privacy review; regenerate package and check CI if final SHA changes. |
| R6 | No publication claimed. | Await R0/R2 disposition, evidence linkage, final source candidate confirmation and explicit maintainer approval. |

## R2 numerical findings

Both model shard hashes passed. Fixture SHA256 `328338bc8cdcf1289572c30eb3f432b02e05f3c2ff104d2a511b62ee7ccf3c40`. Production ordinary graph and the CPU Q8_0 reference compared on identical 23-token inputs. Production one-candidate head matched GPU audit head on all 23 positions. CPU/GPU top-1 agreement 20/23 (86.96%); minimum top-20 overlap 16, mean 18.26. This is not overall model accuracy. Older grouped diagnostic reported 21/23 on the same regenerated fixture; the production result reveals one additional mismatch and is not evidence of a regression in unchanged engine source.

| Position (zero-based) | CPU/GPU token IDs | CPU/GPU top-1 margin | CPU winner rank on GPU | GPU winner rank on CPU |
|---|---|---|---:|---:|
| 2 | 1830 / 13 | 0.331847 / 0.062035 | 3 | 4 |
| 14 | 30592 / 9662 | 0.029844 / 0.006635 | 4 | 3 |
| 19 | 836 / 279 | 0.327223 / 0.116652 | 2 | 2 |

The cross-reference differences remain unresolved at arithmetic root-cause level. Position 14 is consistent with near-tie sensitivity; positions 2 and 19 warrant deferred investigation, not a blanket precision waiver. All mismatched winners remain top-four on the other implementation; no observed high-confidence mismatch or functional failure in the supplied limited fixture set. This supports a scoped beta risk acceptance, not a proof that all discrepancies are benign. Cross-implementation quantization/operation-order differences are plausible, not established causes. Do not claim bitwise parity, full numerical equivalence, or universal output quality.

New non-cyclic 4097-token fixture SHA256 `f7004695b1943ff1513c5c18316949fa655a8f1b117ee558339bada9f3cb9391`. Length 33: scalar vs configured 32 and 4096 agree on token 2129, overlap 20/20; actual dispatch width 32 in both batch paths. Length 4097: scalar vs 32 and 4096 agree on token 1698, overlap 17/20, actual width 4096 dispatched. Maximum new common-candidate logit difference 1.569746; not byte-identical. Together with six earlier comparisons, 10/10 selected final-position comparisons pass, not all positions or all possible prompts.

All six final HTTP functional fixtures passed: greedy expected text, JSON expected value, UTF-8 expected text, stop sequence, sampled valid text, and tool call. No review items in the functional test output. Prior cache/session/stream parity and deterministic recovery are retained as evidence.

## Post-beta exploration

- Investigate exact arithmetic sources of cross-reference discrepancies (especially positions 2 and 19), matched precision, expert routing and layer traces as needed. Recover old fixture artifacts if available. Broader numerical/quality suites and long-context position coverage.
- DFlash2/PF08, speculative decoding, 128K/256K, KV streaming, 16K prefill acceleration, cross-engine and cross-GPU comparison.
- Extended soak and actual transient allocation recovery; test environment isolation improvements.

No repeat of completed physical tests merely for documentation changes. Verify the engine source diff is empty against the tested implementation; repeat relevant gates if production arithmetic or memory behavior changes. A confirmed critical defect blocks publication regardless of this backlog.

## Final acceptance

Maintainer must explicitly record whether R2 residual differences are accepted for the narrow beta, and disposition of historical hosting privacy exposure. Existing public history guards do not remove unreachable objects. Keep raw logs local; publish only redacted aggregate results. The clean-install completion is operator-reported, not independently inspected here. Associate local evidence with the exact source, dependencies and model hashes. Any documentation-only commit changes candidate identity; regenerate source checksums and verify CI at that SHA before tagging. No production code changes proposed.

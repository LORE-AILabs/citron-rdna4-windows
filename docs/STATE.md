# Current state — 2026-12-18

**BLOCKED — ordinary beta 0.1.0-beta.1 remains unpublished.** This is the single current release-status summary, not a task backlog. Requirements are in [VALIDATION.md](VALIDATION.md); engineering work and progress belong in [GitHub Issues](https://github.com/tmasabari/citron-rdna4/issues) and PRs. Historical claims below retain their original scope; this documentation change executes no hardware tests.

## Release gates

| Gate | State and outstanding evidence |
|---|---|
| R0 identity | Partial: verify guard-clean final history and approved noreply identity, including the PR #13 identity-only repair. Prior unreachable objects/hosting metadata review remains open. |
| R1 build | Reviewed-SHA portable/native CI passed historically; fresh candidate CI and clean-device install still required; native CI now provisions only the pinned LangFix v4 build checkpoint and verifies its hash; [#9](https://github.com/tmasabari/citron-rdna4/issues/9) is closed; final candidate CI remains required. |
| R2 correctness | Focused tests passed: CPU-only isolation verified on 439a8a4; ordinary API functional smoke reported 22/22 requests passed. Pending final-candidate evidence/provenance linkage and explicit maintainer risk acceptance for [#6](https://github.com/tmasabari/citron-rdna4/issues/6) and [#8](https://github.com/tmasabari/citron-rdna4/issues/8) (provisional P2). Reuse applicable R3 dispatch evidence; no full numerical rerun without new material evidence. See [R2 evidence below](#r2-focused-functional-validation--2026-12-18). |
| R3 physical fit | PASS (maintainer-confirmed): immutable-candidate matrix, attribution, sustained 4096-token and API-smoke evidence on 8d9471b (2026-12-18); min active headroom 1.47–1.82 GiB, zero decode shift hints; [#19 closed](https://github.com/tmasabari/citron-rdna4/issues/19). Controlled same-process GPU failure/recovery validated at 404ac28 (PR #18, 35/35 cycles, guard intact). Evidence reusable on 93ad981 under unchanged relevant source/configuration. Final R4 lifecycle/soak remains mandatory. |
| R4 server | Partial: API smoke passed all three ordinary profiles on 8d9471b (see R3 evidence below) and previously on dbc4978; historical 64K short-prompt soaks and dedicated llama-swap switch passed. Final exclusive 30-min/50-request soak and standalone shutdown/restart/resource-release evidence remain required. Reuse applicable R3 matrix evidence; llama-swap compatibility is optional; PR #11 residual hardening is conditionally deferred under the trusted-local contract. Cache issues [#5](https://github.com/tmasabari/citron-rdna4/issues/5) and [#7](https://github.com/tmasabari/citron-rdna4/issues/7) are closed; reuse valid historical evidence only with unchanged relevant source/configuration. |
| R5 supply chain | Partial: source-only package tooling and root notices, prior CI; exact candidate CI/checksum, security (including PR #11 residual-risk acceptance), hosting-side privacy and licensing review remain. |
| R6 publication | BLOCKED until all gates close on the same candidate and maintainer explicitly approves. |

## Correctness prioritization

- **#6 (medium/P2):** scalar/batch greedy differences on UTF-8 and JSON fixtures; layer-0 DeltaNet state divergence is consistent with rounding amplification. Longer production schedules also showed drift (PR #15). No material functional defect established.
- **#8 (low-to-medium/P2):** CPU isolation fix merged in PR #12; local structured scheduler audit and ordinary verifier report reproduced positions 2, 14, 19 (20/23 historical top-1 matches). Sampled Q4_K arithmetic is explained; full numerical cause is not. The historical comparison is not numerical parity certification; the new focused CPU isolation evidence is recorded below.
- **PR #11 residual hardening (provisional P2 within trusted-local scope):** aggregate request-body budgeting and slow/long-client slot fairness selected for conditional post-beta deferral. Existing HTTP limits, error handling and mandatory R4/R5 review remain; no public or multi-tenant service support.
- **Disposition:** #6/#8 deeper numerical work and PR #11 residual hardening are selected for conditional post-beta deferral under [VALIDATION.md](VALIDATION.md#conditional-post-beta-deferrals). Focused isolation and API functional checks passed (see evidence below); reconcile final-candidate provenance and reuse applicable actual-dispatch evidence. Explicit #6/#8 risk acceptance remains pending; PR #11 retains its separate R4/R5 disposition. Full #6/#8 numerical reruns are optional unless required for a material defect or invalidated risk evidence. Keep #6/#8 open and PR #11 merged. No numerical, security or memory-guard waiver. #19 is closed after maintainer acceptance of the retained R3 evidence.

## R2 focused functional validation — 2026-12-18

- **CPU isolation PASS**, clean local source `439a8a494ba6b5eff19f4dcfcaaf9c3ad9d537a0`, pinned llama.cpp `7258196bf3df9cd7d78e8a00111f5412cf8c55da` and validated model/PLE hashes. Independently replayed audit checks against the supplied evidence. The 32K/Q8_0 reference used CPU-only scheduling for all 23 logit and 38 greedy audited scheduler calls. Audited and unaudited logits were byte-identical (23 × 248320 finite FP32 values; SHA256 `60f7d172b71ee2d78b30bf72fee10485ce1cd08a2ff7f355e5e14e333438d395`); the strict greedy reference emitted 16/16 valid token IDs. The fixed 23-token fixture matched its pinned SHA256. This establishes CPU isolation/noninterference, not CPU/GPU numerical equivalence.
- **Ordinary functional smoke PASS (maintainer-reported)**: `diagnostics/issue8/api-check.py` passed greedy, UTF-8, JSON, stop and tool-call cases (3/3 repetitions each); same-seed sampling matched 3/3, with five unique outputs across five seeds. All 22 requests passed; no functional failure reported. The script requires idle, draft-disabled server status. The condensed output does not contain the running server SHA/profile/model/driver; record those from the local run before final gate disposition. Do not repeat the smoke solely for documentation changes.
- Reuse the R3 near-capacity ordinary matrix (16K/32, 32K/4096, 64K/4096) for actual-width coverage under the existing evidence policy. Confirm source/configuration/fixture linkage on the final candidate. The short API smoke alone is not proof of wide-batch equivalence.
- **Disposition pending:** no material functional failure was observed in the focused checks. The historical #6 scalar/batch and #8 CPU/GPU discrepancies remain recorded, including #8 positions 2, 14 and 19 (20/23 top-1 matches). After reconciling the evidence and recording explicit maintainer acceptance, mark R2 PASS with these residual numerical risks conditionally deferred; keep both issues open as provisional P2 research. No universal numerical parity claim. Preserve private traces and raw outputs locally; do not commit them.

## Recent validated results and limits

- PR #13: on 14e5761, exclusive RX 9070 issue #5 diagnostic passed 24/24 HTTP-text parity comparisons across the two valid 32K/4096 and 16K/32 profiles, three repeats, cold/primed/warm; exactly one output token, 23 cached tokens in warm cases, 12 clean server lifecycles. Matched verified model hashes, 512 MiB guard, Mesa 26.2.4. Short 24-token fixture uses scalar tails in both profiles; it does not establish exact token-ID/logit or wide-batch parity or R2 closure. Issue #5 is closed.
- PR #12: portable diagnostics for cache reuse, strict/natural continuation with emitted counts/EOG and CPU reference isolation; native-backed cache suite still needs authoritative CI. QKV sampled oracle reconstructed CPU/GPU arithmetic (relative L2 1.01e-7 / 5.18e-8); this explains sampled projection difference only. Disabling sparse split reproduced dense logits, small synthetic kernel probes passed, downstream amplification remains unresolved. F02/F05 deferred; no R2 waiver.
- PR #11: 128 MiB completion-body limit, eight clients, malformed/slow uploads handled as client errors, pinned LangFix checksum. All ordinary profiles passed historical API smoke. Aggregate client memory and slow-client slot starvation remain limitations; trusted loopback only. Full final soak stopped before completion, not counted.
- Ordinary physical evidence: historical near-limit 16/32/64K medians 920/167.322, 3776.2/165.606, 3779.0/164.348 prefill/decode tok/s. 21,808 input/4096 output 3761.1/167.154. Enhanced 64K short-prompt soak 843 completed, 0 failed, 1 intentional cancellation, 1805.81 s; no sampled VRAM/GTT growth. These are historical and not immutable-final-candidate evidence.
- Issue #10 code-recovery hardening (PR #17, merged): exception-safe `Compute::Lifetime#close` (every cleanup callback runs, first error re-raised), guaranteed `PromptCache` state reset via `ensure`, and exception-safe `Server#close` (vocab always released even when cache cleanup fails). Guard rejection is classified separately from driver OOM end-to-end: native creation routes nonzero status through `Compute.check`, so `CITRON_GUARD_REJECTED` surfaces as `InferenceDiagnostics::MemoryGuardError` (`details` code `memory_guard_error`; the sentinel is reported as `internal_status`, never as a Vulkan result); guard thresholds and semantics unchanged. `CITRON_MEMORY_TRACE` reports per-allocation outcomes with the driver status, and freed sizes under the allocation category, logged after the actual `vkFreeMemory` (static consistency tests guard alloc/free category parity). Static analysis: strict `gcc -Werror` syntax check on `src/compute.c`, full native build, both C tests under `-Werror`, 36/36 Ruby test files. At that stage, physical GTT attribution, controlled real-hardware recovery and immutable-candidate reruns remained open; see PR #18 and the subsequent R3 evidence below.
- PR #18 (issue #10 recovery harness): controlled native fault injection on the physical RX 9070 validated same-process Vulkan allocation failure and recovery - 35/35 cycles across all five fault stages (10 guard rejections, 10 device-allocation failures, 5 host-allocation failures, 5 resident-buffer bind failures, 5 mapped-buffer mapping failures), each recovering in the same PID with identical greedy output, a balanced allocation/free trace, and the 512 MiB guard intact (sampled headroom >= 1.82 GiB). Validated at commit 404ac28 with pinned model hashes and driver. This is controlled injection, not physical driver OOM or device loss; issue #10 is closed as narrowed and GTT attribution plus the immutable-candidate rerun are tracked in [#19](https://github.com/tmasabari/citron-rdna4/issues/19).
- Experimental disposition is in [EXPERIMENTS.md](EXPERIMENTS.md); no experimental gate substitutes for ordinary acceptance.

- Issue #7: the portable dispatch-history counterexample is confirmed on ordinary schedules. Ordered lineage and cache-lifecycle regression tests (cold/live/parked reuse, edits, checkpoint lineage around 31/32/33 and 4095/4096/4097/8191/8192/8193, zero host budget, abandoned checkpoints) and an exact-token physical diagnostic are added; no production replay policy or kernel change. Portable validation re-run on 2026-12-18: 25 Ruby suites, 129 runs, 102122 assertions, exit 0, no failures/errors/skips; both GPU-policy C tests pass. Physical validation recorded on the RX 9070 at source fe7167a (clean committed tree, pinned submodules, pinned model hashes, Mesa 26.2.4 RADV GFX1201, 512 MiB guard, 4096 MiB host budget): smoke 11/11 comparisons, 0 mismatches (evidence build/issue7/20261217T201123-876937); full matrix 198/198 comparisons across the three supported profiles (16K/32, 32K/4096, 64K/4096; prose + structured fixtures; 23→64 extensions, edits around checkpoint 8192, live/parked restores, session-switch cases), 0 output mismatches, all three profiles closed (evidence build/issue7/20261217T201454-877431). An intermediate partial run (20261217T200138-874990: 61 comparisons, 0 mismatches, incomplete) and an empty aborted run (20261217T195607-874265) are retained for provenance but are not the final matrix. The only commits after fe7167a are documentation-only, so the verified code SHA remains fe7167a and production inference code, performance, and memory guards are unchanged. No output divergence was observed, so no code fix or performance trade-off was introduced. Scope: the diagnostic exercises the server's actual PromptCache engine with exact synthetic token IDs — not HTTP/SSE serialization, sustained generation, independent reference logits, or R2/R4 closure (#5 and #7 are closed; #6 and #8 remain open). EXP01–EXP07 are deferred in EXPERIMENTS.md; no experimental gate substitutes for ordinary acceptance.

## R3 attribution validation — evidence collected 2026-12-18

Issue #19 on commit `8d9471be63f8ba61f39d7cf7e5fac9ca2d93862c` (clean tree,
pinned model hashes, RX 9070 / card1, Mesa RADV GFX1201, 512 MiB guard): the
opt-in collector ran for every matrix trial. All four profiles passed the
mandatory counts/reserve/R3 checks; every run recorded `REVIEW_REQUIRED`
(collection passed, not residency certification), zero same-allocation decode
shifts, and minimum active-phase headroom of 1.47–1.82 GiB (limit 512 MiB).

| Profile | Input | Output | Measured | Prefill tok/s | Decode tok/s | Peak VRAM | Min headroom |
|---|---|---|---|---|---|---|---|
| 16K/32 | 15,982 | 256 | 3/3 | 922.0 | 167.198 | 14.13 GiB | 1.79 GiB |
| 32K/4096 | 32,472 | 256 | 3/3 | 3782.0 | 165.635 | 14.10 GiB | 1.82 GiB |
| 64K/4096 | 65,197 | 256 | 3/3 | 3791.8 | 164.571 | 14.45 GiB | 1.47 GiB |
| 32K/4096 sustained | 21,782 | 4096 | 3/3 | 3767.1 | 167.313 | 14.10 GiB | 1.82 GiB |

Historical comparators (not current-candidate): 920/167.322, 3776.2/165.606,
3779.0/164.348, and 3761.1/167.154. All deltas are within ~0.5%.

The 22K gate: the checked-in `p22k.txt` (21,762 tokens) ends with a complete
passage and the model emits EOS at 196 tokens, so it cannot satisfy the
4096-output criterion. Used `p22k-long.txt` (21,782 tokens, sha256
`2ccb39a3bc04e363863925d4ad6b821de5bcf6653464339a501993168b389feb`): the same
passage plus a continuation instruction. 3/3 runs emitted 4096 tokens.

API smoke: 3/3 contexts (16K/32, 32K/4096, 64K/4096) passed for both
`rx9070-api-smoke.rb` and `beta-api-smoke.rb`, including monitoring.

Evidence: `build/beta-r3/20261218T145247Z-186094/` (preserved; raw traces stay
local and out of git). Partial/superseded runs retained for provenance:
`build/beta-evidence/20261218T143926Z-172895` (aborted at long: `p22k.txt`
196-token EOS) and `build/beta-evidence/20261218T144748Z-180708` (SIGTERM
during near64); neither is final evidence.

**Closure disposition (2026-12-18):** the maintainer confirmed review of the
retained local attribution traces: observed GTT usage was attributable to
expected host staging, with no unexplained migration, unbalanced allocations
or persistent memory retention at the reviewed boundaries. This is maintainer
attestation, not an independent remote trace inspection or a new GPU run.
[Issue #19 closure record](https://github.com/tmasabari/citron-rdna4/issues/19#issuecomment-7845339269).
R3 passes for the supported ordinary scope; the successful collection status
`REVIEW_REQUIRED` remains unchanged and is not an automatic residency verdict.
The evidence on 8d9471b carries forward to 93ad981 because intervening changes
do not alter inference kernels, allocator or guard behavior. Revalidate
affected evidence if relevant source, dependencies, configuration, model,
fixtures, hardware or driver change.

R4 30-minute/50-request soak: still required on the final candidate, together
with standalone lifecycle/resource-release evidence. A later contradictory
memory finding blocks release. No guard or production allocator change.

## Evidence and work tracking

- [Full release ledger at the final PR #13 source tree](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/release/STATUS.md): exact fixtures, hashes, timings, source distinctions, unsuccessful runs, and limitations. Preserve the record; do not copy its chronological narrative into this file.
- [Historical evidence index](evidence/README.md) and [benchmark comparison](../benchmark.md).
- Open release-related issues: #6 and #8 (conditional post-beta numerical research); merged PR #11 residual hardening is also conditional post-beta work. #19 is closed as completed; see the R3 evidence above. Remaining release gates require final disposition. Do not close a gate solely through a documentation change.

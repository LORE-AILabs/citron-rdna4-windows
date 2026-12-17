# Current state — 2026-12-17

**BLOCKED — ordinary beta 0.1.0-beta.1 remains unpublished.** This is the single current release-status summary, not a task backlog. Requirements are in [VALIDATION.md](VALIDATION.md); engineering work and progress belong in [GitHub Issues](https://github.com/tmasabari/citron-rdna4/issues) and PRs. Historical claims below retain their original scope; this documentation change executes no hardware tests.

## Release gates

| Gate | State and outstanding evidence |
|---|---|
| R0 identity | Partial: the PR #13 web merge had non-noreply metadata; only its identity may be repaired, retaining source tree, parents and message. Require a guard-clean base and final candidate. Prior unreachable objects/hosting metadata review remains open. |
| R1 build | Reviewed-SHA portable/native CI passed historically; fresh candidate CI and clean-device install still required; native CI now provisions only the pinned LangFix v4 build checkpoint and verifies its hash; clean candidate CI evidence for [#9](https://github.com/tmasabari/citron-rdna4/issues/9) remains required. |
| R2 correctness | BLOCKED: isolated CPU/GPU logits disagree at positions 2, 14, 19; scalar/batch UTF-8 and JSON divergence not resolved ([#6](https://github.com/tmasabari/citron-rdna4/issues/6), [#8](https://github.com/tmasabari/citron-rdna4/issues/8)). Selected short and wide greedy continuations matched, not broad certification. |
| R3 physical fit | Partial: historical near-limit runs completed at 16/32/64K with reserve, and replacement 22K/4096-output passed in working tree; GTT staging/migration attribution, live allocation recovery and final immutable candidate provenance open ([#10](https://github.com/tmasabari/citron-rdna4/issues/10)). |
| R4 server | Partial: API smoke passed all three ordinary profiles on dbc4978; historical 64K short-prompt soaks and dedicated llama-swap switch passed. Final exclusive 30-min/50-request soak, switching and full physical matrix remain required. Cache schedule evidence below; [#5](https://github.com/tmasabari/citron-rdna4/issues/5), [#7](https://github.com/tmasabari/citron-rdna4/issues/7). |
| R5 supply chain | Partial: source-only package tooling and root notices, prior CI; exact candidate CI/checksum, security, hosting-side privacy and licensing review remain. |
| R6 publication | BLOCKED until all gates close on the same candidate and maintainer explicitly approves. |

## Recent validated results and limits

- PR #13: on 14e5761, exclusive RX 9070 issue #5 diagnostic passed 24/24 HTTP-text parity comparisons across the two valid 32K/4096 and 16K/32 profiles, three repeats, cold/primed/warm; exactly one output token, 23 cached tokens in warm cases, 12 clean server lifecycles. Matched verified model hashes, 512 MiB guard, Mesa 26.2.4. Short 24-token fixture uses scalar tails in both profiles; it does not establish exact token-ID/logit or wide-batch parity or R2 closure. Issue closure is an owner decision based on the PR.
- PR #12: portable diagnostics for cache reuse, strict/natural continuation with emitted counts/EOG and CPU reference isolation; native-backed cache suite still needs authoritative CI. QKV sampled oracle reconstructed CPU/GPU arithmetic (relative L2 1.01e-7 / 5.18e-8); this explains sampled projection difference only. Disabling sparse split reproduced dense logits, small synthetic kernel probes passed, downstream amplification remains unresolved. F02/F05 deferred; no R2 waiver.
- PR #11: 128 MiB completion-body limit, eight clients, malformed/slow uploads handled as client errors, pinned LangFix checksum. All ordinary profiles passed historical API smoke. Aggregate client memory and slow-client slot starvation remain limitations; trusted loopback only. Full final soak stopped before completion, not counted.
- Ordinary physical evidence: historical near-limit 16/32/64K medians 920/167.322, 3776.2/165.606, 3779.0/164.348 prefill/decode tok/s. 21,808 input/4096 output 3761.1/167.154. Enhanced 64K short-prompt soak 843 completed, 0 failed, 1 intentional cancellation, 1805.81 s; no sampled VRAM/GTT growth. These are historical and not immutable-final-candidate evidence.
- Issue #10 code-recovery hardening (working tree, uncommitted): exception-safe `Compute::Lifetime#close` (every cleanup callback runs, first error re-raised), guaranteed `PromptCache` state reset via `ensure`, and exception-safe `Server#close` (vocab always released even when cache cleanup fails). Guard rejection is now classified separately from driver OOM (`CITRON_GUARD_REJECTED` sentinel → `InferenceDiagnostics::MemoryGuardError` with `vulkan_status`; guard thresholds and semantics unchanged), and `CITRON_MEMORY_TRACE` reports per-allocation outcomes plus freed sizes for attribution. Static analysis: strict `gcc -Werror` syntax check on `src/compute.c`, full native build, both C tests under `-Werror`, 35/35 Ruby test files. Physical GTT attribution, real-hardware failure/recovery and immutable-candidate reruns remain open; R3 unchanged.
- Experimental disposition is in [EXPERIMENTS.md](EXPERIMENTS.md); no experimental gate substitutes for ordinary acceptance.

## Evidence and work tracking

- [Full release ledger at the final PR #13 source tree](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/release/STATUS.md): exact fixtures, hashes, timings, source distinctions, unsuccessful runs, and limitations. Preserve the record; do not copy its chronological narrative into this file.
- [Historical evidence index](evidence/README.md) and [benchmark comparison](../benchmark.md).
- Use existing Issues #5–#10 for tracked investigations. The remaining release evidence is governed by the R0–R6 gates; open focused issues for new actionable work only after checking for duplicates. Do not close a gate or issue solely because documentation moved.

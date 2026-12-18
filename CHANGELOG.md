# Changelog

## 0.1.0-beta.1 — candidate, unpublished

- Consolidate project context into canonical project, state, operator, validation and experimental guides; preserve historical evidence and enforce document-link integrity in portable CI. No inference or release-gate change.

- Close [DFlash2 + PF08 validated performance and deployment candidate](docs/evidence/2026-12-14-dflash2-candidate.md): guarded 64K default, 16K/32K/64K smoke, exact greedy IDs, 535.75 tok/s over 4096 synthetic tokens at 99.17% acceptance, 566.73 tok/s HTTP smoke. Explicit experimental opt-in retained; full certification deferred. No native or ordinary defaults changed.

- Freeze [EX05 experimental reference](docs/evidence/2026-12-14-ex05-baseline.md): adaptive hardening, seeded rejection-correction tests, strict history CI correction and 103/103 physical parity executions. Fixed DFlash2 + PF08 remains opt-in. No ordinary behavior or release-scope changes; direct sampled distribution and repeatability deferred.

- Preserve Citron upstream MIT attribution; establish a sanitized independent source snapshot; establish independent RX 9070 release scope.
- Candidate ordinary 16/32/64K with explicit guarded defaults; research modes require --experimental.
- API-only server by default, optional UI; explicit remote binding opt-in; configurable model alias, health/status/Prometheus routes.
- RDNA4 fragment-layout corrections, memory diagnostics, tests and benchmark tooling inherited from the optimized branch.
- DFlash2 and PF08 remain experimental; 128K/256K speculative capacity and active KV streaming are deferred.
- Release remains blocked until all R0–R6 gates pass on the final candidate. Prioritize functional R2 evidence; #6/#8 deeper numerical research and PR #11 remaining aggregate-memory/slow-client hardening are selected for conditional post-beta deferral pending mandatory checks and documented risk acceptance. Focused R2 CPU isolation and ordinary API smoke passed; record final-candidate provenance and explicit residual-risk acceptance before R2 closure. Reuse applicable evidence without mandatory full numerical reruns. R4 requires standalone lifecycle/resource-release evidence and the final soak; llama-swap remains optional compatibility validation. Existing tests, HTTP limits, memory guard and ordinary scope are unchanged.

- Product README and developer documentation reorganized for RX 9070; comparative benchmark page includes same-board Strata and pinned original XTX measurements, with explicit workload limitations. No engine behavior changed.

- Harden ordinary acceptance evidence, add replayable soak validation and regression tests, explicit experimental benchmark opt-in, deterministic synthetic reference fixture, cache edit/rewind smoke checks, and pre-push privacy protection. No inference kernel or precision change; current physical gates remain open.

- Add opt-in ordinary R3 memory-attribution evidence for #19. Reuse native allocation tracing and selected-client DRM sampling; physical memory review accepted by the maintainer, closing #19 (see [STATE.md](docs/STATE.md)). No allocator, guard or inference-kernel changes.

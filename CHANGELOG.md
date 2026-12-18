# Changelog

## 0.1.0-beta.1 — source-only pre-release

- Consolidate project context into canonical project, state, operator, validation and experimental guides; preserve historical evidence and enforce document-link integrity in portable CI. No inference or release-gate change.

- Close [DFlash2 + PF08 validated performance and deployment candidate](docs/evidence/2026-12-14-dflash2-candidate.md): guarded 64K default, 16K/32K/64K smoke, exact greedy IDs, 535.75 tok/s over 4096 synthetic tokens at 99.17% acceptance, 566.73 tok/s HTTP smoke. Explicit experimental opt-in retained; full certification deferred. No native or ordinary defaults changed.

- Freeze [EX05 experimental reference](docs/evidence/2026-12-14-ex05-baseline.md): adaptive hardening, seeded rejection-correction tests, strict history CI correction and 103/103 physical parity executions. Fixed DFlash2 + PF08 remains opt-in. No ordinary behavior or release-scope changes; direct sampled distribution and repeatability deferred.

- Preserve Citron upstream MIT attribution; establish a sanitized independent source snapshot; establish independent RX 9070 release scope.
- Candidate ordinary 16/32/64K with explicit guarded defaults; research modes require --experimental.
- API-only server by default, optional UI; explicit remote binding opt-in; configurable model alias, health/status/Prometheus routes.
- RDNA4 fragment-layout corrections, memory diagnostics, tests and benchmark tooling inherited from the optimized branch.
- DFlash2 and PF08 remain experimental; 128K/256K speculative capacity and active KV streaming are deferred.
- Ordinary beta acceptance completed: [frozen candidate release](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1) and [evidence](https://github.com/tmasabari/citron-rdna4/issues/21). #6/#8 residual numerical research and PR #11 aggregate memory/slow-client fairness are deferred with accepted scoped risk. No universal numerical parity claim, public-network support or guard/test relaxation.

- Product README and developer documentation reorganized for RX 9070; comparative benchmark page includes same-board Strata and pinned original XTX measurements, with explicit workload limitations. No engine behavior changed.

- Harden ordinary acceptance evidence, add replayable soak validation and regression tests, explicit experimental benchmark opt-in, deterministic synthetic reference fixture, cache edit/rewind smoke checks, and pre-push privacy protection. No inference kernel or precision change; physical gates were open at that stage.

- Add opt-in ordinary R3 memory-attribution evidence for #19. Reuse native allocation tracing and selected-client DRM sampling; physical memory review accepted by the maintainer, closing #19 (see [STATE.md](docs/STATE.md)). No allocator, guard or inference-kernel changes.

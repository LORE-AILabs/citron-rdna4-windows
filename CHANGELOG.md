# Changelog

## 0.1.0-beta.1 — candidate, unpublished

- Preserve Citron upstream MIT attribution; establish a sanitized independent source snapshot; establish independent RX 9070 release scope.
- Candidate ordinary 16/32/64K with explicit guarded defaults; research modes require --experimental.
- API-only server by default, optional UI; explicit remote binding opt-in; configurable model alias, health/status/Prometheus routes.
- RDNA4 fragment-layout corrections, memory diagnostics, tests and benchmark tooling inherited from the optimized branch.
- DFlash2 and PF08 remain experimental; 128K/256K speculative capacity and active KV streaming are deferred.
- Release blocked until current-commit CI, clean install, physical parity, soak and API tests pass.

- Product README and developer documentation reorganized for RX 9070; comparative benchmark page includes same-board Strata and pinned original XTX measurements, with explicit workload limitations. No engine behavior changed.

- Harden ordinary acceptance evidence, add replayable soak validation and regression tests, explicit experimental benchmark opt-in, deterministic synthetic reference fixture, cache edit/rewind smoke checks, and pre-push privacy protection. No inference kernel or precision change; current physical gates remain open.

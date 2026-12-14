# Beta release status

**BLOCKED — 0.1.0-beta.1 candidate; no publication.**

Reviewed main: 9c7e72a1d47eb3db01b58e18b2015155f1962305. [Portable and native CI passed](https://github.com/tmasabari/citron-rdna4/actions/runs/49256792252): 42 portable Ruby runs / 87,781 assertions, 27 C assertions, 97 SPIR-V validations, no failures. The physical acceptance report covers the unchanged inference engine. Repository-side remediation is not new hardware evidence.

| Gate | Reviewed state |
|---|---|
| R0 | Partial: reachable history clean; old unreachable metadata exposure needs hosting-side handling |
| R1 | CI build passes; final changed-tree CI and clean-device install pending |
| R2 | Blocked: same-fixture CPU/GPU 21/23 and batch consistency not resolved |
| R3 | Conditional: reported near-limit and sustained generation passed; explicit guard rejection and recovery outstanding |
| R4 | Partial: reported 786-request soak and smoke passed; strict counter evidence, rewind/edit, llama-swap switching outstanding |
| R5 | Partial: CI passed at reviewed SHA; source artifact/checksum and final privacy review pending |
| R6 | Blocked; no tag or release |

[Physical report](FINAL-VALIDATION.md), [benchmark](../../benchmark.md), [review closure plan](REMEDIATION.md), [mandatory contract](BETA.md). DFlash2, PF08, 128K/256K and active KV streaming remain experimental/deferred. Do not treat an unmatched Strata comparison as mandatory ordinary engine correctness. No relaxation of numerical thresholds or memory guards.

Ordinary reported medians: 16K/32 batch 920 PP and 167.322 TG; 32K/4096 3776.2/165.606; 64K/4096 3779.0/164.348; 21808 fresh plus 4096 output 3761.1/167.154. Actual board headroom at least 1505 MiB in the reported table. Raw evidence stays local.

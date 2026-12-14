# Beta release status

**BLOCKED — 0.1.0-beta.1 candidate; no tag or published release.**

Current candidate commits: `e47abc5d0baaa223a736b992d1cdb21a2edbafd6` + `db0b0b6` (acceptance-driver fix); the validation report commit follows.

The clean public snapshot passed portable and native CI, and the 2026-12-14 physical acceptance run passed the ordinary 16K/32K/64K and 22K/4096 gates with 256/4096-token outputs, a 512 MiB guard and no headroom failures. API smoke/monitoring passed for all three profiles and a 786-request / 1801 s soak completed with constant VRAM/GTT. The blocker is correctness evidence: the historical CPU-reference 21/23 top-1 result reproduces in count on a regenerated fixture (21/23), with both mismatches in flat/near-tie distributions, but the exact historical fixture/logits are not in the public tree. Under the strict beta gate this remains an unresolved cross-reference item and blocks publication.

| Gate | State |
|---|---|
| R0 identity | PASS — sanitized history, public tree/history guards, noreply metadata |
| R1 build | PASS — clean `rake release_check`, portable/native tests, 97+ SPIR-V artifacts validated |
| R2 correctness | BLOCKED / partial — no reproduced same-path generation defect; historical 21/23 and current regenerated 21/23 with near-tie analysis; exact fixture unavailable |
| R3 fit | PASS — 16K/32K/64K 256-token and 22K/4096-token gates; guard headroom; 128K not claimed |
| R4 server | PASS — API smoke/monitoring all profiles; 786-request / 1801 s soak, VRAM constant, 0 failed |
| R5 supply chain | PASS pending final CI — privacy guards, licenses/notices, current-SHA CI pending push |
| R6 publish | BLOCKED — R2 closure and maintainer approval required |

See [FINAL-VALIDATION.md](FINAL-VALIDATION.md) for the workstream table, correctness/performance reports, remaining activities and the exact publication commands. Per maintainer direction (2026-12-14), optional non-mandatory follow-ups (current-snapshot DFlash2/PF08 matrix, controlled Strata comparison, live llama-swap switching, 128K, second soak) were not rerun; their scripts/raw logs remain under `build/` (gitignored) and the completed 786-request/1801 s soak is used for R4.

## Current physical evidence (2026-12-14)

Host: Ubuntu 26.04, RX 9070 (gfx1201, RADV 26.2.4), Vulkan 1.4.354, 16,304 MiB board VRAM, host staging, 512 MiB guard, greedy seed 42, one warmup + three measured runs. Model: documented GSQ IQ3_XXS first shard (SHA-256 `6c9edd5e…`) plus the IQ4_NL PLE shard (`419b9385…`).

| Profile | Prompt tokens | Output | Prefill median tok/s | Decode median tok/s | Peak VRAM / GTT MiB |
|---|---:|---:|---:|---:|---:|
| 16K, batch 32 | 16,008 | 256 | 920.0 | 167.322 | 14,466 / 5,917 |
| 32K, batch 4096 | 32,480 | 256 | 3,776.2 | 165.606 | 14,451 / 3,033 |
| 64K, batch 4096 | 64,960 | 256 | 3,779.0 | 164.348 | 14,799 / 3,104 |
| 32K, 22K prompt, batch 4096 | 21,808 | 4096 | 3,761.1 | 167.154 | 14,437 / 3,031 |

The 16K prefill lower value is expected: its beta physical batch is 32, not 4096. All runs emitted the full requested tokens and stayed above the guard.

## Correctness note

The 2026-12-13 record reported CPU-reference 21/23 top-1 (relative L2 0.0279–0.5602, minimum top-20 overlap 9) on a fixed 23-token input. The exact historical token/logit artifacts are not in the public tree. On a regenerated 23-token fixture, the current `e47abc5` build also scores 21/23, with relative L2 0.0393–0.1255 and minimum top-20 overlap 16. Both mismatches are flat/near-tie distributions (position 14: engine top-1 margin 0.0066; position 2: different candidate sets, engine margin 0.062). This is a characterized cross-implementation near-tie limitation, not a reproduced same-path kernel defect. Publication remains blocked until the exact historical fixture is replayed or the maintainer accepts the documented tolerance.

## Historical context

The project preserves upstream MIT attribution and pinned submodules without importing legacy Git history. Earlier documents record rejected experiments and superseded requirements; the beta contract in [BETA.md](BETA.md) takes precedence. DFlash2/PF08/128K/256K remain explicit experiments, not supported beta modes. Active KV streaming is unimplemented. Historical evidence is not invalidated by this update, but no new hardware claims are made beyond the table above.

The public project must not link to private development artifacts or copy raw system information. GitHub noreply and tracked-tree privacy guards are required.
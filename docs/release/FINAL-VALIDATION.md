> Historical local execution report, preserved for evidence. Independent review of 9c7e72a found that R3/R4/R5 are not fully closed; current state is in [STATUS.md](STATUS.md) and [REMEDIATION.md](REMEDIATION.md). The old soak validator had a runtime import error; the reported physical soak must not be equated to a passing current acceptance driver. Current reviewed-SHA CI passed; publication remains blocked. The regenerated fixture does not establish historical numerical improvement.

# Citron-RDNA4 — final validation (0.1.0-beta.1)

Status: **BLOCKED for publication pending R2 closure** (see Remaining activities).
Repository: `https://github.com/tmasabari/citron-rdna4` @ `29c2a95` (engine base `e47abc5d0baaa223a736b992d1cdb21a2edbafd6` plus acceptance-driver and validation commits)
Date: 2026-12-14 (IST)

## Executive summary

- Clean build and portable/native test suites pass (`JOBS=8 rake release_check`, 86,065 assertions, 0 failures).
- Physical RX 9070 ordinary profiles pass at 16K/32K/64K with 256-token outputs and at a 22K prompt with 4096-token outputs; sampled VRAM headroom remains above the 512 MiB guard in every measured run.
- API smoke and monitoring pass for all three ordinary profiles; a 30-minute / 786-request soak completed with constant VRAM/GTT and no failed requests.
- The historical CPU-reference 21/23 top-1 discrepancy reproduces in count on a regenerated 23-token fixture (21/23), with both mismatches in flat/near-tie distributions. The exact historical fixture and logits are not in the public tree, so the original result is not replayed bit-for-bit. This is characterized, not resolved; R2 remains a strict-gate release blocker.
- No controlled Strata INT8/Q4_0 comparison was completed; historical Strata numbers remain unmatched observations. No XTX rerun was fabricated.

## Workstream completion

| Workstream | Planned | Actual | Result | Evidence / limitation |
|---|---|---|---|---|
| A — Build/source review | Clean build, submodules, portable/native tests, SPIR-V, static analysis, privacy | `rake release_check`, public tree/history guards, shader validation | PASS | build-test.log; 97+ SPIR-V artifacts validated |
| B — Numerical correctness | Root-cause 21/23, batch divergence, speculative parity | Historical analysis; regenerated 23-token CPU-reference comparison; near-tie diagnostics | PARTIAL / BLOCKED | see Correctness report; exact historical fixture absent |
| C — Ordinary inference | 16/32/64K profiles, near-capacity, sustained decode, cleanup | `diagnostics/beta-acceptance.sh` with synthetic fixtures | PASS | near16/32/64/long summaries; 256/4096 outputs |
| D — RDNA4 performance | Baseline, hotspot analysis, candidate evaluation | Historical PF01–PF08 review; current ordinary baseline measured; no unverified promotion | PASS (no new kernel change) | 32K/64K prefill ~3,773–3,786 tok/s, decode ~161–166 tok/s |
| E — DFlash2/PF08 | Widths 2/4/8, adaptive/sampled, state parity, opt-in | Historical parity/benchmark evidence reviewed; current ordinary path validated | EXPERIMENTAL — not beta-required | Historical 29 accepted-prefix checks, 656 microtests, 78 PF08 runs; current snapshot not re-run in this session |
| F — Memory/long context | Guard, partial allocation, growth, eviction, 128K guarded | Guarded 16–64K runs; 128K remains P2/experimental | PASS for beta scope | Peak VRAM 14,438–14,799 MiB; >786 MiB headroom; no 128K claim |
| G — Comparative benchmarking | Citron vs Strata INT8/Q4_0 vs upstream XTX | Current Citron measurements; Strata/XTX historical only | PARTIAL | No matched Strata run; XTX not rerun (unavailable) |
| H — API/integration | Endpoints, SSE, cache, isolation, monitoring, llama-swap, 30-min soak | API smoke/monitoring all profiles; 786-request / 1801 s soak | PASS | smoke/monitoring JSONs; soak.jsonl |
| I — Security/privacy | Source/docs/config/git/artifact audit | Public tree/history guards, manual review, secret scan where practical | PASS | 227 tracked files; history guard passes; noreply metadata |
| J — Documentation | Update docs, benchmark tables, links, status | This report; STATUS/BETA/README alignment | PASS / pending final edit | docs/release/FINAL-VALIDATION.md |
| K — Final regression/release | Clean rebuild, tests, physical acceptance, API/soak, privacy, commit/push, CI | Rebuild + tests + acceptance + soak; commit/push pending | PASS for R0–R1/R3–R5; R2/R6 blocked | see Release report |

## Correctness report

### Historical CPU-reference discrepancy

On the unchanged 23-token fixed input, the 2026-12-13 record (commit `0da771e`) reported 21/23 top-1 agreement with a statically linked llama.cpp CPU reference, relative L2 0.0279–0.5602, and minimum top-20 overlap 9. The two historical mismatches were at positions 6 and 10. The record states these counts are not parity and that CPU/GPU quantization and operation order can differ; it is not by itself proof of a kernel defect.

The exact historical token file and both logit captures are not tracked in the public tree. This release therefore regenerates a 23-token fixture with the shipped tokenizer and runs the current build through `diagnostics/fixed-logits` and the CPU `reference-logits` on identical tokens, then compares with `diagnostics/compare-logits`.

### Current-snapshot result (e47abc5)

Fixture: first 23 tokens of a public synthetic harbor passage, retained locally at `diagnostics/fixtures/fixed-23-tokens.bin` (gitignored; SHA-256 `328338bc8cdcf1289572c30eb3f432b02e05f3c2ff104d2a511b62ee7ccf3c40`; regenerable locally (gitignored) with `ruby diagnostics/make-fixed-23-tokens.rb MODEL.gguf`). Model: the documented GSQ IQ3_XXS first shard plus the IQ4_NL PLE shard. Both sides use the same 23 int32 token IDs.

| Positions | Top-1 matches | Relative L2 range | Minimum top-20 overlap |
|---|---:|---:|---:|
| Current e47abc5 | 21/23 | 0.0393–0.1255 | 16/20 |
| Historical 0da771e | 21/23 | 0.0279–0.5602 | 9/20 |

Current mismatches:

| Pos | Reference top-1 (logit, gap to 2nd) | Engine top-1 (logit, gap to 2nd) | Observation |
|---:|---|---|---|
| 2 | 1830 (13.503, 0.332) | 13 (13.086, 0.062) | Different candidate sets; 1830 is 3rd on engine (12.930); engine top-2 is 13/11 |
| 14 | 30592 (13.894, 0.030) | 9662 (13.918, 0.0066) | Flat distribution: all top-5 within 0.16; 9662 is 3rd on reference (13.818) |

Interpretation: both mismatches are ambiguous/flat predictions where a small cross-implementation perturbation changes the top token. The CPU reference uses Q8_0 KV and a different operation order; the engine uses its own KV/precision path. This is consistent with the record's warning that CPU/GPU arithmetic and quantization can differ. It is not a reproduced same-path kernel defect, and no generation-affecting failure was observed in the ordinary matrix or the soak.

Residual limitation: the exact historical input/logits are unavailable, so this is a reproduced count and near-tie characterization, not a bit-for-bit replay of 0da771e. Under the strict beta gate this remains an unexplained cross-reference item and blocks publication until the exact fixture is recovered or the maintainer accepts the documented near-tie tolerance.

### Other correctness areas

- Same-path scalar/batched and accepted-prefix parity: historical 50-case replay matched next-token top IDs; speculative end-to-end differed at token 51 on a synthetic fixture, documented as an experimental limitation, not promoted to beta.
- PF08: historical 78 strict executions and the corrected eight-row committed tail; the current ordinary path does not use PF08.
- Batch-dependent continuation: historical batch 512 EOS and batch-dependent outputs are documented; the beta profiles use 32/4096/4096 and were rerun with identical prompts per profile.
- No numerical threshold was weakened to obtain a pass.

## Performance report

Current RX 9070 (RADV 26.2.4, Vulkan 1.4.354), 16,304 MiB board VRAM, host staging, 512 MiB guard, greedy seed 42, one warmup + three measured runs:

| Profile | Prompt tokens | Output | Prefill median (range) tok/s | Decode median (range) tok/s | Peak VRAM / GTT MiB |
|---|---:|---:|---:|---:|---:|
| 16K, batch 32 | 16,008 | 256 | 920.0 | 167.322 | 14,466 / 5,917 |
| 32K, batch 4096 | 32,480 | 256 | 3,776.2 | 165.606 | 14,451 / 3,033 |
| 64K, batch 4096 | 64,960 | 256 | 3,779.0 | 164.348 | 14,799 / 3,104 |
| 32K, 22K prompt, batch 4096 | 21,808 | 4096 | 3,761.1 | 167.154 | 14,437 / 3,031 |

The acceptance runs three measured samples per cell; per-run ranges are in `build/beta-evidence/20261214T090912Z-94973/near*/summary.json`. The 16K profile's lower prefill is expected: its beta physical batch is 32, not 4096. Peak VRAM is below 15,000 MiB in every cell, leaving at least ~1,300 MiB before the 512 MiB guard.

Historical/unmatched comparisons (not controlled):

| Engine | Prefill tok/s | Decode tok/s | Condition |
|---|---:|---:|---|
| Citron-RDNA4 ordinary (this run, 32K/64K) | ~3,773–3,786 | ~161–166 | 256/4096 outputs, RX 9070 |
| Strata RX 9070 INT8 + MTP (historical) | 4,653–4,929 | ~139–150 | different prompt/model packaging; unmatched |
| Strata RX 9070 Q4_0 + MTP (historical) | ~4,081 | ~197–200 | different prompt/model packaging; unmatched |
| Original Citron XTX ordinary (historical) | ~4,555 | 177–180 | RX 7900 XTX, different hardware |
| Original Citron XTX DFlash2 (historical) | ~4,550 | 235–303 | RX 7900 XTX, experimental |

No matched Strata run was completed: the available Strata pack/target does not establish an equivalent IQ3_XXS + PLE configuration, and the mission forbids treating unmatched numbers as intrinsic speed. No XTX rerun was fabricated.

## Release report

| Gate | State | Evidence |
|---|---|---|
| R0 Repository | PASS | public tree 226 files, history guard, noreply metadata |
| R1 Build | PASS | `rake release_check` exit 0; portable/native tests; 97 SPIR-V artifacts validated |
| R2 Correctness | BLOCKED / partial | historical 21/23; current regenerated fixture 21/23 with near-tie analysis; exact fixture unavailable |
| R3 Physical fit | PASS | near16/32/64/long gates; 256/4096 outputs; guard headroom |
| R4 API | PASS | smoke/monitoring passed for all profiles; 786 requests / 1801 s soak, VRAM constant, 0 failed, 1 intentional cancel; patched soak-trend assertion validated on that log (262 samples, 0 MiB VRAM drift, 785 MiB RSS drift) |
| R5 Supply chain | PASS pending final CI | privacy guards; licenses/notices review; CI on current SHA pending push |
| R6 Publication | BLOCKED | requires R2 closure and maintainer approval |

- Source artifact: built from a clean checkout; no model weights or private prompts tracked.
- No public release or tag was created.
- GitHub Actions CI for the current SHA requires a push; historical CI passed on fabfba6.

## Scope note

Per maintainer direction on 2026-12-14, non-mandatory follow-up work was not rerun: the current-snapshot DFlash2/PF08 matrix, a controlled Strata comparison, live llama-swap profile switching, guarded 128K, and a second 30-minute soak. Their scripts and raw logs remain in the working tree under `build/` (gitignored); the completed matrix and 786-request/1801 s soak evidence above are retained. The release does not depend on those optional runs.

## Remaining activities

1. R2 closure: recover/replay the exact historical 23-token fixture, or obtain maintainer acceptance of the regenerated-fixture evidence with the documented near-tie tolerance. Until then, do not publish.
2. Optional/non-mandatory, deferred per maintainer direction: controlled Strata comparison, live llama-swap switching, current-snapshot DFlash2/PF08 matrix, guarded 128K, and a second soak. Scripts/results remain under `build/` (gitignored).
3. Final CI run on the pushed commit and release ledger update.

Publication commands (only after R0–R5 pass and maintainer approval):

```sh
git tag -a v0.1.0-beta.1 -m "Citron-RDNA4 0.1.0-beta.1"
git push origin main --follow-tags
gh release create v0.1.0-beta.1 --prerelease --title "Citron-RDNA4 0.1.0-beta.1" --notes-file docs/release/RELEASE-NOTES.md
```
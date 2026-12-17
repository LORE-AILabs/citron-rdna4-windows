# Ordinary beta closure and further exploration

Date: 2026-12-14. Candidate: 0.1.0-beta.1. Reviewed source: d5dce2a60b462f96d01301e079ffb69eb75a910b. This is a proposed closure record, not a release approval. See [BETA.md](BETA.md), [STATUS.md](STATUS.md), [FINAL-VALIDATION.md](FINAL-VALIDATION.md) and [CLOSE-RELEASE.md](CLOSE-RELEASE.md). Where a mandatory gate remains unresolved, retain its blocked state. Nonmandatory research is deferred by maintainer direction.

## Supported scope

Single RX 9070 (gfx1201), Linux RADV, verified Qwen4-35B-A3B GSQ-RCO IQ3_XXS and documented PLE shard, ordinary text inference, 16K/32K/64K context and single active request. Source-only prerelease. No draft, PF08, loop adapter, LangFix, native 16384 prefill batch, 128K/256K support, active KV streaming, other-model or other-GPU certification.

## Completed evidence and remaining gates

| Gate | Evidence | State |
|---|---|---|
| R0 | Current public tree/history guards passed, raw evidence kept local | Current source passes guardrails; historical exposed objects/workflow metadata need hosting-side review; do not certify erasure |
| R1 | Candidate CI 49302421512 passed; local release_check passed; fresh recursive clone pinned llama.cpp 7258196bf3df9cd7d78e8a00111f5412cf8c55da and qwen4-langfix 437916421358627f2f0c8b4d43002bdb8feaa6a9 | Fresh checkout test failed with inherited CITRON_PREFILL_MICROBATCH; rerun release_check with clean environment |
| R2 | Six selected scalar/batch top-1 comparisons passed; CPU reference 21/23; deterministic recovery and cache parity passed | Targeted mandatory correctness closure remains; see below |
| R3 | Reported near-capacity 16K/32K/64K and 4096-output runs passed; two controlled planner rejection/fresh-process recovery checks passed | Passed within tested scope; no live transient allocation failure recovery claim |
| R4 | Both API smoke scripts passed on all three profiles; exclusive llama-swap 16K→32K→64K→16K, four activations and three switches; deterministic return; 843 completions/1805.81 seconds, zero failures, one intended cancellation | Tested integration and soak passed; retain provenance and scope limitations |
| R5 | Source archive, COMMIT and SUBMODULES checksum validation passed at d5dce2a; dependency root notices previously reviewed | Package generated and verified for reviewed SHA; regenerate after any subsequent source/documentation commit; verify final CI and privacy |
| R6 | No release/tag approval implied | Blocked until mandatory gates resolved and explicit publication approval |

Physical evidence is maintainer-reported. Later runtime excerpts do not capture all immutable candidate and model provenance; record exact commit, model and fixture hashes, driver and unchanged inference source when closing the ledger. Fresh checkout on the existing target machine is not independent-machine certification. Keep raw logs in ignored build directories.

## R2: minimum required for ordinary beta

The existing BETA.md requires stable greedy expected-token fixtures, investigation of the known same-token CPU/GPU and batch differences, no unexplained critical divergence, finite/valid sampled outputs and supported stop/UTF8/tool behavior. It does not require bit-identical logits or 100% cross-implementation top-1 agreement. Do not change those requirements or introduce an aggregate top-1 pass percentage.

1. Verify the exact target and PLE hashes, token IDs, prediction positions, and reference precision/settings. The regenerated 23-token fixture hash is 328338bc8cdcf1289572c30eb3f432b02e05f3c2ff104d2a511b62ee7ccf3c40. The original historical fixture is a best-effort recovery item; if unavailable, state that fact rather than claim reproduction. Use the existing regenerated fixture.
2. Review the two regenerated CPU/GPU mismatches at positions 2 and 14. Position 14 has CPU/GPU margins 0.030/0.0066, consistent with near-tie sensitivity, not proof of cause. Position 2 has margins 0.332/0.062 and the CPU-selected token ranks third on GPU: do not waive it based only on the GPU gap. Compare matched reference settings where supported, and determine whether evidence indicates a critical production defect. Do not require full layer-by-layer tracing unless a material unexplained difference persists. Record any remaining uncertainty and maintain the blocker if critical divergence cannot be excluded.
3. Use a small, fixed, independently reviewed expected-token fixture set on the ordinary production path, covering stable greedy continuation and the supported scalar/32/4096 paths, including a real 4096-wide dispatch and a continuation boundary. Reuse existing successful batch evidence where applicable, supplement only its gaps; the existing 20-candidate final-position audit is not a complete production greedy oracle. Investigate unexplained high-confidence changes, premature EOS or invalid candidates. Use the same model, token IDs and prediction positions when comparing. No full-context exhaustive sweep.
4. Reuse all passed API/cache/rewind/stream/soak/recovery evidence. Verify only outstanding finite/valid sampled-candidate, stop sequence, UTF-8 and supported tool-call handling with focused fixtures or existing tests whose coverage is adequate. No broad model capability benchmark. A model instruction-following error alone is not proof of an engine defect; compare an appropriate reference if necessary.
5. Record exact evidence, disposition of the known discrepancies, and a pass/fail decision. No confirmed critical defect may be deferred. If unresolved material divergence remains, keep R2 blocked or request a separate explicit supported-scope revision; no blanket near-tie waiver or implicit release approval. Modify production code only for a reproducible defect and rerun affected gates.

## Clean-environment installation retry

The fresh clone failed because Tuning defaults to the process ENV: an inherited CITRON_PREFILL_MICROBATCH overrides 16384 to 4096 and makes a nil requested batch invalid. This explains the two observed tuning test failures. Use an existing fresh checkout and run the release check in a subshell after removing inherited CITRON_* variables. Do not globally change experimental settings. A successful retry is needed before marking R1 complete. Follow-up test hygiene: pass env: {} to default-policy unit tests and isolate release test subprocesses from ambient tuning without changing production configuration. Escalate if the clean run still fails.

Clean recursive clones must also fetch the pinned LangFix LFS object before `rake release_check`. If `ext/citron/langfix.rb` reports a Git LFS pointer, run `git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt`, verify the checkpoint SHA-256 `5c9126410c4134b38753d3323f0c6848a629fd6fe8ffd919613f4fcbe8b5045b`, then rerun the release check. The build script enforces this checksum. Do not treat the pointer as the checkpoint or waive R1 for a pointer checkout.

## Deferred further exploration (not beta gates)

| ID | Activity | Reopen condition |
|---|---|---|
| EX01 | Bit-identical CPU/GPU logits; full-vocabulary and exhaustive layer tracing | Research need or reproduced material defect |
| EX02 | Recovery of unavailable historical raw fixtures beyond reasonable local search | Evidence becomes available or necessary to resolve critical divergence |
| EX03 | Large model-quality benchmarks (coding, reasoning, multilingual), perplexity/KL distribution studies | Post-beta quality/performance characterization |
| EX04 | Exhaustive batch-size, position and full-context logit sweeps | Expanded support scope or reproduced batch defect |
| EX05 | [Frozen experimental baseline](../rx9070/results/2026-12-14-ex05-baseline.md) and [validated DFlash2 + PF08 performance/deployment candidate](../rx9070/results/2026-12-14-dflash2-candidate.md); 535.75 tok/s matched sustained synthetic probe | Full support remains separate: repeated/sustained HTTP, nondegenerate sampled equivalence, near-capacity and lifecycle checks. No ordinary scope change |
| EX06 | 128K/256K context, active KV streaming, native large physical batches | P0 experimental candidate: static sparse host K/V and wide planner; [independent gates](../rx9070/EX06-LOCAL-ACCEPTANCE.md) pending; dynamic streaming remains open |
| EX07 | Matched Strata comparison and cross-GPU certification | Comparable models and target hardware available |
| EX08 | 16K prefill and further RDNA4 kernel optimization | After stable beta; controlled regression baseline |
| EX09 | Multi-hour/full-context soak and live transient allocation recovery research | Relevant memory/lifecycle change or expanded reliability scope; no unsupported recovery claim |
| EX10 | Ambient environment test-isolation improvements | Post-beta if clean retry passes; otherwise fix before release |

No repeated full soak, already-passed physical benchmarks, API smoke or switching merely for documentation changes. If relevant engine, memory or deployment behavior changes, repeat the affected gates. No experimental throughput claim as supported ordinary throughput.

## Final release review

Close the clean-environment build, targeted R2 checks and hosting-side privacy/security review. Reconcile evidence into the authoritative status ledger; preserve prior historical reports. Final candidate CI and archive checksums must refer to the immutable candidate. Do not create a tag or public prerelease before all mandatory gates pass or an explicitly approved scope revision is documented. This file alone neither closes those gates nor approves publication.

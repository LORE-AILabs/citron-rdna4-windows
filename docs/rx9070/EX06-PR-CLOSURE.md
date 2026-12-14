# EX06 static long-context milestone — PR #3 acceptance

Decision: accept the reported hardware evidence for experimental static K/V backing at 128K and 256K, with native physical batches up to 4096 in the tested configurations. This is a reduced PR scope, not a production release or a claim that all original EX06 research is complete. Ordinary beta defaults and release gates are unchanged.

## Evidence identity

Reported by maintainer, 2026-12-15 (IST). Base commit `5b738298314c08bcb5b30d6cb4dafb930cb67b1c` plus locally applied Ruby remediation; the base SHA alone does not identify the tested tree. The reported SHA256 values are:

| Source | SHA256 |
|---|---|
| `lib/citron/memory_plan.rb` | `7e11639a55c903d72acdb3c7b2c0d1c9e2e7c56052978ad2772e2fe117a466d1` |
| `lib/citron/long_context_prefill.rb` | `1f3030e4889651ba923fe594d262b144c8fd38d1790cf075ae0377491f62abbb` |
| `lib/citron/qwen4_verifier.rb` | `b2adb20aa2451c95aa48ef3e7d79a88c6d58e66be126eef978c589dc6374ebf8` |
| `diagnostics/ex06-close-pr.rb` (V5) | `981da33901143a142471dade07492174d43dec8234158620698a6128ff0478f1` |
| Target shard 1 | `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033` |
| Target shard 2 | `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |
| DFlash2 Q8_0 draft | `7edcdaf1c20aa629e2638fbde50310db5f560aa3dabb863cddf47e7bd185ef18` |

Target: Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS, two shards. RX 9070 16304 MiB VRAM. Planning allowance 256 MiB separate from 512 MiB runtime reserve; host K/V budget 4096 MiB. Greedy temperature 0, width 8. Raw logs remain local. Driver/firmware and whole-tree provenance are not fully pinned in this final run.

## Focused final hardware gate

One trial per mode, generation only, native physical 4096, 258048 input + 4096 output = 262144. No extra hardware repetitions required for this reduced experimental gate.

| Metric | Ordinary | DFlash2 |
|---|---:|---:|
| Worker result | PASS | PASS |
| Output tokens | 4096 | 4096 |
| Full-width dispatches | 62 | 62 |
| Decode tok/s | 148.8598 | 415.3061 |
| First token, including initialization (s) | 113.5422 | 124.1964 |
| Worker total wall (s) | 141.4907 | 134.5796 |
| Host K/V (MiB) | 1328 | 1872 |
| Sampled peak VRAM (MiB) | 15637.01 | 15658.53 |
| Sampled unused VRAM (MiB) | 666.99 | 645.47 |
| Sampled peak GTT (MiB) | 4810.13 | 5352.74 |
| Device loss | None reported | None reported |

Identical fixture SHA256: `982c5edef68eae9c1ac20be0b1011436767e770e4a699d866d91c7fec737ab00`.
Identical generated-token SHA256: `5b1761e8129ad8ac4ffa429c5ccd545216d4400132ef7f05f9684d879509e4a1`.
Greedy DFlash2 parity PASS. Both plans and workers PASS. Overall validator BLOCKED solely on missing fully resident independent reference; retain that result and `release_certified:false` unchanged. This is a cyclic synthetic fixture, not independent accuracy certification. Decode speedup 2.79x; total worker wall reduction 4.88% on this one fixture. No claim of sustained speed on diverse prompts.

## Prior evidence retained, no repetition

- 64K allocated / 8195 actual prompt smoke: resident and minimum-spill modes passed.
- Near-capacity 128K: ordinary resident and minimum-spill passed; DFlash2 resident passed at 512 MiB reserve, 434.53 tok/s decode. Ordinary/DFlash2 token parity matched.
- Initial 256K batch 4096 failed with allocation guard and a GPU graphics-ring timeout. Kernel log confirmed ring reset succeeded. Underlying reason for the timeout is not proven. Fixed 256 MiB planning allowance and serialized sparse bulk-prefill workaround were validated together, not independently isolated.
- Remediated 256K ordinary batch 1024: boundary/rollback and 256 outputs passed, prefill 2489.68 tok/s, decode 149.09 tok/s.
- Remediated 256K native batch 4096: both modes passed boundary/rollback and 256 outputs, prefill 2351.81/2166.91, decode 147.41/371.55 tok/s (ordinary/DFlash2). Cross-batch greedy outputs matched; candidate-logit hashes differed across batch 1024/4096, and numerical error magnitude is not yet established. Same-batch ordinary/DFlash2 candidate hashes matched.

## Closure scope and remaining work

Accept only static host-backed quantized K/V, existing model precision, explicit experimental opt-in, and tested physical batch widths. Native 8192/16384 execution, dynamic active K/V streaming, independent larger-memory reference, sampled/adaptive parity, HTTP session park/restore/cancel, dynamic heap budgeting, performance tuning and production certification are deferred. No silent relaxation of original numerical tests, no change to ordinary beta scope, no claim that deferred gates pass.

## Remaining non-hardware merge gates

Commit the exact locally tested engine tree and this summarized evidence, update the PR description and acceptance scope, verify the recorded source hashes, preserve MIT/upstream attribution and dependency pins, pass the public-history guard with GitHub noreply author and committer identities, and pass required CI at the final candidate head. The existing remote experimental branch contains commits with noncompliant author/committer metadata; use a clean squash based on main, retaining a local backup, and only update the PR head with an explicit maintainer-approved lease or use a replacement PR. Do not weaken the guard or rewrite main. Do not add private logs, local paths, models, credentials or unrelated files. No additional GPU runs for this closure unless the tested engine source changes or new evidence invalidates the acceptance.

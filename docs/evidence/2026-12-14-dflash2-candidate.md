# DFlash2 + PF08 validated performance and deployment candidate — 2026-12-14

**Disposition:** close the performance/deployment candidate milestone; retain explicit experimental opt-in. No claim of full production support or beta release approval. [PR #2](https://github.com/tmasabari/citron-rdna4/pull/2), physical source `3f0d685bb38c3bc0db7765d1477212d71b9ecb08`. [Frozen EX05 reference](2026-12-14-ex05-baseline.md) remains immutable historical evidence. The closure changes documentation and launcher messaging only; no change to inference algorithms, native code, shaders, model identity or submodules.

## Provenance

Operator reports `citron-dflash2-smoke.out` (17:05:11–17:11:43 UTC, 6m32s) and `citron-dflash2-speed.out` (17:15:13–17:18:33 UTC, 3m20s), 2026-12-14. JSONL reviewed; all scenarios completed with review_required, no blocked scenarios. Exact source `3f0d685bb38c3bc0db7765d1477212d71b9ecb08`, Ruby 3.3.8, kernel 7.0.0-48-generic, AMD Radeon RX 9070 RADV GFX1201 discrete GPU, Mesa 26.2.4-1ubuntu1~26.04.1, Vulkan 1.4.354. Submodules `7258196bf3df9cd7d78e8a00111f5412cf8c55da` and `437916421358627f2f0c8b4d43002bdb8feaa6a9`. All three pinned weight hashes matched in every scenario; see [model setup](../GUIDE.md#tested-model-setup). Private raw prompt bytes, token sequences, local paths and logs remain outside Git.

| Fixture | Tokens | Raw bytes SHA-256 | Token IDs SHA-256 (packed uint32 LE) |
|---|---:|---|---|
| Original long | 22014 | `cc94c6a8893478caf278cbb8d22136d6f116787ee63735e0fd508c04de9ccadf` | `4424c3adb856cddfccc69daf0182a9015e0e218ec0cd56706f2558f378b2f238` |
| Committed synthetic high acceptance | 326 | `0b7bf12b67547ae36b94d56550b5bde6c8e7981b39506ee0b9b07ac988c6021e` | `22cddbfe23edf9cc0031a7fd22fa702226cdbf788bea7260be69c5af856a6770` |
| 16K secondary synthetic | 168 | `0734ed6a4b209acb110cddb49dcb0e15f7cdd7c01cae19c3087d2a8eacdcb495` | `4c37e15b882db0791c1e1f09d82c36824481de9f3d7d58161c7c95212b7cd045` |

## Measured direct sustained probe

One warmup plus one measured trial per mode/fixture. 64K allocation, logical batch 16384 / physical 4096, fresh input, greedy temperature 0, seed 42, top-k20, top-p0.95, min-p0, presence penalty0, repetition penalty1. The ordinary control shares the experimental prefill environment; it is not the ordinary beta launcher. PP/TG are tokens/s using server timing boundaries; direct inference excludes HTTP serialization. All 12 trials including warmups matched exact ordinary emitted token IDs within each fixture; 0 cached tokens. No divergent work averaged. The synthetic fixture reached the 4096 limit, and original long naturally ended at 624 in every mode.

| Mode | PP: 22,014 input / 624 output | TG: 22,014 / 624 | PP: 326 input / 4,096 output | TG: 326 / 4,096 |
|---|---:|---:|---:|---:|
| Ordinary matched control | 3869.70 | 166.10 | 1404.32 | 168.17 |
| Fixed DFlash2 | 3824.58 | 322.09 | 1417.00 | 537.15 |
| Fixed DFlash2 + PF08 | 3881.09 | 321.83 | 1392.33 | 535.75 |

PF08 synthetic: 3582/3612 proposals accepted (99.17%), 516 rounds; 7.94 emitted tokens/round excluding initial anchor. 535.75 tok/s is 3.19x the matched ordinary control and 21.76% above the 440 target. This verifies feasibility of the performance objective for this fixture, not the original five-repeat C3 gate. 537.15 tok/s fixed without PF08 is effectively similar. Long fixture acceptance 63.85%. PF08 long prefill is close to 3,900 tok/s across smoke and sustained probe. The historical 440.23 tok/s / 1577-output and 404.84 tok/s / 7265-output live observations remain separate. No universal speed or cross-engine multiplier.

## Context and service smoke

| Context | Input | Actual output | Ordinary PP / TG | Fixed DFlash2 PP / TG | PF08 PP / TG | PF08 acceptance |
|---:|---:|---:|---:|---:|---:|---:|
| 16K | 168 | 256 | 1105.91 / 170.63 | 889.23 / 552.52 | 904.07 / 559.21 | 100% |
| 16K | 326 | 256 | 1422.38 / 170.50 | 1376.06 / 571.42 | 1345.89 / 573.72 | 100% |
| 32K | 22,014 | 256 | 3871.26 / 165.03 | 3843.50 / 268.91 | 3900.39 / 268.44 | 52.25% |
| 32K | 326 | 256 | 1376.80 / 170.30 | 1385.40 / 572.46 | 1404.26 / 570.89 | 100% |
| 64K | 22,014 | 512 | 3884.96 / 166.16 | 3853.52 / 319.47 | 3900.78 / 318.16 | 62.62% |
| 64K | 326 | 512 | 1472.53 / 170.56 | 1401.84 / 565.32 | 1098.59 / 565.15 | 100% |

| 64K HTTP fixture | Actual output | Ordinary PP / TG | PF08 PP / TG | PF08 acceptance |
|---|---:|---:|---:|---:|
| 22,014 input, original long | 512 | 3845.25 / 165.85 | 3895.48 / 318.01 | 62.62% |
| 326 input, synthetic | 512 | 1455.65 / 170.10 | 1377.41 / 566.73 | 100% |

One measured trial after one warmup per row/mode. 36 direct and 8 HTTP trials (including warmups and ordinary references) passed respective parity checks. Direct checks use emitted IDs; HTTP checks rendered text hash, token count and finish reason. 16K short fixture, 32K original long and 64K original long are not near-capacity tests. The 32K and 64K long decode output lengths differ. Both ordinary and PF08 HTTP API smoke passed cache reuse, session isolation, edited prompt/rewind and SSE checks; EX05 separately exercised cancellation and recovery, stop, UTF-8, reasoning and tools. No extended speculative soak or live candidate proxy switching claimed.

| Context | PF08 minimum sampled free VRAM MiB (benchmark) |
|---|---:|
| 16K | 1476.70 |
| 32K | 1296.61 |
| 64K | 936.42 |

Board-wide 100ms samples, total 16304 MiB; not instantaneous high-water marks. 512 MiB guard and reserve preserved. Sample test minimum free VRAM also remained above the threshold. The 64K sustained probe retained 936.42 MiB sampled free VRAM.

## Sampled evidence and acceptance disposition

Four conditional comparisons at prefixes 41 and 8190, temperatures 0.7 and 1.0, 64 draws each (256 total), zero observed out-of-support tokens. Every reference filtered distribution had **one category**, empirical TV=0 and conservative upper TV=0.19912 above 0.10 tolerance. All four are inconclusive; increasing the sample count on those same degenerate checkpoints does not establish stochastic parity. Future validation needs predeclared nondegenerate checkpoints and sufficient independent samples. Do not relax statistical criteria.

| Gate | Final milestone disposition |
|---|---|
| C1 | Physical provenance recorded; final integration CI/privacy still required at final merge SHA |
| C2 | Exact greedy parity passed on tested fixtures (48 direct trials including warmups across both reports) |
| C3 | Performance feasibility demonstrated, 4096 emitted at 535.75 tok/s; five repeats and sustained HTTP deferred |
| C4 | 256 device-conditional draws, no observed outside support; full nondegenerate equivalence deferred |
| C5 | 16K/32K/64K allocations and tested workloads passed with guards; near-capacity tests deferred |
| C6 | Core API smoke passed; reuse unchanged EX05 evidence; extended lifecycle, soak and candidate proxy switching deferred |
| C7 | Merge only after clean privacy and current CI; no release tag or ordinary beta promotion |

The runner's review_required exit 2 is correct; thresholds and runner verdicts are intentionally unchanged. The 624-token natural EOS is not a correctness failure. No repeated GPU tests are needed for the documentation-only milestone closure. Reopen affected gates for changed engine or deployment behavior; full support requires a separately approved scope and remaining evidence.

## Recommended configuration

Use the explicit [guarded candidate launcher](../../deployment/rx9070/serve-dflash2-candidate.rb), [parameter reference](../EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters) and [deployment guide](../../deployment/rx9070/README.md). Fixed width8, confidence0.35, adaptive off, PF08 on, 64K default; smaller contexts selectable. Benchmark defaults are greedy, reasoning off; agent sampling/reasoning overrides are request-level and do not inherit benchmark speed claims. The full-support acceptance tests remain available in [candidate design](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/DFLASH2-SUPPORT-CANDIDATE.md).

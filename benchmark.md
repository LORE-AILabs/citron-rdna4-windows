# Benchmarks: RX 9070 vs Strata vs original Citron

This page compares **recorded physical measurements**, not predictions. Citron-RDNA4 and Strata ran on the same RX 9070 16 GiB test board; upstream Citron results were published on RX 7900 XTX 24 GiB. All target the Qwen4-35B-A3B family and IQ3_XXS weights, but PLE files, KV quantization, prompt text, context allocations, sampling and speculation differ. This is a practical comparison, **not a matched three-engine speedup claim**.

## 1. Comparison at a glance

Fresh prefill (PP) and emitted decode (TG) are in tokens/s; a dash means no corresponding measurement was recorded. Allocated context is not actual input length.

| Engine / GPU | Mode / workload | Input tokens | Context | PP | TG |
|---|---|---:|---:|---:|---:|
| **Citron-RDNA4 / RX 9070** | Ordinary, 4096 actual output (latest) | 21,808 | 32K | 3,761.1 | 167.154 |
| **Citron-RDNA4 / RX 9070** | Ordinary, near-limit (latest) | 32,480 | 32K | 3,776.2 | 165.606 |
| **Citron-RDNA4 / RX 9070** | Ordinary, near-limit (latest) | 64,960 | 64K | 3,779.0 | 164.348 |
| **Citron-RDNA4 / RX 9070** | Ordinary, batch 32 (latest) | 16,008 | 16K | 920.0 | 167.322 |
| Citron-RDNA4 / RX 9070 | Ordinary, corrected, batch 4096 (historical) | 22,014 | 32K | 3,704.3 | 166.00 |
| **Citron-RDNA4 / RX 9070** | Ordinary, near-limit | 64,794 | 64K | 3,553.0 | 137.01 |
| **Citron-RDNA4 / RX 9070** | Ordinary, near-limit (experimental) | 127,164 | 128K | 3,670.5 | 141.40 |
| **Citron-RDNA4 / RX 9070** | EX05 ordinary experimental-prefill control, 512 output | 22,014 | 64K | 3,866.99 | 165.79 |
| **Citron-RDNA4 / RX 9070** | EX05 fixed DFlash2 + PF08, 512 output (experimental) | 22,014 | 64K | 3,903.05 | 318.12 |
| **Citron-RDNA4 / RX 9070** | DFlash2 + corrected PF08, live agent (experimental) | 21,195 fresh | 64K | 3,680.19 | 275.70 |
| **Citron-RDNA4 / RX 9070** | Candidate PF08, original long / 512 output | 22,014 | 64K | 3,900.78 | 318.16 |
| **Citron-RDNA4 / RX 9070** | Candidate PF08, original long / 624 output | 22,014 | 64K | 3,881.09 | 321.83 |
| **Citron-RDNA4 / RX 9070** | Candidate matched ordinary, synthetic / 4096 output | 326 | 64K | 1,404.32 | 168.17 |
| **Citron-RDNA4 / RX 9070** | Candidate PF08, synthetic / 4096 output | 326 | 64K | 1,392.33 | 535.75 |
| **Citron-RDNA4 / RX 9070** | Candidate PF08, synthetic HTTP / 512 output | 326 | 64K | 1,377.41 | 566.73 |
| **Citron-RDNA4 / RX 9070** | Candidate PF08, synthetic / 256 output | 326 | 16K | 1,345.89 | 573.72 |
| Strata HIP / RX 9070 | INT8 KV + MTP, batch 3, live agent | 21,198 | 128K | 4,653.5 | 107.2 (41 output) |
| Strata HIP / RX 9070 | INT8 KV + MTP, single-slot prefill | 21,198 | 128K | 4,928.5 | — |
| Strata HIP / RX 9070 | Q4_0 KV + MTP, patched configuration | 22,325 fresh | 128K | 4,081.3 | 197.3 (6,441 output) |
| Upstream Citron / RX 7900 XTX | Ordinary, English / Python | 65,024 | 256K | 4,556.2 / 4,554.2 | 180.27 / 176.85 |
| Upstream Citron / RX 7900 XTX | Adaptive DFlash2, English / Python | 65,024 | 256K | 4,558.2 / 4,542.9 | 234.54 / 303.25 |

The four latest ordinary rows are reported medians of three runs (one warmup) from the unchanged engine, 256 emitted for near-limit rows and 4096 for the 21,808-token row; see [local validation report](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/release/FINAL-VALIDATION.md). Raw logs are not public. The historical corrected Citron 22K row is a three-run median with 521 tokens emitted per run, not 4096; the historical 64K and 128K rows are single near-capacity probes with 256 tokens each. The experimental 21K row emitted 40 tokens. Upstream ordinary rows are medians of four runs; DFlash2 rows are single runs, each generating 256 tokens.

**Interpretation:** Strata leads the observed 21–22K prefill measurements. Citron-RDNA4 demonstrates competitive ordinary decode and promising high-acceptance speculative generation on the smaller-memory GPU. The newer Strata Q4_0 baseline is substantially faster than its earlier INT8 decode baseline. Do not claim Citron is universally faster than Strata or the XTX implementation.

## 2. Longer decode observations

| Engine / configuration | Actual output | Decode tok/s | Notes |
|---|---:|---:|---|
| Citron-RDNA4 DFlash2 + PF08 | 1,577 | 440.23 | 85.30% draft acceptance; live segment |
| Citron-RDNA4 DFlash2 + PF08 | 7,265 | 404.84 | 81.33% acceptance; live segment |
| Strata HIP Q4_0 + MTP | 6,441 | 197.3 | 86.38% acceptance; patched run |
| Strata HIP Q4_0 + MTP | 4,164 | 200.5 | Separate peak observed run |
| Strata HIP INT8 + MTP | 4,096 | ~139–140 | 46 input, ~29.25–29.37 s end-to-end |

Citron's 440 and 405 tok/s are real observed segments, **not controlled peak/sustained promises**. MTP acceptance and DFlash2 acceptance measure different proposal processes. Never divide unlike rates and label the quotient an engine speedup.

## 3. RX 9070 memory and correctness

Corrected ordinary, batch 4096, 512 MiB guard, 256 emitted per row.

| Context | Input | Peak VRAM / GTT (MiB) | Sampled VRAM headroom |
|---:|---:|---:|---:|
| 16K | 15,514 | 14,246 / 2,998 | 2,058 MiB |
| 64K | 64,794 | 14,786 / 3,106 | 1,518 MiB |
| 128K (experimental) | 127,164 | 15,508 / 3,250 | 796 MiB |

Board total 16,304 MiB; board-wide peaks sampled every 50 ms, not necessarily simultaneous. Host staging/GTT is intentional; these counters do not prove all payloads physically reside in VRAM. The historical 16K batch differs from the beta 16K batch 32. Guarded 128K DFlash2 rejected an allocation; 256K was not verified.

Selected RDNA4 checks passed: 16,384 exact packed-dot outputs, 656 direct/grid microtest comparisons, 29 accepted-prefix parity cases and 78 PF08 strict executions (45 unique). These are targeted tests, not full model equivalence. CPU reference top-1 agreement was only 21/23 and cross-batch generation differences remain unresolved.

## 4. Controlled Citron optimization results

Same 22,014-token synthetic prompt, 32K allocation, greedy seed 42, 4096 output cap, one warmup and three measured attempts; corrected gfx1201 mapping.

| Physical batch | Median PP | Median TG | Actual output each |
|---:|---:|---:|---:|
| 512 | 3,268.3 | — | Immediate EOS |
| 1024 | 3,309.7 | 168.324 | 4,096 |
| 4096 | 3,704.3 | 166.002 | 521 |

4096 improved prefill by 11.92% against 1024, but output differed; do not claim decode equivalence. PF08's separate fixed-width HTTP fixture (three measured runs, 256 emitted, equal rendered-text hash and 43.90% acceptance) improved short-tail prefill 173.06 to 335.73 tok/s (+93.99%); decode 282.71 to 281.22 tok/s. This is a short-tail workload, not a doubling of long-prompt PP.

### EX05 frozen experimental baseline — 2026-12-14

| Configuration | PP (41 input) | TG (41 input) | PP (22,014 input) | TG (22,014 input) | Peak VRAM MiB |
|---|---:|---:|---:|---:|---:|
| Ordinary control | 451.47 | 170.05 | 3,866.99 | 165.79 | 14,800.45 |
| Fixed DFlash2 | 337.69 | 213.13 | 3,840.94 | 318.52 | 15,367.77 |
| Adaptive DFlash2 | 416.28 | 211.78 | 3,849.50 | 312.27 | 15,366.55 |
| Fixed DFlash2 + PF08 | 616.23 | 219.71 | 3,903.05 | 318.12 | 15,368.81 |

One measured trial after one warmup per workload/configuration; all eight measured runs emitted 512 tokens, finished at the token limit, used zero cached tokens and matched the ordinary rendered-output hash within each fixture. 64K allocation; logical16384/physical4096; pinned model, PLE and Q8 drafter; width8/confidence0.35, wave2/128/64, corrected DeltaNet block verification. Ordinary is the matched experimental-prefill control, not the beta default. Peak VRAM is board-wide sampled at 100 ms; PF08 minimum observed free VRAM 935.19 MiB.

PF08 fixed vs ordinary: 1.92x long decode. PF08 vs fixed without PF08: +82.48% short prefill, +1.62% long prefill; long decode effectively unchanged in this trial. Adaptive increases acceptance (62.62% to 67.12% long) but not speed; retain fixed window. 103/103 strict physical cases; 57 automated passes, zero failures, six inconclusive. No repeatability, universal quality, or direct sampled token-distribution equivalence claim. See [the exact baseline, settings and deferred tests](docs/evidence/2026-12-14-ex05-baseline.md).

### Validated DFlash2 + PF08 candidate — 2026-12-14

Matched direct sustained probe at 64K. All rates tokens/s; one measured trial after warmup, exact emitted IDs, zero cached tokens.

| Mode | PP: 22,014 input / 624 output | TG: 22,014 / 624 | PP: 326 input / 4,096 output | TG: 326 / 4,096 |
|---|---:|---:|---:|---:|
| Ordinary matched control | 3869.70 | 166.10 | 1404.32 | 168.17 |
| Fixed DFlash2 | 3824.58 | 322.09 | 1417.00 | 537.15 |
| Fixed DFlash2 + PF08 | 3881.09 | 321.83 | 1392.33 | 535.75 |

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

The candidate has demonstrated 535.75 tok/s over 4096 tokens (99.17% acceptance, 3.19x the matched ordinary 168.17), with 566.73 tok/s HTTP smoke and 573.72 tok/s short direct smoke. The 22,014-token fixture naturally stopped at 624 in the longer run. 32K and 64K smoke use different output lengths, not a matched context-scaling test. Prior 103 strict cases, 48 direct and 8 HTTP trials including references/warmups, and both core API smokes passed; minimum PF08 sampled free VRAM 936.42 MiB at 64K. Five-run repeatability and sustained HTTP are not established. The 256 conditional sampled draws had single-category target distributions and are inconclusive. [Complete evidence and limitations](docs/evidence/2026-12-14-dflash2-candidate.md).

## 5. Sources and test conditions

- Citron-RDNA4: [physical measurement report](docs/evidence/2026-12-13-local.md), [compact logs and rows](docs/evidence/2026-12-13-logs/), [Dec 14 engineering ledger](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/STATUS.md), [PF08 parity](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/PF08-CORRECTNESS.md). Ubuntu 26.04, Mesa RADV 26.2.4, Vulkan 1.4.354; [exact tested GGUF pair](docs/GUIDE.md#tested-model-setup). The historical runs predate the sanitized public snapshot; the latest ordinary observations are from the subsequent local acceptance run, not a new kernel implementation.
- Strata RX 9070: anonymized maintainer-reported physical benchmark summaries from Dec 8–12, 2026; raw operator logs are not distributed. [Configuration and comparability details](docs/VALIDATION.md#benchmark-comparison-methodology). These are separate observations, not new reruns of Strata by this project.
- Original Citron XTX: [upstream base README at 1dae5ce5](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/README.md) and [pinned upstream benchmark](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/benchmark.md), measurements at 96819db. The full upstream analysis remains at that immutable public revision rather than duplicating RDNA3-only instructions here.

## 6. Reproduce and improve this comparison

Use the [validation guide](docs/VALIDATION.md#physical-validation-and-reproduction) for the ordinary beta matrix and [comparison protocol](docs/VALIDATION.md#benchmark-comparison-methodology) for a matched Citron/Strata/XTX benchmark. Report identical model/table identity or differences, exact token IDs, cache state, actual outputs, timing boundary, seed, draft acceptance, peak memory and quality outcome. A matched three-engine dataset is still pending. Do not treat passing CI as GPU evidence.

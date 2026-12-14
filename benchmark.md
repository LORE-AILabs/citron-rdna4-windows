# Benchmarks: RX 9070 vs Strata vs original Citron

This page compares **historical physical measurements**, not predictions. Citron-RDNA4 and Strata ran on the same RX 9070 16 GiB test board; upstream Citron results were published on RX 7900 XTX 24 GiB. All target the Qwen4-35B-A3B family and IQ3_XXS weights, but PLE files, KV quantization, prompt text, context allocations, sampling and speculation differ. This is a practical comparison, **not a matched three-engine speedup claim**.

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
| **Citron-RDNA4 / RX 9070** | DFlash2 + corrected PF08, live agent (experimental) | 21,195 fresh | 64K | 3,680.19 | 275.70 |
| Strata HIP / RX 9070 | INT8 KV + MTP, batch 3, live agent | 21,198 | 128K | 4,653.5 | 107.2 (41 output) |
| Strata HIP / RX 9070 | INT8 KV + MTP, single-slot prefill | 21,198 | 128K | 4,928.5 | — |
| Strata HIP / RX 9070 | Q4_0 KV + MTP, patched configuration | 22,325 fresh | 128K | 4,081.3 | 197.3 (6,441 output) |
| Upstream Citron / RX 7900 XTX | Ordinary, English / Python | 65,024 | 256K | 4,556.2 / 4,554.2 | 180.27 / 176.85 |
| Upstream Citron / RX 7900 XTX | Adaptive DFlash2, English / Python | 65,024 | 256K | 4,558.2 / 4,542.9 | 234.54 / 303.25 |

The four latest ordinary rows are reported medians of three runs (one warmup) from the unchanged engine, 256 emitted for near-limit rows and 4096 for the 21,808-token row; see [local validation report](docs/release/FINAL-VALIDATION.md). Raw logs are not public. The historical corrected Citron 22K row is a three-run median with 521 tokens emitted per run, not 4096; the historical 64K and 128K rows are single near-capacity probes with 256 tokens each. The experimental 21K row emitted 40 tokens. Upstream ordinary rows are medians of four runs; DFlash2 rows are single runs, each generating 256 tokens.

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

## 5. Sources and test conditions

- Citron-RDNA4: [physical measurement report](docs/rx9070/results/2026-12-13-local.md), [compact logs and rows](docs/rx9070/results/2026-12-13-logs/), [Dec 14 engineering ledger](docs/rx9070/STATUS.md), [PF08 parity](docs/rx9070/PF08-CORRECTNESS.md). Ubuntu 26.04, Mesa RADV 26.2.4, Vulkan 1.4.354; [exact tested GGUF pair](docs/rx9070/MODEL-SETUP.md). The historical runs predate the sanitized public snapshot; the latest ordinary observations are from the subsequent local acceptance run, not a new kernel implementation.
- Strata RX 9070: anonymized maintainer-reported physical benchmark summaries from Dec 8–12, 2026; raw operator logs are not distributed. [Configuration and comparability details](docs/rx9070/COMPARISON-METHOD.md). These are separate observations, not new reruns of Strata by this project.
- Original Citron XTX: [upstream base README at 1dae5ce5](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/README.md) and [pinned upstream benchmark](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/benchmark.md), measurements at 96819db. The full upstream analysis remains at that immutable public revision rather than duplicating RDNA3-only instructions here.

## 6. Reproduce and improve this comparison

Use the [validation guide](docs/rx9070/VALIDATION.md) for the ordinary beta matrix and [comparison protocol](docs/rx9070/COMPARISON-METHOD.md) for a matched Citron/Strata/XTX benchmark. Report identical model/table identity or differences, exact token IDs, cache state, actual outputs, timing boundary, seed, draft acceptance, peak memory and quality outcome. A matched three-engine dataset is still pending. Do not treat passing CI as GPU evidence.

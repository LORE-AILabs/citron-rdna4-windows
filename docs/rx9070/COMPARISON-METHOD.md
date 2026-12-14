# Benchmark comparison methodology

The [latest matched Citron candidate results](results/2026-12-14-dflash2-candidate.md) include 535.75 tok/s synthetic sustained and 318.16 tok/s long-fixture decode. They do not establish matched cross-engine speedups; retain this comparison protocol.

## Historical Strata reference on RX 9070

Anonymized maintainer-reported measurements from Dec 8–12, 2026. These are physical observations on the same RX 9070 class and test board as Citron, not a new controlled comparison. Raw logs and local identities are not included. Strata uses HIP, a prepared target/PLE representation, and native MTP; Citron uses Vulkan GGUF and DFlash2. Both are Qwen4-35B-A3B GSQ-RCO IQ3_XXS-family configurations, not guaranteed byte-identical effective weights.

| Parameter | Earlier Strata INT8 | Newer Strata Q4_0 |
|---|---|---|
| Engine | Q4 Lite HIP 0.1.76 | Q4 Lite HIP 0.1.78 / patched |
| Allocated context | 131072 | 131072 |
| KV | int8 | q4_0 |
| Resident KV | 24576 (batch-3 configuration) | 16384 |
| Physical prefill | Automatic historical configuration | 16384 |
| Server batch | 3 for recorded 4653.5 PP | 1 |
| MTP / spec | 4 | 5 |
| Suffix draft / lookup max / chain | 8 / 32 / 5 | 5 / 16 / 5 |
| Spec min p / lookup chain min | 0.5 / 3 | 0.5 / 3 |
| VRAM reserve | 348 MiB | 348 MiB |
| PLE | Historical prepared checkpoint | mmap |
| Expert residency | 8871 slots reported in batch-3 run | 10240/10240 |
| Physical measured fresh PP | 21,198 tokens: 4653.5 tok/s (batch 3); separate single-slot 4928.5 | 22,325 tokens: 4081.3 tok/s |
| Physical measured TG | 41 tokens at 107.2; separate long segment 22,436 at 139.6 | 6,441 at 197.3; 4930/5707 proposals accepted (86.38%) |

Separate observations: earlier 46-input/4096-output HTTP benchmark ~139–140 tok/s end-to-end; Q4_0 peak segment 4164 tokens in 20.765 s (~200.5 tok/s). These are not matched to the Citron live segments. The older INT8 baseline must not be used alone to represent tuned Strata.

The upstream XTX reference comes from [original base revision](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/benchmark.md), measurement revision 96819db, 65,024 fresh input, 256 generated, 256K allocated context, greedy, batch4096, adaptive width-8 Q8_0 DFlash2 in draft mode. XTX has 24 GiB; the upstream DFlash2 report lists peak 17.06 GiB. That allocation is beyond the nominal 16 GiB RX 9070 capacity. Do not transfer XTX capacity assumptions.

## Matched comparison plan

A new matched three-engine run is outstanding. First compare Citron and Strata on RX 9070 using only one resident engine at a time. Repeat on XTX if available; otherwise use published XTX context separately. Record exact source/build, backend, GPU, driver, target and PLE hashes or explicit pack differences, KV precision, context allocation, resident KV and headroom. Use an identical frozen synthetic prompt, tokenizer, preformatted token IDs and generation constraints where supported. If packing changes or token sequences cannot be matched, label the comparison observational.

| Fixture | Context | Output target | Purpose |
|---|---:|---:|---|
| Short deterministic | 16K | 256 | Stable token and reference correctness |
| Short throughput | 16K | 4096 | Sustained decode |
| 20–24K synthetic | 32K | 4096 | Fresh prefill and decode |
| 65,024-token English/Python | 64K | 256 | Same upstream fixture with common fitting context |
| Fixed cached append | 64K | 256 | Reuse, rewind, state parity |

Original XTX used 256K for its headline; 64K allocation changes memory/schedule behavior. Publish common-context runs separately from original headline rates. A 65,024-input fixture plus 256 generated fits 65,536 only if the actual tokenizer count and all template tokens are included. Do not force 128K or 256K speculative execution past memory guard.

For each mode: one warmup, at least three measured repetitions, alternating engine order, cold/warm file cache and session cache reported separately. Fix temperature, seed, penalties, output cap and reasoning setting. For different speculative methods measure actual emitted tokens/seconds, accepted/proposed, time-to-first-token and correctness; acceptance ratios alone are not equivalent. Record early EOS as an incomplete test, do not hide it. Report medians and ranges. Include board-wide VRAM/GTT, RSS and memory sampling interval. Treat CPU-reference logits, exact stable fixtures, cache parity and sampled distribution tests as separate quality criteria.

Citron PP is full prompt-evaluation time; TG excludes the first emitted token. Strata prefill, engine decode and HTTP end-to-end timings may use different boundaries. Preserve those labels. Use [validation guide](VALIDATION.md) and [benchmark](../../benchmark.md). Do not publish raw personal prompts, paths, or identifiers.

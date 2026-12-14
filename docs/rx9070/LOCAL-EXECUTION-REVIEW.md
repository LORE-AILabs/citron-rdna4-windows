# Independent local-execution review — 2026-12-13

Reviewed immutable revision: 96bcbb5 (historical internal revision). Previous handover: 0da771e. Scope: all five local commits, 40 changed files, shader/compute diff, deployment files, 82 archived benchmark records, summarized logs and upstream source/commit history. This is a read-only evidence review, not an independent physical GPU rerun.

## Executive disposition

The engine still executes DFlash2; it has not stopped generating. The original 294.57 tok/s run was a functional smoke test, not verification parity. The local agent correctly withheld DFlash2 deployment presets after uncovering an existing RX 9070 verifier discrepancy. Ordinary inference is a conditional candidate, not a production-quality sign-off. Mandatory final delivery is correct speculative inference at 128K and 256K on the existing RX 9070, with active KV residency/streaming where required. Preserve current ordinary launch profiles and do not merge as fully validated yet.

| Local commit | Contribution |
|---|---|
| 13ac5ad | Diagnostic input error handling |
| e8da13d | Correct gfx1201 cooperative matrix fragment coordinates |
| 84bf1cc | Local evidence and guarded ordinary deployment |
| 211ebe4 | Independent review dispositions |
| 96bcbb5 | Compact evidence archive and collector |

## Verified local evidence (reported by local agent)

Read [full local report](results/2026-12-13-local.md) and [archived evidence](results/2026-12-13-logs/). Build/diagnostics succeeded; 42 Ruby tests / 288 assertions, C policy 27 assertions under GCC and Clang sanitizers, no reported Clang analyzer diagnostics for compute.c/policy. 108 shaders rebuilt, 195 SPIR-V artifacts checked plus 20 changed variants. API JSON/SSE, cache/session isolation, cancellation recovery and four ordinary llama-swap profiles passed. These tests do not imply end-to-end model numerical parity.

Environment: RX 9070 RADV gfx1201 (local device enumeration omitted), 16,304 MiB board VRAM, Ubuntu 26.04 / Mesa 26.2.4. Re-enumerate locally. Target GSQ-RCO IQ3_XXS; reuse existing UD-Q4_K_XL shard 2 containing IQ4_NL PLE [128,160003584], required rows 160003086; DFlash2 Q8_0 with BF16 selector tables. Hashes pinned in local report. No new model download required for structural compatibility; quality equivalence to Q8_0 PLE unproven.

### Corrected-build throughput

22,014-token synthetic prompt, 32K capacity, one warmup and three measured repeats, seed 42, greedy, host staging and 512 MiB heap guard:

| Batch | Prefill median t/s | Decode median t/s | Actual output |
|---:|---:|---:|---:|
| 512 | 3268.3 | unavailable | 0 (EOS immediately) |
| 1024 | 3309.7 | 168.324 | 4096 |
| 4096 | 3704.3 | 166.002 | 521 |

4096 prefill is 11.9% faster than 1024 on this fixture; output lengths differ, so not a controlled end-to-end comparison. A separate non-conflicting oracle returned SKY-7 at all three batch sizes. Do not infer batch 512 is universally broken or that 4096 is quality-equivalent.

| Capacity | Actual prompt | Prefill / decode t/s | Peak VRAM / GTT MiB |
|---:|---:|---:|---:|
| 16K | 15514 | 3713.4 / 145.700 | 14246 / 2998 |
| 64K | 64794 | 3553.0 / 137.012 | 14786 / 3106 |
| 128K | 127164 | 3670.5 / 141.402 | 15508 / 3250 |

Single near-capacity ordinary runs, 256 outputs each; 128K sampled headroom 796 MiB, not a soak test. Short corrected 16K sample: ordinary 133.686 t/s vs DFlash2 171.74 t/s, 256 outputs each, different greedy continuation. Earlier 294.57 t/s (876 outputs, 326 input) and Strata ~139.5 decode / 4768 prefill are historical unmatched workloads. No post-fix equivalent 295 t/s measurement. Pre-fix wide-path results are not release performance.

### Memory fit

23-token prompt/128 outputs, guarded host staging, allocated capacity screen (not actual full prompt use):

| Capacity | Ordinary VRAM/GTT MiB | DFlash2 width 8 VRAM/GTT MiB |
|---:|---:|---:|
| 16K | 14454 / 5920 | 14935 / 5639 |
| 32K | 14640 / 5994 | 15120 / 5713 |
| 64K | 15010 / 6142 | 15491 / 5861 |
| 128K | 15750 / 6438 | 15515 / 6157 at rejection |

128K draft guard rejected 434625984-byte allocation against 827080704 available minus 536870912 reserve. Unguarded short screen completed but only 73 MiB sampled headroom. Host staging is intentional temporary GTT, not active KV streaming. Board-wide 50 ms peaks are not proof of steady-state residency; use per-process fdinfo, allocation traces, transfer counters and timing. Preserve guard and no silent migration/quality downgrade.

## RDNA4 fragment correction

gfx11 accumulator row = 2*e + lane/16; RADV gfx1201 wave32 row = e + 8*(lane/16); column = lane%16. FP16 A/B inner fragments split at 8 on gfx1201 instead of duplicated 16-element operands. Shared qwen4_fragments.glsl and specialization constant 4 preserve gfx11 defaults. The isolated probe and corrected tests support this layout on tested driver only, not arbitrary Vulkan implementations.

Integer IQ4_XS 16384 exact outputs, seven backbone cases worst L2 0.000425, eleven scalar projection formats, Q8 mixer byte exact; split/fused sparse matrix 36864 outputs max error 9.22e-5 (limit .002); pooled indexer max 3.81e-6 (limit .0002). Non-cooperative tiled score discrepancy max abs 9.54e-7, no causal-tail writes; investigate whether expected rounding, do not label proven bug solely from bitwise mismatch.

Review concern: specialization selected by device class rather than RADV identity/probed layout. Check supported driver and subgroup operations/actual layout; reject unsupported layout or use proven fallback. Preserve gfx11 behavior; physical XTX regression not available.

## DFlash2 provenance: upstream versus fork

- Original upstream base [1dae5ce5](https://github.com/kazuho/citron/commit/1dae5ce55c21ef3165d47774005605222fc0f6f6), initial RX 9070 947a2c8 (historical internal revision), local corrected e8da13d.
- Compare base to 947a2c8: only native compute.c, Rakefile, CLI help, C classification test and documentation changed; no speculative algorithm/shader changes. Exact Git blobs matched upstream for dflash2.rb (3bd2462a41c15d21508cfadfec0068ac3758b04e), qwen4_verifier.rb (62eee3f22150ff6920866a91a395b5af34ba9ad1), qwen4.rb (b14aeedeb2642d50bd402839ee16414a8f45f627) and diagnostics/bench-qwen4-verifier (509b60ad66ea7af4a7c3c4c58648fc3325a777ee).
- Upstream [benchmark.md at 96819db](https://github.com/kazuho/citron/blob/96819db/benchmark.md) reports 29 accepted-prefix cases matching sequential decoding and same-width ordinary/DFlash2 output parity on RX 7900 XTX. [96819db](https://github.com/kazuho/citron/commit/96819db052e2dc431ab32b057729adc74257870c) reports both README prompts byte-identical at 4096 prefill; ~17.06 GiB peak at 256K context, on 24 GiB GPU. [e88b0a8](https://github.com/kazuho/citron/commit/e88b0a806635e5aba894e0459057fcaeeaa2964b) recomputes recurrent state at commit; [cb53aa8](https://github.com/kazuho/citron/commit/cb53aa823b65aabc60f2253adcf3635b3c602b0b) optimizes verification reductions; reported outputs unchanged. Upstream also documents historical batch-dependent differences and fixes; its successful fixtures do not establish universal correctness.
- At review, upstream issues list contained PR #1 (compatibility) and issue #2 (7900 XT support); no matching report of our verifier failure. Absence of a report is not proof of absence.
- Local fresh rollback build 947a2c8 reproduces exactly "wrong block logits at width 2, keep 1"; ordinary and draft each match their respective current-mode output on the short rollback fixture. Both builds diverge across modes. Thus the issue predates recent memory/server/WMMA patches, not necessarily the RX 9070 port itself.
- Leading hypothesis: RDNA4/RADV-specific numerical or kernel assumptions, including initial feature selection. Other possibilities: upstream workload-dependent bug, different PLE quant, floating arithmetic/compiler differences. Root cause not yet isolated. No identical physical RX 7900 XTX test; do not claim confirmed architecture-only defect.

### Correctness observations and approach

50-case replay: 46/50 next-token full-vocabulary vectors not bit-exact, max abs 7.496 / RMS 1.251, one speculative-row top-ID mismatch, next-token top-ID after commit 50/50. Greedy width 2/4/8 differ from ordinary; first differing token at index 51, scalar 1892 versus draft 318, scalar margin 0.0666. The strict verifier failure occurs before commit for that case: investigate candidate logits first, not only rollback. A scratch-only Delta input expression change did not change the replay and was discarded.

CPU reference 21/23 top-1, relative L2 0.0279–0.5602, min top-20 overlap 9. CPU and GPU arithmetic/quantization can differ; not proof of a particular kernel defect. Reconcile exact model/shard bytes, KV layout, token history, precision and reference semantics before attributing differences. Use the existing IQ4_NL PLE first; no forced Q8_0 download. Preserve strict diagnostic; supplement it with documented numerical error/margin/state checks and sampled distribution tests, never relax thresholds simply to pass.

Pin baseline and reproduce fixed token sequences, dump first divergent tensor per layer/op, compare scalar split/fused, block widths 1–8, prefill batches 32/512/1024/4096 and tails. Investigate recurrent/delta reductions, actual subgroup size and shuffle/cluster semantics, expert accumulation, sparse selection and attention, barriers/aliasing (including CITRON_JOIN_ALL control), PLE and head. Treat these as suspects, not findings. Add permanent fragment probe, 50-case replay, reference capture and non-conflicting oracle fixtures. Test zero/full/partial accept, deferred commit, next-token logits and state/rollback independently. Use matched XTX control if accessible, otherwise preserve explicit hardware gap.

## Review findings / next disposition

| ID | Priority | Finding | Status |
|---|---|---|---|
| R01 | P0 | Multi-row candidate logits diverge | Open |
| R02 | P0 | CPU reference mismatch | Investigate |
| R03 | P0 | Batch-dependent EOS/continuation | Investigate |
| R04 | P1 | gfx1201 fragment addressing | Fixed e8da13d |
| R05 | P0 | 128K DFlash2 guarded fit; 256K not tested | Mandatory capacity remediation |
| R06 | P1 | Non-cooperative score non-bit-exact | Investigate |
| R07 | P1 | Matched Strata comparison | Pending |
| R08 | P1 | Extended stability | Pending |
| R09 | P1 | Driver-specific fragment contract | Pending |
| R10 | P2 | XTX physical regression | Hardware unavailable |
| R11 | P2 | Conflicting historical/current status | Reconciled by this documentation update |
| R12 | P1 | Scratch probes not committed as repeatable tests | Pending |

Corrected 20480-token profile: backbone WMMA 962.207 ms, routed WMMA 881.881, delta 689.099, HC WMMA 535.823, sparse gated 400.807. Top three 2533.187 ms are the primary performance targets after numerical correction. A hypothetical 25% reduction saves ~633 ms on that profile, not a measured end-to-end gain. Investigate occupancy/registers/LDS and reuse, not speculative rewrites. Preserve 128K ordinary, target 250–300+ speculative t/s and 4500–5000+ prefill only after correctness, with matched input/output and measured memory.

See [KV streaming design](KV-STREAMING-DESIGN.md) and [active consolidated handover](CONSOLIDATED-HANDOVER.md). No engine code or hardware tests changed by this review.

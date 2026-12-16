# RDNA4 Native ModelPack and Decode Acceleration — Research Context

Date: 2026-12-16. Branch: research/rdna4-native-modelpack. Status: MP00 research completed through the MP00-G decision (retain L0 compact layout; freeze L2 SoA; do not proceed to MP01). The isolated MP00-F prototype is numerically correct within tested scope but showed no performance advantage; see [MP00-F validation and disposition](results/2026-12-16-mp00-f-validation.md). No production layout enablement or release claim.

## Mission and constraints

Optimize committed text-generation throughput, prefill and speculative verification on RX 9070 gfx1201 (16 GiB), using Qwen4-35B-A3B GSQ-RCO IQ3_XXS and existing Citron DFlash2. Preserve original model semantics, ordinary inference fallback, memory guards, API behavior and existing beta gates. Keep GGUF canonical. Follow AGENTS.md: KISS, YAGNI, DRY, Pareto, correctness first, reproducible evidence, no private prompts or weights in Git. This branch does not authorize engine changes on main. Existing release EX01–EX10 identifiers are reserved; use MP00–MP06 below.

Historical user-reported Strata observations: ~4768 tok/s prefill, ~135–150 tok/s ordinary decode and 197.3 tok/s in one MTP run. These are not matched Citron baselines. Existing Citron release exploration ledger reports EX05 535.75 tok/s matched sustained synthetic probe; do not equate it with ordinary or general production throughput. EX06 long-context acceptance is separate. Read docs/release/BETA-SCOPE-AND-EXPLORATION.md and current status/results before experiments.

## Why model compilation

Basalt illustrates hardware/model co-design on NVIDIA Blackwell: packaging and specialized weight representations rather than generic kernels alone. For RDNA4 distinguish (1) container, (2) numerical quantization and (3) physical kernel-specific layout. Lossless repacking moves deterministic bit rearrangement, alignment and scale placement out of the hot path, but is not requantization. No assumption that new file extension or WMMA alone improves decode. Preserve IQ3 codebook indices, signs, scales, rotations and mixed tensor metadata; a direct IQ3-to-INT4 conversion is not generally lossless. Native INT4 activation quantization can change outputs. Validate rotation conventions explicitly.

| Candidate | Role | Tradeoff |
|---|---|---|
| GGUF IQ3_XXS / GSQ-RCO | Canonical compressed source | Generic layout; reconstruction costs |
| Q4_0 / Q8_0 | Initial straightforward packing controls | Native integer dot/matrix paths need compatible scales/activations |
| IQ4_NL / Q4_K | Later codebook/block-aware packing | More complex reconstruction |
| MXFP4 / FP8 | Optional separate quantization research | Capacity and quality risk |
| RDNA4 persistent sidecar | Preferred first deliverable | Requires versioned kernel layout and fallback |
| New container/custom GGUF type | Deferred | Ecosystem fragmentation and maintenance |

35B theoretical weight-only sizes (decimal GB): 3 bpw 13.125; 3.5 bpw 15.3125; 4 bpw 17.5; MXFP4 4.25 bpw 18.59375. 16 GiB = 17.18 GB nominal, less usable allocation. Actual mixed tensors, scales, PLE, draft, KV/state and workspace must be measured. Do not expand whole IQ3 model into INT4/INT8.

## Decode bottlenecks and cost model

Ordinary single-token inference frequently bandwidth/latency limited; prefill and small-M speculative verification can exploit matrix compute. Measure repeated active-weight traffic, codebook unpack/rotation, expert routing and residency, dispatch/synchronization, recurrent state rollback, KV attention, output head and sampling. RX 9070 nominal bandwidth 640 GB/s; simplistic 3B active parameters at 3.5 bpw implies 1.3125 GB weight traffic per pass before cache effects and other data. This is a bound model, not a speed prediction. Measure actual DRAM and PCIe traffic.

Speculation throughput = 1000 * committed tokens / (draft_ms + verify_ms + commit_ms + other_ms). Example four tokens/10 ms = 400 tok/s. Acceptance alone is insufficient. MoE verification may activate more distinct experts than ordinary decode; group routed tokens by expert to reuse weights without changing required routing, combine in correct order, preserve state. Adaptive controller uses acceptance history, measured verification cost, estimated expert overlap/residency and attention cost. Actual target routing is unavailable before execution; estimates must not substitute for true routing. Confidence-only baseline and ordinary fallback required. Compare n-gram lookup only as separate optional low-cost drafting path. Preserve correct greedy and sampled verification distributions; no pruning experts or approximate acceptance under lossless label.

## Reference landscape and decision

These are leads from prior discussion, not a fresh source-level audit. Pin exact commits, confirm current features, model family/quant compatibility, dependencies and licenses before reuse. Project-reported kernel/throughput numbers are not matched benchmarks.

| Project | Investigate | Decision |
|---|---|---|
| Radiance / libr4d | gfx1201 preshuffling, compressed MXFP4/FP8 execution, small-M GEMM/GEMV, fusion, DFlash2 paths | First hardware execution reference, not wholesale runtime fork |
| RDNA-FAST / ROCmFPX | AMD-oriented GGUF tensor types, repack cache, expert streaming | Format reference; prior discussion suggests RDNA3-origin tiles on RDNA4, verify current implementation |
| RDNA4 AMD Infer | IQ3_XXS/IQ2, rotation handling, decode and speculative kernels | First low-bit kernel reference; validate exact GSQ-RCO semantics |
| Strata | Expert packs, mmap and placement, GSQ-RCO | Expert layout reference, future reuse |
| llama.cpp-RDNA4-FP | Q4_0_ROCMI4, native integer WMMA | Controlled INT4 experiment, not lossless W4A4 claim |
| AMD Quark / FlyDSL | Hardware-aware quantization and kernel layout generation | Later research |

Earlier discussion reported Q4_0_ROCMI4 prefill 25049 to 29588 tok/s on R9700 1B dense; Radiance-related kernel gains ~1.09–1.51x single-token GEMV; AMD Infer reported Inkling IQ3 ordinary 102 and speculative 221 tok/s on 9070 XT. Treat these as unverified leads with different models/hardware/workloads, not acceptance evidence.

Decision: retain Citron; prefer Radiance execution concepts plus AMD Infer IQ3 techniques and RDNA-FAST storage concepts. Do not fork complete Radiance or RDNA-FAST initially. Reconsider RDNA-FAST fork only if portable AMD format becomes primary mission; reconsider Radiance runtime only if matched tests justify migration. First inspect existing Citron packing to avoid duplicating work. Citron supported beta uses Linux RADV; HIP/libr4d is a distinct experimental backend or layout reference, not a drop-in replacement. Evaluate RADV-compatible implementations first and compare HIP only with explicit dependency and backend gates.

## Proposed architecture

```mermaid
flowchart TD
  A[Canonical GGUF and model metadata] --> B[Offline lossless layout compiler]
  B --> C[Versioned compressed sidecar]
  C --> D[Single-token GEMV]
  C --> E[Small-M expert-grouped verification]
  F[DFlash2 adaptive controller] --> E
  D --> G[State commit and sampling]
  E --> G
  G --> F
  G --> H[Committed text]
```

Keep one compressed payload where possible; do not duplicate entire model in VRAM for distinct kernels. Sidecar manifest: source shard hashes, tensor names/shapes/types, rotation metadata, offsets/alignment, byte lengths, checksums, packing version, target gfx, backend/kernel ABI and compatibility. Validate bounds, integer overflow, corruption, unknown versions, partial writes; atomic publication and safe fallback to GGUF. Host mmap and expert placement only if beneficial. No new external dependency unless justified. Shared native library/ABI for Strata only after Citron benefit is proven.

## Work packages and acceptance

| ID | Work | Evidence |
|---|---|---|
| MP00 | Pin sources, audit licenses and current Citron paths; profile ordinary and DFlash2 at matched context | Bottleneck ledger with timings and bytes/committed token |
| MP01 | Prototype lossless IQ3 and Q4 layout; compare existing layout; inverse conversion | Exact original bytes after round trip; no quantization changes |
| MP02 | Specialized compressed GEMV and small-M kernels; fuse unpack/scale/rotation where correct | Scalar/reference parity, benchmark M=1,2,4,8,16 and real tensor shapes |
| MP03 | Expert-grouped verification and cost-adaptive draft policy | Correct routing/state, reduced verify cost, greedy and sampled validation |
| MP04 | Persistent cache, memory placement, GPU-resident state/sampling and dispatch fusion where profiling justifies | Corruption/fallback tests, no VRAM or lifecycle regressions |
| MP05 | Long-context and concurrent throughput exploration | 16/32/64K controls, 128/256K experimental, repeated HTTP and cancellation/recovery |
| MP06 | Optional INT4/INT8/FP8 requantization and shared cross-engine ABI | Separate quality calibration and matched performance gates |

Prior discussion proposed +25% prefill and verification throughput, +30% parallel throughput, +10% ordinary decode; <=1% weight expansion and zero extra quantization error from repacking. These are aspirational targets, not evidence or mandatory release gates. Rebaseline first; report absolute and relative changes, p50/p95, variability, peak VRAM/host RAM and failures. Reject regressions in existing supported correctness. Any 250/350/500 tok/s exploratory target must be reconciled with EX05's already reported synthetic result; do not use as universal target.

Benchmark controls: immutable source/dependencies, exact model/draft/PLE hashes, backend/driver, physical batch, prompt and token IDs, context/position, sampling/seed, expert placement, cache warm/cold, identical generation count and workload. Record ordinary vs speculative, single vs aggregate throughput separately. Measure draft/verify/commit latency, unique experts per block, expert reuse, acceptance and committed tokens/cycle, DRAM/PCIe traffic, kernel count, occupancy and stalls, KV/state traffic, TTFT, prefill and decode. GPU runs serialized on single RX 9070; repeated matched trials. Test pack round-trip, corrupted/truncated files, boundary shapes, codebook/rotation fidelity, per-kernel outputs and end-to-end logits/greedy fixtures, sampled equivalence, rollback, stop/UTF8/tool handling. Repacking bit-exact bytes does not guarantee bit-identical floating-point accumulation. Do not weaken existing parity or memory guards.

## Sources for follow-up

- Basalt: https://github.com/jesdga95/basalt/blob/main/docs/model-file.md
- AMD matrix cores: https://gpuopen.com/learn/using_matrix_core_amd_rdna4/
- WMMA: https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-1/ and https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-2/
- Radiance: https://codeberg.org/StillDeadcode/radiance
- Radiance format lead: https://github.com/elestril/radiance/blob/main/spec.md
- RDNA-FAST: https://github.com/serrynaimo/RDNA-FAST
- AMD Infer: https://github.com/SaloQT/rdna4-amd-infer
- INT4: https://github.com/OwNhj/llama.cpp-RDNA4-FP
- Strata: https://github.com/BlockYugaLabs/Strata/blob/main/docs/AMD_HIP.md
- Strata MXFP4 lead: https://github.com/dardeaw/strata-mxfp4-rdna

## Status and handover (2026-12-16)

MP00-A–D static study, MP00-E design, and the isolated MP00-F prototype/harness are complete. MP00-G retains the existing L0 compact layout and freezes L2 SoA; MP01 production integration is not justified by current evidence. Host tests, full build, SPIR-V validation/guards, main-shader binary equivalence, isolated GPU parity and a short configured-256K launcher smoke passed; warm projection performance regressed in 23/24 paired comparisons and even best-config L2 lost to best-config L0 on both full expert shapes. Evidence and limits are in [MP00-F validation and disposition](results/2026-12-16-mp00-f-validation.md).

If research resumes, prioritize existing L0 hot-path profiling, shared reconstruction, expert-route profiling, DFlash2 verification efficiency and IQ3_S analysis; if revisiting SoA, use a cache-evicted multi-expert benchmark rather than repeating the 392 KiB projection test. Keep engine defaults, guards and the focused beta contract unchanged. No production SoA wiring, new container, requantization or backend rewrite is authorized by this result. Do not publish or tag based on this research.

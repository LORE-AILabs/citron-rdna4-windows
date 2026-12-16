# MP00-A–D — Native RDNA4 compressed execution and layout study

Date: 2026-12-16. Target: RX 9070 gfx1201, 16 GiB, Qwen4-35B-A3B GSQ-RCO IQ3_XXS. Audited tree: 59b7eb155021a74da4b3d61a2bcc3e9d1eef4447; engine parent d27d2aefbbf9e2d382a61e6e23c3c4c38b4da86c. Targeted static study, not physical validation. This document supersedes preliminary layout recommendations in RDNA4-NATIVE-MODELPACK-RESEARCH.md. Preserve ordinary beta, EX05/EX06 gates, original GGUF, PLE and draft. No external code copied.

## Decision

Use AMD Infer's FLUTE-style zero-expansion IQ3_XXS SoA as first experimental layout reference; Radiance as second reference for hardware-native kernel design; RDNA-FAST as third reference for format contracts. Do not fork complete engines, requantize the model, or assume existing Citron compact packing is optimal. Retain current RADV as control, compare isolated HIP microbenchmarks independently. New experimental paths need not support RDNA3.

## MP00-A: Citron source inventory

| Path | Observation | Consequence |
|---|---|---|
| src/compact.c:1–121 | 1024-weight tiles, one 32-bit plane word per lane, same bytes as GGUF, four consecutive superblocks | Consecutive blocks not necessarily four output rows at same K; derive indexing |
| lib/citron/weights.rb:33–62 | Chunked load, compact_tiles, BF16 planes, raw or FP16 expansion | Separate physical layout tag from numerical type |
| lib/citron/weights.rb:69–97 | MappedRows PLE gather | Profile separately, preserve |
| lib/citron/graph.rb:139,286–332 | Layout chosen by type; alignment checks | New ABI and shader specialization needed |
| lib/citron/qwen4.rb:10–18,60,134–171 | IQ/K/Q8 tiles; Q2_K/Q3_K/IQ1 raw; IQ WMMA expert formats for batch >=4096 | Audit actual tensor/dispatch census |
| shaders/compact_dot.glsl, tile_dot.glsl | IQ grid, signs, scales, compressed dot | Measure reconstruction and loads |
| shaders/qwen4_ffn_reuse_gate.comp:6–58 | 512 threads, 16 waves, per-expert slot mask, gate/up reuse, Q8 epilogue | Existing reuse; sweep group size only under matched controls |
| lib/citron/qwen4.rb:242–253,685–725,905–956 | Expert grouping, padding and specialized verification | Instrument rather than duplicate |
| shaders/qwen4_routed_wmma.comp | 128 threads, FP16 cooperative matrices, FP32 accumulator, K64/K32, optional streamed grid | Profile register, LDS and barrier cost |
| shaders/qwen4_fragments.glsl | specialization 4 selects gfx12 result layout | Existing native adaptation |
| shaders/qwen4_matrix_operands.glsl | optional RADV direct FP16 operand access | Do not assume native HIP register indices |
| src/gpu_policy.h | device class and exact matrix shape match | Keep feature and board checks |
| lib/citron/qwen4_verifier.rb | logical active weight bytes, verification schedule, timing, commit and rollback | Existing counters are not measured DRAM traffic |
| lib/citron/dflash2.rb | adaptive cost model, draft/verify/commit timing | Recalibrate only with evidence |
| bin/citron-bench | decode, weights, gate-replay, draft, verifier and routing profiling | Reuse harness |

IQ3_XXS: 98 bytes/256 values = 3.0625 bpw. Four blocks: 392 bytes (384 lane-plane bytes + 8 scales). Tile stride shifts 8 bytes modulo 128; every 16th tile returns to alignment if first aligned. This is arithmetic, not measured cache traffic. Existing layout is size preserving; inverse and numerical parity must still be verified. Persisting existing layout improves startup, not inherently generation.

## MP00-B: RDNA3 inheritance and gfx12 adaptation

Existing compact_tiles has no observed gfx12-specific packing branch. Four linear blocks differ from explicitly grouping four output rows at equal K. Existing 512-thread reuse gate and 128-thread routed WMMA are tuning controls, not defects by themselves. K32 reduced declared LDS from ~27.25 to ~15.25 KiB but prior prefill workload rejected smaller tiles. Keep K64 baseline; only repeat if new layout or workload warrants. Direct operand and streamed IQ candidates passed selected microtests without established end-to-end gain. Existing FP16 staging rounds reconstructed operands; integer WMMA changes arithmetic even if weight codes unchanged. Preserve gfx12 fragment specialization and DeltaNet parity. Adaptive cost model has historical RDNA3 initial ratios, measure on RX9070 before changing. No change to memory guard, 512 MiB reserve, planner, PLE or existing verification semantics.

56 CU RX 9070 differs from 64 CU RX 9070 XT and R9700 capacity. 640 GB/s peak theoretical; measure read-only baseline and clocks. Prioritize aligned vector loads, lower register pressure, fewer waits, LDS traffic, code reconstruction and expert weight reuse. No full-model duplication or global expansion.

## MP00-C: external source comparison (pinned)

### RDNA-FAST

https://github.com/serrynaimo/RDNA-FAST/tree/8379d340c528b803ec86ade5c05c04b961c3bcc5

Inspected docs/rocmfpx/FORMATS.md, ggml/rocmfpx/rocmfpx_mmq_rdna3.cuh, docs/rocmfpx/VULKAN-CM1.md. Disk formats immutable, 32-value blocks with stable type IDs. FP2 10 bytes (2.5 bpw), FP3 14 (3.5), FP4-FAST and I4 17 (4.25). I4 uses signed integer codes plus scale, not IQ3 grid. ROCmFPX MMQ staging uses RDNA3-derived configuration, 128 threads, 64 rows, Q8_0/Q3_K layout. Experimental Vulkan CM1 FP4 path qualified on gfx1151, not proof for RX9070. Keep contract discipline, golden vectors and backend separation; do not convert existing IQ3 to ROCmFPX as a lossless operation. Citron RDNA3 heritage does not prove ROCmFPX format compatibility.

### Radiance

https://github.com/rkcth/radiance/tree/a0958bd695a422f2a4f592b780b1bf9b144a1868

Inspected docs/IQR.md, libr4d/r4d_iqr_layout.cpp, r4d_iqr_dec.h, r4d_gemm_iqr.hip, r4d_fp8_layout.cpp, r4d_moe_sort.h and data/recipes/qwen4-35b-a3b-iq3r-v4.recipe. Root license Apache-2.0 at inspected fork; canonical upstream comparison and file-level notices remain open. IQR rotated int8 numerical grid uses compressed signed/asymmetric/scalar/vector/trellis codes, not GSQ-RCO IQ3. Host repacker retains code bits, reorders lane segments and tile-major scales. Decoder fetches 16-row x128-K units and reconstructs int8, with 136-byte padded LDS pitch for fragment transpose. Separate GEMV (M=1 trellis or <=8 other forms), narrow WMMA and prefill paths. Stable counting sort groups routed slots; small sort reduces launches. FP8 layout uses fragment-order code plane and tile-major scale plane. Useful concepts: explicit physical layout, host inverse, prefetch, split-K tuned for workload, grouping, fused quant epilogue. Qwen4 IQ3R-V4 recipe uses GPTQ 3-bit trellis experts, int8 backbone, FWHT128 and ~17.5 GiB GPU weights plus ~20.5 GiB host-mapped table; cannot fit 16 GiB fully resident even before runtime. Do not adopt recipe or assume identical rotation. Review source notices before copying.

### RDNA4 AMD Infer — preferred reference

https://github.com/SaloQT/rdna4-amd-infer/tree/48cd5b2c4e0cc53e7346201190dbc90d6caebe8d

Inspected engine/kernels/ie_iqraw.inc, ie_gemm_raw.inc, ie_inkling_r7_flute_gemv.inc, ie_inkling_r9_iq3_situ_pf.inc, ie_inkling_r10_iq3_flute_pf.inc, engine/tests/iqraw/iqraw_test.c. Raw IQ dot uses GGML 256-value blocks with Q8 activation scales, integer products, grid signs, exact group factors. Reference test uses ggml dequantizers and double accumulation. FLUTE-style reversible layout explicitly groups four output rows at one K superblock, then separates expert-local code, auxiliary and scale planes. Let G=(rows/4)*(K/256). Code plane G*256 bytes, auxiliary G*128, scale G*8; total G*392 = rows*(K/256)*98. 32 lanes each fetch 8 code bytes and 4 aux bytes, plus four half scales shared. Candidate vectorized loads remove unaligned 98-byte striding; no payload expansion. Actual alignment must include base and expert boundaries. R10 prefill consumes same representation as R7 decode, pipeline prefetch, stable worklist buckets 16/32/48/64, fused gate/up and Q8 epilogue. Source comments report exact output parity to its own prior kernels, 19,712 B LDS, no spills; not independently reproduced, and model/board different. Raw GEMM also uses integer WMMA and group-local scale application. Do not copy until licensing and rotation compatibility established; independent design/reference tests first. Distinguish codebook/sign rearrangement from requantization and verify byte inverse.

| Dimension | Citron | AMD Infer | Radiance | RDNA-FAST |
|---|---|---|---|---|
| Same current numerical weights | control | candidate reversible | not direct | not direct |
| gfx1201 layout | adapted | native reference | native reference | RDNA3 heritage for ROCmFPX |
| Backend | RADV | native AMD | HIP | GGML HIP/Vulkan |
| VRAM | control | zero-growth payload | recipe exceeds board | depends on quant |
| Role | orchestrator | first layout reference | second execution reference | format discipline |

Basalt is a conceptual model/compiler co-design reference, not a gfx12 kernel source.

## MP00-D: gfx12 hardware study

Wave32 16x16 WMMA result: each lane holds eight outputs; row=8*floor(lane/16)+element, col=lane mod16. Existing Citron fragment_row matches. FP16 K16 operands contain 8 half values/lane (4 packed VGPRs). RDNA3 replication and row ordering differ. AMD documents FP16/BF16, INT8/INT4 and FP8/BF8 paths. Dense HIP builtin documentation describes interleaved K groups, whereas GPUOpen/transpose examples and RADV logical indexing describe contiguous groups; do not infer a bug or equate logical fragment elements to physical registers. Validate selected compiler/builtin with one-hot A/B tests for every K, asymmetric matrices and all outputs; disassemble. Separate ABI if needed.

| Path | Use | Guard |
|---|---|---|
| Integer dot GEMV | M=1 and small sparse verify | same activation semantics first |
| FP16 WMMA K16 | existing baseline | preserve rounding/order |
| INT8 WMMA | group integer products then scales | separate arithmetic parity, not automatically FP16-equivalent |
| INT4 | separate calibration research | IQ3 grid not directly int4 |
| FP8/BF8 | selective research | new numerical quality gate |
| Sparse WMMA | separate research | MoE sparsity not 2:4 weight sparsity |

Transpose loads and aligned vector loads can reduce operand rearrangement but cannot directly decode IQ3; reconstruct bounded tiles. Profile SGPR/VGPR, LDS banks, spills, wave occupancy, waits and barriers. Avoid larger tiles causing spill or smaller tiles raising synchronization. Vulkan feature/shape and SPIR-V/ISA checks first, then isolated HIP gfx1201 reference with identical raw/packed bytes, activation and shapes. No full weight copies or routine Vulkan/HIP transfers; evaluate integration overhead separately if HIP wins. No production backend change authorized.

## MP00-E/F handoff

L0 existing compact; L1 raw GGUF; L2 expert-local four-row same-K SoA; L3 derived lane metadata only if justified. Freeze exact ABI in E, not here. Validate dimensions, tails, bounds, integer overflow, alignment, corruption, inverse byte roundtrip, dequantization and rotation. Distinguish layout-only from arithmetic changes. M=1,2,4,8,16,32,64 plus real prefill, actual route buckets, short and real long prompts. One variable at a time, >=5 warmup-excluded repeats, median and variability. Record provenance, clocks, power, temp, VRAM/GTT, latency, traffic and parity. Keep existing guards. Main criterion committed tokens/s on real agent workload; aspirational >=10% ordinary improvement only after bottleneck established. No new format if no demonstrated benefit. MP00-E/F/G remain open; no MP01 implementation.

## Sources

- https://gpuopen.com/learn/using_matrix_core_amd_rdna4/
- https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-1/
- https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-2/
- https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-3/
- https://rocm-handbook.amd.com/projects/amd-rocm-optimization-guide/en/latest/compiler-builtins/rdna/rdna4-dense-wmma-builtins.html
- https://rocm-handbook.amd.com/projects/amd-rocm-optimization-guide/en/latest/compiler-builtins/rdna/rdna4-wmma-transpose-builtins.html

## Status and privacy

A–D targeted static research completed. MP00-E design and the isolated MP00-F prototype/harness were completed and validated; MP00-G decided to retain L0 and freeze L2 SoA, so MP01 is not justified. See [MP00-F validation and disposition](results/2026-12-16-mp00-f-validation.md). Physical profiling beyond the isolated projection/smoke scope, exhaustive transitive source audit, canonical Radiance comparison and file-level license clearance remain pending. No production kernel/runtime edits. Research commit identities were rewritten to public GitHub noreply metadata and the public-tree/history guards pass; hosting-side caches and historical copies require separate review. Ordinary beta behavior and guards are unchanged.

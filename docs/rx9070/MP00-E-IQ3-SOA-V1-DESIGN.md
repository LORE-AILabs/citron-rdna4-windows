# MP00-E — gfx1201 IQ3-SoA V1 design

Date 2026-12-16. Design baseline 6b47695b088df608c0fa6a7b24e8c8b536dcaa89. Scope: reversible physical layout for IQ3_XXS, not new quantization. RX 9070 non-XT 56 CU, 16 GiB. MP00-A–D evidence in MP00-A-D-RDNA4-NATIVE-STUDY.md. No runtime changes. Experimental ABI proposal; not selected production format until MP00-F/G. Prior authorization permits research commits; maintainer will rewrite identity metadata locally.

## 1. Constraints and decisions

GGUF type 18 remains canonical; no custom GGML type, model download, quantizer, new dependency, expanded full-model buffer or new container. Existing compact layout L0 remains baseline and fallback, raw GGUF L1 diagnostic control, candidate L2 SoA. Initial eligibility: IQ3_XXS routed gate/up/down tensors with K divisible by 256, N divisible by 4, expert count positive; dense eligible shapes only after initial results. Treat each expert independently, never flatten rows across expert boundaries. Reject unsupported shapes, use existing layout explicitly at graph construction before allocation. PLE, Q8 drafter, other types, KV, sampling, router and state commit unchanged. Preserve source model/rotation metadata and codebook identity, not just weight count. No assumed FWHT convention.

## 2. Exact byte ABI

For each expert matrix GGUF dimensions [K,N,E] (K contiguous), B=K/256, G=(N/4)*B, P=392*G bytes per expert. IQ3_XXS raw block = 98 bytes, d[0..1], codes[2..65], aux[66..97]. Effective bpw 98*8/256=3.0625. Source index for row r, block b: (r*B+b)*98. Group g=(r/4)*B+b; row within group j=r%4; subgroup s=0..7; lane l=8*j+s.

| Plane | Byte base relative to expert | Per group | Per lane |
|---|---:|---:|---|
| Q | 0 | 256 | 8 |
| A | 256*G | 128 | 4 |
| D | 384*G | 8 | 2 per row |

Q[g*256+8*l : +8] = source[2+8*s : +8].
A[256*G+128*g+4*l : +4] = source[66+4*s : +4].
D[384*G+8*g+2*j : +2] = source[0:2] (once per row).
All offsets bytes, little-endian data unchanged. Half-open ranges. Add e*P for expert e, plus arena base. Inverse copies exactly those ranges to source offsets. Every source byte and destination byte covered once; proof: unique decomposition (e,r,b,s), non-overlapping planes and row scale, total 256+128+8=392=4*98. No padding in payload. Arbitrary 98-byte blocks roundtrip even if not valid numerical values; numerical tests use valid finite fixtures separately.

Existing compact groups four consecutive linear blocks, with transformed aux sign/scale plane; L2 groups four distinct output rows at equal K and keeps raw aux. L2 does not remove sign reconstruction. Candidate L3 may pretransform aux bijectively (same byte count) if measured ALU cost warrants; do not conflate with L2 results.

Alignment: within each expert Q group 256 B, A group 128 B; bases multiples of 128 relative to expert. Absolute 128-B alignment requires aligned arena base and P divisible by 128 (G multiple of 16 because gcd(392,128)=8). D per group 8 B. For initial aligned fast path require G%16==0 and base%128==0; otherwise fall back L0, not pad payload or use unsafe vector load. Validate actual graph allocation alignment; if allocator padding is needed account separately and reject if total VRAM reserve violated. No guarantee of cache line size or one transaction per vector. Do not globally align every 98-byte block. 16-bit scale loads on Vulkan may be unavailable in uint arena; use aligned 32-bit read for paired rows and extract half, no out-of-bounds read. P divisible by 4 so existing expert_stride words=P/4 works for eligible tensors. Zero expansion means packed weight payload, not metadata/allocator/scratch.

Example K=4096,N=512,E=256: B=16,G=2048,P=802816 bytes, Q=524288,A=262144,D=16384; total 205520896 bytes for tensor. K=256,N=4: G=1,P=392; valid reversible layout but not eligible aligned fast path.

## 3. Host compiler contract

Prototype independent C or Ruby test reference, then native checked size_t implementation MP01. API layout descriptor {version=1, numerical_type=18, K,N,E,B,G,expert_bytes,code_offset,aux_offset,scale_offset,layout_id}. Derive offsets, don't accept arbitrary offsets from untrusted input. Validate positive integer dims, exact source/destination lengths, K%256,N%4, overflow checked multiply/add (including total, GGUF file offsets and GPU word addresses), little-endian interpretation, non-overlap, arena alignment and max storage range. No in-place alias. Reject before writing. Caller owns allocation. GPU u32 word address must fit existing arena/virtual address rules; no weakening. Use byte copy for unaligned source, avoid UB pointer casts. Whole expert destination planes must use full expert G, not chunk-local G. Stream rows in multiples of four with explicit global group offsets; do not cross expert boundaries. Existing Weights.load chunking needs a separate layout-aware path; packed chunks cannot simply append to L2. Direct staging to final resident buffer where existing backend permits; bounded host scratch, no second full-model copy. Publish graph only after all load checks succeed.

Persistent cache deferred. If later implemented, source shard/model hashes, tensor shape/name/type, metadata and rotation hash, ABI version, backend and gfx, kernel version, payload digest; atomic rename, checked lengths, stale/corrupt fallback. Do not cache private prompts or put weights in Git.

## 4. GPU kernel contract

GEMV L2: wave32, l=8*j+s, four rows per wave, each lane fetches two code dwords (or aligned uint64 equivalent), one raw aux dword, group d from row pair. K loop over B; each lane reconstructs 32 signed grid values using pinned GGML tables and same sign parity/group-scale factor as L0. Dot against identical Q8 activation subgroup with identical scale and activation sum semantics. Use cluster-of-8 reduction for each row; accumulate in FP32, explicitly compare reduction order (not guaranteed bit-identical to L0). Separate layout-only experiment uses same logical arithmetic and order as reference wherever possible; any changed order separately recorded. Gate/up fused when compatible; down uses correct slot activation, output combine remains unchanged. No pruning or approximate routing. Tune 4/8 waves per workgroup (128/256 threads), 512 as control; K prefetch 1/2/3, LUT placement, occupancy and VGPR. Do not assume wave32 without device feature checks. Separate code/A loads permit overlapping latency; measure generated ISA and actual traffic.

Small-M verification: M=2,4,8,16; existing reuse gate reads expert once per routed slot mask and shares reconstructed weights across tokens. L2 variant preserves mask/slot semantics, router IDs, per-token activation, gate/up epilogue, commit/rollback and reduction order where possible. Benchmark vector dot reuse vs WMMA, choose per measured route bucket; no assumption WMMA faster for tiny M. Fused gate/up and down use same L2 payload. Preserve sparse attention and recurrent parity paths.

Prefill: existing gfx12 FP16 cooperative matrix K16 path is arithmetic control. Load L2 and stage only bounded tile in LDS or registers; compare L0 same FP16 math first. Use explicit fragment mapping from MP00-D and validated RADV variant. Experimental INT8 WMMA (16x16x32) reconstructs grid into signed int8 where representable; apply original group scale and Q8 activation scale to each group's int32 dot, not once after mixed scales. No saturation; prove range and sum bound. IQ3 codes are not ordinary int4. INT8 vs FP16 staging has different rounding, separate quality/parity gates; no claim identical logits solely because byte inverse passes. FP8/INT4 requantization excluded. HIP isolated microbenchmark only; no mandatory ROCm dependency or mixed backend copies.

## 5. Wiring design (not implemented)

src/compact.c existing code untouched; new standalone pack/unpack module after license review. lib/citron/weights.rb add explicit layout-aware load branch; graph.rb allocation and format selection must agree; qwen4.rb expert_stride unchanged for eligible shape, but shader variant IDs need collision audit (existing specialization format bits); do not pick numeric ID prematurely. shaders/tile_dot.glsl and compact_dot.glsl stay baseline; separate L2 load helpers, GEMV and reuse gate variants; routed WMMA candidate shares descriptor. Audit all consumers of selected tensor, including scalar, prefill, verifier, rollback, shared workspace and diagnostics. If any consumer lacks L2 support, whole tensor remains L0. No dynamic per-dispatch fallback from L2 bytes into L0 shader. Report selected layout by tensor and bytes, not private paths. Maintain per-graph immutable selection; no environment changes mid-session.

## 6. Verification and gates

Host: arbitrary byte roundtrip, golden mapping K512 N8 E2 with different values per row/K/expert; independent inverse and address coverage; randomized shapes, endian, tails/reject, wrong lengths, overflow, aliasing, input/output canaries, chunk boundary and multi-expert. Numerical: valid GGML blocks, reference dequant, signed grid and scale equality, Q8 dot and FP32 tolerance derived from baseline, compare every element and row. Pin ggml submodule. GPU: one-hot fragments, all lanes and K positions, negative/zero/extreme finite scales, actual shape census, route tails, repeated slots, M1/2/4/8/16/32/64, compare candidate logits/state/rollback and exact greedy output on existing fixtures. Nondegenerate sampled parity separate per existing EX05 acceptance. Fail closed on unsupported shader, no relaxed thresholds or reserve.

MP00-F matrix: raw L1 vs compact L0 vs SoA L2, identical math first; RADV vs isolated HIP on same bytes separately. 5 warmup-excluded trials, median and variation, record real board clocks, temperature, driver, actual VRAM/GTT, DRAM bytes if available, effective logical read only otherwise, VGPR/SGPR, LDS, spills, occupancy, barriers, memory waits. Real tensor shapes from pinned GGUF census; no guessed model geometry. Include single projection, gate/up/down, end-to-end ordinary and DFlash2 with real ~22K prompt and synthetic high acceptance. Compare actual committed tokens, not proposals. Keep 512 MiB reserve and existing context/physical batch. Baseline current candidate wave2/128/64, 64K context, physical4096, width8 confidence0.35 adaptive off. Test adaptive independently. Profile separate from throughput.

MP00-G selection: no extra payload, exact inverse, correctness, no memory guard regressions, meaningful repeated real-workload speed improvement. Proposed >=10% ordinary or >=15% verification microkernel improvement justifies integration study; end-to-end >5% primary workload median with variability considered, no >3% secondary regression unless explicitly approved. Targets not evidence or beta gates. If no gain retain L0 and stop layout work. No full format or backend rewrite.

## 7. References and status

Primary conceptual reference: AMD Infer pinned 48cd5b2c4e0cc53e7346201190dbc90d6caebe8d, engine/kernels/ie_inkling_r7_flute_gemv.inc and ie_inkling_r10_iq3_flute_pf.inc; layout described in prior study. Radiance fork a0958bd695a422f2a4f592b780b1bf9b144a1868, libr4d/r4d_iqr_layout.cpp, r4d_iqr_dec.h, r4d_gemm_iqr.hip. RDNA-FAST 8379d340c528b803ec86ade5c05c04b961c3bcc5 format contract. AMD https://gpuopen.com/learn/wmma-guide-amd-rdna-4-gpus-part-1/ . File-level license clearance outstanding; no external source copied. Independent mathematical reference tests may implement mapping only. Design complete; MP00-F/G and MP01 remain unimplemented. No physical speed claim. Existing main and beta gates untouched.

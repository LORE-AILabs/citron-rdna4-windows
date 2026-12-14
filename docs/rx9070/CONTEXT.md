# RX 9070 optimization context — 2026-12-13

## Scope and baseline
Independent project: https://github.com/tmasabari/citron-rdna4
Reviewed source commit: 1dae5ce55c21ef3165d47774005605222fc0f6f6
Upstream: https://github.com/kazuho/citron
PR #1: https://github.com/kazuho/citron/pull/1 (open at review; head e34e4092ca9e4a032a0016a2bf805ab29da3da23). Changes only Rakefile GGML_NATIVE=OFF and GPU name recognition; reported RX 9060 XT IQ2_S and 860M IQ3_XXS runs, no throughput evidence. Do not blindly cherry-pick or assume support for all RDNA4.

Target: RX 9070 gfx1201 16 GiB, Ubuntu Linux. Record whether native Linux or WSL and actual Vulkan ICD, Mesa/kernel version and GPU index. Existing Strata HIP observations: prefill ~4768 tok/s at ~22K, decode ~135–150 tok/s; separate short-prompt 4096-output run ~139 tok/s. Not controlled comparisons.

## Sources and published evidence
- https://github.com/kazuho/citron/blob/96819db/README.md (benchmark commit; consult benchmark.md at same ref)
- https://github.com/kazuho/citron/blob/main/benchmark.md
- https://www.youtube.com/watch?v=nSEdPAhl05M (user supplied transcript/description; secondary source)
- https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF
- https://huggingface.co/gufo-org/Qwen4-35B-A3B-DFlash2-GGUF
- https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2

Published 7900 XTX 24 GiB, ~65K prompt, 256 output: llama.cpp Vulkan Q4_K_M decode 77.46, Citron same quant 137.17; IQ3_XXS ordinary Python 176.85, English 180.27; DFlash2 Python 303.25, English 234.54; prefill ~4550 tok/s. Secondary report gives peak 17.06 GiB IQ3 + drafter; not a measured 9070 result. 300 tok/s is not a portable claim. GSQ-RCO shard 1 ~15.5 GB decimal plus shared Q8_0 ngram shard ~21.8 GB on disk; disk footprint differs from device residency. Reuse only compatible exact model/table; no blind substitution with Strata prepared trunk.

## Original source findings (pre-optimization baseline)
| File | Finding / opportunity |
|---|---|
| src/compute.c | GPU gate matches AMD 7900 XTX name; Vulkan 1.3 integer dot product, subgroup size control, optional cooperative matrix and FP16 feature setup; device-local and host-visible buffers, shared workspace and command replay. Check exact feature/format support, not merely name. |
| Rakefile | Native and optional reference builds; PR disables GGML_NATIVE. Retain native CPU optimization on Zen5 unless portability/build requires otherwise. |
| lib/citron/graph.rb | resident_arena_bytes, resident_weight_bytes, kv_bytes, compact transfer staging, shared workspace; avoid double counting and respect uint32 address/storage limits. |
| lib/citron/qwen4.rb | prefill_batch selects 32/512/768/4096 based on prompt/model; wide IQ2/IQ3 routed WMMA enabled at batch >=4096; lowering batch may change kernel path. Sparse KV layout depends on context and metadata. |
| lib/citron/prompt_cache.rb | server bind chooses batch using capacity; server caches parked sessions in host RAM; CLI prefill/draft options explicitly rejected with --listen. |
| lib/citron/qwen4_verifier.rb, draft_graph.rb, dflash2.rb | target verifier, feature taps, draft and accepted-prefix state management; preserve rollback semantics and sampling correctness. |
| shaders/tile_matvec.comp | quantized projection and expert grouping, clustered reductions, token tiling. |
| shaders/qwen4_routed_wmma.comp | 128 invocations, FP16 cooperative matrices, fused gate/up with Q8 output, 3 shared arrays of 64*36 uint (~27 KiB plus jobs). Lane mapping assumes validated subgroup layout. |
| shaders/qwen4_dense_wmma.comp | 64/128 tile variants, workgroup and shared-memory tradeoffs. |
| bin/citron-bench | ordinary/dflash/verify/routes/memory modes, profiling and batch override. Read --help and source for exact arguments at pinned ref. |

## Architecture
```mermaid
flowchart TD
  A[GGUF and shared ngram] --> B[Graph planner and residency budget]
  B --> C[Vulkan capability checks]
  C --> D[Quantized experts and dense kernels]
  D --> E[Target verifier]
  F[DFlash2 optional] --> E
  E --> G[Accepted tokens and API]
  H[Profiler and correctness checks] -.-> B
  H -.-> D
  H -.-> E
```

## Decisions and unknowns
Use existing Vulkan implementation, one active sequence, no loop adapter initially. Prefer IQ3_XXS for quality if it fits; IQ2_S candidate for memory fallback only after quality checks. Start 8K/16K ordinary, then DFlash2 and longer context. Do not assume reducing KV alone solves the 17 GiB peak. 200+ tok/s code is stretch objective; not verified. RDNA4 cooperative matrix availability and shader fragment mapping, actual heap budget and quant compatibility remain local validation tasks.

## Current fork release
See [CONSOLIDATED-HANDOVER.md](CONSOLIDATED-HANDOVER.md) and [local evidence](results/2026-12-13-local.md). The gfx1201 layout correction is selected by native shader specialization; the gfx11 fragment mapping stays the default. Pipeline creation and feature advertisement are not numerical validation. Keep host staging explicit and the Vulkan heap-budget guard opt-in at engine level; the local deployment launcher enables both. DFlash2 parity and physical 7900 XTX regression remain separate release gates. Historical RX 9070 decode at 16K was 294.57 tok/s; it is not a new measurement or evidence of parity.

## Active mission supersedes earlier optional context targets
Correct DFlash2 at 128K and 256K is mandatory; 512K deferred. Upstream XTX reports successful verifier parity, while the initial RX 9070 port reproduces the current failure with identical DFlash2/verifier source. RDNA4/RADV is leading hypothesis, not proof. See [independent review](LOCAL-EXECUTION-REVIEW.md) for findings and [KV design](KV-STREAMING-DESIGN.md) for active residency/streaming. Current engine only parks inactive sessions in RAM; active KV remains full-capacity resident. Historical performance and current corrected measurements are distinct. Follow the active [handover](CONSOLIDATED-HANDOVER.md).

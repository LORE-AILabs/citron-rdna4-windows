# Architecture: RX 9070 / gfx1201

The [validated candidate profile](DFLASH2-PARAMETERS.md) freezes the existing verified graph/commit paths. No architecture or memory allocator change; full support remains deferred. [Physical evidence](results/2026-12-14-dflash2-candidate.md).

Citron-RDNA4 extends the original compact Citron architecture rather than introducing another inference framework.

```mermaid
flowchart TD
  A[CLI or local HTTP client] --> B[Ruby server and generation]
  B --> C[Tokenizer / sampling / session cache]
  C --> D[Qwen4 graph and memory plan]
  E[GGUF weights and mapped PLE] --> D
  D --> F[Native C Vulkan backend]
  F --> G[RDNA4 wave32 compute shaders]
  G --> H[Target logits and state]
  H --> B
  I[Optional DFlash2 drafter] --> D
```

| Area | Implementation |
|---|---|
| Public API | bin/citron, lib/citron/server.rb, monitoring.rb, release_policy.rb |
| Generation / session cache | lib/citron/generation.rb, prompt_cache.rb, sampling.rb |
| Target graph / packed weights | lib/citron/qwen4.rb, graph.rb, graph_prefill.rb, weights.rb |
| Native device / memory | src/compute.c, src/gpu_policy.h, ext/citron, lib/citron/memory_plan.rb |
| GPU shaders | shaders/, ext/citron/shaders.mk |
| Experimental DFlash2 | draft_graph.rb, qwen4_verifier.rb, dflash_verification.rb, committed_prefill.rb |

## RDNA4 changes and decisions

- Device feature selection and explicit Vulkan index; reject unsupported device paths rather than assume every AMD board is equivalent.
- Correct gfx1201 wave32 cooperative-matrix register layout. RDNA4 accumulator/operand addressing differs from gfx11; the original layout was wrong on RDNA4. See [physical probe](results/2026-12-13-local.md#corrected-gfx1201-shader-mapping).
- Compact quantized weight kernels, wide native prefill and shared scratch. For large graphs, 4096 physical rows are the observed useful wide setting; true native16384 fails the uint32 virtual temporary address limit on the tested model. Logical checkpoint span is separate from dispatch width.
- Host staging, mapped PLE, VRAM planning/guard and explicit headroom. Host/GTT transfer and cached inactive sessions are not active-context KV paging.
- Optional parity-corrected DeltaNet verification and PF08 eight-row committed prefill, not enabled by default. Direct FP16 operands and streamed IQ grids passed selected microtests but did not demonstrate end-to-end improvement; preserve default kernels.

## Boundaries

One active inference; session cache has configurable host payload budget. HTTP readiness is not graph residency. Total context is input plus output; guard errors must not silently change precision or context. Long speculative capacity requires additional validation and possibly active KV streaming ([design only](KV-STREAMING-DESIGN.md)). Keep upstream attribution and dependency pins. Physical RX 9070 data does not certify RX 9070 XT or other gfx1201 devices.

For detailed kernel history see [engineering ledger](STATUS.md), [prefill research](RDNA4-PREFILL-OPTIMIZATION.md), [PF06–PF08](PF06-PF08-OPTIMIZATION.md) and [PF08 correction](PF08-CORRECTNESS.md).

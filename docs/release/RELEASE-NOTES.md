# Citron-RDNA4 0.1.0-beta.1 — draft notes

Separate unreleased [DFlash2 + PF08 performance/deployment candidate](../rx9070/results/2026-12-14-dflash2-candidate.md): 535.75 tok/s synthetic sustained probe, ~318–322 tok/s tested long workload; explicit opt-in only, no full support or publication approval.

Not approved for publication. Focused Linux/RADV RX 9070 ordinary text inference with 16K/32K/64K contexts, the exact tested GGUF and PLE pair, native Vulkan, loopback OpenAI-compatible API, memory guards, prompt cache and monitoring. DFlash2/PF08/128K/256K remain experimental; no active KV streaming. Source-only with upstream MIT attribution; model files obtained independently.

Reported RX 9070 evidence: near-capacity 32K/64K prefill 3776/3779 tok/s, decode 165.6/164.3 tok/s; enhanced 64K short-prompt soak 843 completed requests, zero failed, one intentional cancellation, no sampled VRAM/GTT growth. These are historical physical observations, not universal performance guarantees. Selected batch top-1 parity passed; CPU/GPU reference differences remain under investigation.

See [status](STATUS.md), [benchmark](../../benchmark.md), [setup](../GETTING-STARTED.md), [closure procedure](CLOSE-RELEASE.md), and [third-party notices](THIRD-PARTY.md). Requires final immutable-candidate CI, clean target install, physical integration/correctness closure, privacy review and explicit maintainer approval. Source archive omits submodules; recursive clone of the verified commit with Git LFS fetched is required.

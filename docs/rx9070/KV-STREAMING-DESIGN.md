# Active-context KV residency and streaming — proposed design

Pinned analysis source: 96bcbb59bb5bda96e10e049029edc5a342c8d813. Mandatory requirement: correct DFlash2 at 131072 and 262144 total context tokens on RX 9070 16 GB, preserving existing IQ3_XXS target and IQ4_NL PLE. 128K is minimum usable milestone; 256K is final required capability. 512K optional/deferred. A short prompt in a large allocation is not acceptance. The dynamic hot/cold design below is not implemented. The EX06 candidate instead implements opt-in static sparse host-backed K/V preserving virtual addresses and quantization; see [acceptance and limitations](EX06-LOCAL-ACCEPTANCE.md).

## Existing primitives and constraints

| Source | Existing mechanism | Gap |
|---|---|---|
| lib/citron/qwen4.rb:712–766 | capacity-sized quantized K/V and pool-of-4 indexer, selection of budget+tail | physical rows addressed directly by logical position |
| lib/citron/graph.rb:62–70,355–375 | KV layout [offset,stride,ratio], logical byte accounting and transfer | no residency mapping; full arena reservation |
| lib/citron/prompt_cache.rb:141–203 | parked host sessions, checkpoints, restore | no active eviction; host budget is not active KV |
| lib/citron/qwen4_verifier.rb | target groups, verify/commit, transfer_kv, state snapshots | streaming must preserve these semantics |
| lib/citron/draft_graph.rb:17,55 | five-layer drafter, fixed 2048-token F16 sliding cache with extra width | draft KV does not scale with target capacity |
| src/compute.c:741–776 | synchronous chunked vkCmdCopyBuffer + vkQueueWaitIdle | not a per-token streaming scheduler |
| shaders/qwen4_sparse_matrix.comp | selected pooled indices converted into logical KV addresses | needs mapping/descriptor or gather for nonresident rows |

No active KV streaming, no --kv-resident, no configurable KV quantization today. --cache-ram controls parked session/checkpoint payload; CITRON_HOST_STAGING controls temporary upload allocation. Neither is active streaming. Keep all recurrent, convolution, PLE history, draft state and pooled indexer resident as appropriate. Do not truncate logical history or lower precision silently.

## Memory model

For long context path with key dimension 256, graph blocks = kvheads*dim/32; each K or V row uses (blocks/2)*17 uint32 words. Pooled indexer uses 128/2 uint32 words per four tokens per attention layer. Earlier chat estimate assumes 10 full-attention layers and 2 target KV heads; confirm actual GGUF metadata/graph layouts locally before relying on numbers. Use ceil for physical pooled allocation, floor for complete pooled rows when appropriate. Full memory plan must measure every actual arena and account for shared owner, scratch, alignment, transfer buffers and verifier taps. Conditional example:

| Context | K/V MiB | Pooled index MiB | Total MiB |
|---:|---:|---:|---:|
| 16K | 170 | 10 | 180 |
| 32K | 340 | 20 | 360 |
| 64K | 680 | 40 | 720 |
| 128K | 1360 | 80 | 1440 |
| 256K | 2720 | 160 | 2880 |
| 512K | 5440 | 320 | 5760 |

Under those assumptions 10880 bytes/token K/V and 640 bytes/token index. At 256K with 32K GPU hot K/V, payload resident 500 MiB (340+160), theoretical saving 2380 MiB (2.32 GiB) before streaming staging, maps and allocator overhead. Do not add these values to measured peaks as if independently measured. Upstream's 17.06 GiB 256K draft allocation peak on XTX motivates optimization, not proof of 9070 feasibility. First calculate actual 128K/256K graph plans, including 4096 batch and 128/512/1024 alternatives, shared head, verifier scratch and width. Prefer reclaiming avoidable allocations if it solves fit; keep streaming available for longer context or headroom.

## Architecture

```mermaid
flowchart TD
  A[Full logical context + DFlash2] --> B[Per-layer GPU pooled indexer]
  B --> C[Exact sparse selection and causal mask]
  C --> D[Resident KV map / selected row gather]
  D --> E[Existing attention math with physical row mapping]
  E --> F[Verifier and accepted-prefix commit]
  G[CPU cold quantized K/V backing] <-->|bounded transfers| D
  H[GPU hot recent K/V + reusable page slots] <--> D
  F --> I[Commit or discard tentative rows and state]
  I --> G
  I --> H
```

Keep original fully resident fast path and existing formats as oracle. Prefer bounded separate device-local KV storage and explicit host-visible backing (non-device-local host coherent where available) rather than relying on transparent driver migration. Reuse existing Vulkan buffer/transfer abstractions but split logical capacity from physical slots. Use existing model indexer budget from metadata (verify actual value; 2048 is illustrative); preserve selected pool order, causal tail and indexer semantics. Pooled indexer remains complete GPU resident. No lossy omission of selected history.

### Implementation alternatives in priority order (one integrated round)

1. Plan memory and remove measured duplication (shared vocab head, verifier scratch, upload staging, workspace, batch choice) without changing arithmetic. If full-resident 128K/256K fits with guard, keep it as optimized path.
2. Establish correct host-visible cold KV backing and GPU access via separate descriptor/segmented address mapping, using the existing sparse selection. Direct host reads can be a correctness fallback only if driver supports required memory types and bindings; measure latency. Never bind giant monolithic buffers beyond device limits. No assumption that arbitrary shader memory can be paged without changing graph/addressing.
3. Add bounded selected-row/page cache. Per-layer logical token/pool ID to physical slot mapping; store complete K/V bytes together, hot recent positions always available, cold pages immutable once committed. Fixed pool alignment (four-token selection units) plus configurable measured page size, deterministic eviction, generation/epoch tags; protect referenced/current/tentative slots. Coalesce and deduplicate selected rows across all verification lanes; map each lane's ordered selection back to its physical row. Cold backing is authoritative for evictable committed rows. No full-history copy per decode step.
4. Split selection/gather/attention dispatch phases where needed. Start with synchronous correctness oracle; avoid vkQueueWaitIdle per row/layer in production. Batch transfer requests, use bounded reusable staging and double buffering with fences/semaphores and proper transfer-compute visibility; overlap only where real dependencies allow. A dedicated transfer queue is optional, not assumed. Prefill 4096 may select a large union of rows: bounded subtiles and working sets; never allocate the full union blindly. Preserve recurrent ordering and tail semantics.
5. Add metrics and integrate prompt parking/restoration, verifier and memory plan. Avoid double counting backing and parked sessions. Persist only accepted prefix into authoritative KV; rejected speculative positions must not be visible after commit, rewind, cancellation or session switch. If replay reuses physical slots, invalidate by epoch and pin in-flight reads/writes. Draft window wrap and pooled partial groups must restore correctly. Handle allocation failures and cancellation with deterministic cleanup.

Worst-case illustrative traffic without cache reuse: 2048 selected tokens * 10880 bytes = 21.25 MiB target K/V per target token across layers (assuming the geometry above). Width-8 selection union may be larger per round; actual hit rates and transfers must be measured. At 300 emitted tok/s a naive 21.25 MiB/token implies ~6.2 GiB/s payload before overhead; not a throughput guarantee. Indexer scoring, PCIe round trips, prefill working sets and transfer synchronization may dominate. Track bytes per emitted token/round, cache hits, unique selected rows, eviction, transfer stalls and overlap, pinned bytes, GTT and actual GPU resident bytes.

## Proposed public contract (not existing CLI)

```sh
--context-size 262144 --kv-resident 32768 --kv-host-ram-mib 8192 --kv-stream auto
--draft "$DRAFT" --dflash2-width 8 --prefill-batch 4096
```

Proposed --kv-stream off|auto|on, default off for upstream compatibility; off retains fully resident allocation. Auto selects resident when proven fit, otherwise explicit streaming within configured budgets (report decision, no silent precision/context change). On forces streaming for validation. --kv-resident is hot capacity, not a promise that total GPU KV includes no other slots; include bounded cold staging. Validate positivity, alignment, <= context, host capacity and device constraints. Host budget independent of --cache-ram, but enforce aggregate host memory pressure and report. Prefer smallest API surface; adjust names only if needed and document. Keep 512 MiB reserve as current default deployment guard; use measured board limit 16304 MiB, not nominal 16384 if actual smaller. Failure must be actionable, not automatic driver spill.

## Correctness and release tests

- Unit test pure planner with actual synthetic layouts, ceil/floor/tail, 64-bit overflow/limits, ownership, budget rejection, slot mapping, eviction and pinning, duplicate rows, no stale epoch, deterministic teardown.
- Microtest resident vs cold gather exact quantized bytes, sparse attention selection/order, recent/cold mix, all cold, adversarial scattered rows, boundaries 2048/indexer pool/slot/page, partial prefill and full 4096, cache reuse.
- Compare identical fixed tokens with fully resident oracle at contexts that fit; near-capacity 128K/256K compare reference traces or chunked oracle (do not claim equivalence merely from generated text). All speculative widths 2/4/8, zero/partial/full accepted prefix, deferred commit, failed/cancelled transfer, branch/rewind, session switching, draft window wrap. Validate logical and physical state before/after commit and exact stable greedy oracle; sampled distribution checks with fixed candidate traces.
- Verify actual near-capacity prompts (e.g. 127K and 261K token counts adjusted for output, including 256+ outputs, plus sustained 4096-output cases within capacity). Verify both modes, greedy and sampled, short and 22K agent, cold/warm, repeated sessions and soak. Compare matched Strata only if equivalent model/PLE available; otherwise disclose gap.
- Sweep resident 16K/32K/64K, page size and prefill 512/1024/4096; width 2/4/8 and confidence/adaptive. Report VRAM/GTT/RSS/system RAM/PCIe bytes, actual selected rows, guard headroom, no unexpected resident-weight migration, prefill/decode/TTFT/acceptance and quality. Optimize top kernel hotspots only after correctness. Targets 250–300+ decode and 4500–5000+ prefill are aspirations, not guarantees.
- Do not promote speculative launcher or merge as complete until both required capacities and correctness pass. If blocked, record reproducible evidence and preserve experimental branch/ordinary fallback. No new quantization, CPU expert offload or HIP rewrite without measured need; 512K deferred.

Source and evidence: [local execution review](LOCAL-EXECUTION-REVIEW.md), [local logs](results/2026-12-13-local.md), [upstream benchmark](https://github.com/kazuho/citron/blob/96819db/benchmark.md). All proposed design decisions require implementation and local testing; no claims of streaming already available.

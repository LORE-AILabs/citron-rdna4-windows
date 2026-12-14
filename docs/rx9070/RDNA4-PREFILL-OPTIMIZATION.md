# Aggressive RX 9070 prefill optimization (PF01–PF05)

**Final candidate decision:** 3900.78 tok/s direct prefill (22,014 input / 512 output), 3881.09 tok/s in the 624-output probe. Retain logical16384/physical4096, wave2/128/64 and checkpoint32768; no native16384 or universal prefill claim. [Evidence](results/2026-12-14-dflash2-candidate.md).

**Frozen EX05 reference (2026-12-14):** 22,014-input matched single measured prefill: ordinary experimental control 3866.99, fixed DFlash2 3840.94, adaptive 3849.50 and fixed + PF08 3903.05 tok/s. Same 512-output hashes; logical16384/physical4096, checkpoint32768, 64K allocation. These do not establish native16384 physical support or a replicated speed gain. See [current baseline](results/2026-12-14-ex05-baseline.md) before using historical experiments below.

Starting validated correction e577e1bab73f6e074c5b19dc3fdbb175a0ae42a7. Operator: 29/29 strict verifier cases at 16K/batch32 and 32K/batch4096 on short.prompt; 328.71 decode t/s on 326 input/579 output server request (117 rounds, 464/719 accepted). Hermes 64K capacity, 20661 input tokens, 3073.67 prefill t/s. Upstream RX 7900 XTX at 96819db reports 4556.2 ordinary/4558.2 DFlash2 prefill on a 65024-token English fixture at 256K; different hardware and workload. Historical RX 9070 ordinary profile for 20480 tokens: backbone 962.207 ms, routed 881.881, DeltaNet 689.099, hyperconnection 535.823. Do not assume all difference is RDNA4 regression.

## Implemented

| ID | Change | Control |
|---|---|---|
| PF01 | Server wall-clock phase metrics, target prefill excluding callback time, draft injection and reset, checkpoint, output head, GPU profile query overhead, actual batch histogram, draft rows/dispatches, checkpoint count | CITRON_PROFILE_PREFILL_PHASES=1; optional CITRON_PROFILE_PROMPT=full for kernel-level timing |
| PF02 | Configurable checkpoint boundaries; 0 means final-only, preserves live-prefix reuse and final snapshot, reduces intermediate cache rewind choices. If cache cannot store even a snapshot, skip intermediate boundaries. Reusable tails avoid first-request-specific schedules; native 16384 accepted by shared policy and graph; default checkpoint span at least batch | CITRON_PREFILL_CHECKPOINT_TOKENS=32768 (balanced) or 0 (benchmark); CITRON_PREFILL_REUSABLE_TAILS=1 |
| PF03 | Separate low-register DeltaNet wave2 kernel (CHUNK=2 vs 4), same recurrence arithmetic; scalar-arithmetic full-prefill control directly reads alpha/beta/bias/decay and shares validated scalar source, uses wave32 and no precomputed coefficient dispatch | CITRON_RDNA4_PREFILL_DELTA=default/wave2/scalar |
| PF04 | Existing 64x64 SMALL_TILE implementation compiled for Q8 and compact backbone, 128 threads and 18 KiB declared LDS versus 256 threads and 36 KiB; eligible projections only, unchanged FP16 matrix arithmetic and fragment layout | CITRON_RDNA4_PREFILL_BACKBONE=128/64 |
| PF05 | Routed expert K32 staging, 15.25 KiB declared LDS versus 27.25 KiB, same 64 output rows and job panels, same formats and ordered K16 multiply-adds; more barriers/load duplication may offset occupancy gain | CITRON_RDNA4_PREFILL_ROUTED=64/32 |

New GPU variants default off. All five shader binaries have regular and shared-workspace builds. No change to model quantization, speculative rejection sampling, KV cache representation, or upstream default GPU kernel selection. Kernel candidates are not proven faster. The scalar prefill mode is a reference candidate for recurrent arithmetic, not proof full-prompt equality, since convolution/projections/attention still use bulk paths. Existing fast block DFlash2 parity flag remains necessary. 16384 is a native Citron graph width, not equivalent to Strata's resident/chunk controls. It increases scratch allocations substantially and may fail graph layout or VRAM guard. No silent fallback. Use explicit 4096 or 8192 physical batch with 32768 checkpoint span if native 16384 does not fit. 16K native mode uses 4096/512/32 reusable tail schedules; 4096 mode with reusable tails uses 1024/128/32. Cache checkpoint policy trades earlier rewind granularity for fresh-prefill throughput, not model quality.

## Validation

Portable PrefillPolicy and Tuning tests run in cloud Ruby 3.3.8: 8 runs, 1122 assertions, 0 failures/errors/skips. The final source review also identified flattened half-plane transpose grids that exceed Vulkan's guaranteed 65535 groups per dimension at 16K batch; the implementation now factors those into a two-dimensional exact grid, with unchanged linear tile IDs and no padding. All 12 tested width/column combinations preserve coverage and bounds. Tests check real batch-sized boundary policy, final-only, reusable tails, compact feature indexing and exact final draft suffix across partitions. Added graph/cache wiring regression tests to existing test suite, not executed in cloud. Vulkan compiler/device absent. Full shader build and actual model inference validation required before enabling candidate kernels in production. No measured speedup claimed.

## Single integrated local round

1. Preserve e577e1b baseline and existing files, stop concurrent GPU servers. Run rake policy_test, JOBS=8 rake compile test diagnostics, spirv-val on all changed regular/workspace binaries. Validate baseline strict verifier 29 cases and actual 22K/64K fixed-ID continuation parity, no tolerance changes. Check GPU index and guard. Use existing short.prompt and fixed-agent22 metadata; no new weights.
2. Use same prompt and context=65536, seed=42, temperature=0, batch4096, width8, cutoff0.35. Capture unprofiled CLI ordinary and dflash, then HTTP dflash same raw formatted input, cache_prompt false, compare target/draft/checkpoint/head/wall phases. Repeat at least 3 times and capture peak VRAM/GTT, emitted length, output hash, acceptance, seed. Profile separately; disable timing instrumentation for final comparisons. Keep CITRON_RDNA4_DELTA_PARITY=1 and CITRON_DFLASH_VERIFY=block throughout.
3. Compare checkpoint spans 8192,32768,0; test prefix append, edits, parked restore, cancellation, final-only, cache budget=0. For 20661 fresh input tokens at 4096, 8192 span injects ~6144 draft rows versus ~2048 with 32768 or 0. Check exact counts from phase log. Verify no divergent continuation on matched fixture, account for different tail math. Test reuse of a graph initially bound on short prompt then a long prompt.
4. Compare native batch4096,8192,16384 with unchanged kernels and large checkpoint span. If setting CITRON_VRAM_BUDGET_MIB, derive it from the selected board; use CITRON_VRAM_RESERVE_MIB=512, CITRON_VRAM_GUARD_MIB=512 and host staging. Inspect actual batch histogram; 16K must execute full 16384 rows to claim native coverage. If graph/guard fails, report it and test explicit smaller native batches; do not weaken reserve. Test 16384 on actual full prompt, not only a short fixture.
5. A/B each GPU variant under best fitting native batch: Delta wave2 vs default, scalar arithmetic as reference; backbone64 vs128; routed K32 vs64. Capture per-kernel GPU timings, output/candidate/state parity and effective throughput. Scalar control is reference not presumed fast. Check quantized routed gate/up and down, all IQ2/IQ3/Q4/Q8 formats and shared workspace variants, padded/tail routes, subgroup geometry, sparse selection and long positions. Keep faster variants only if correctness preserved, then run combined candidate and repeated Hermes tests. Do not claim XTX regression coverage absent physical device.
6. Record evidence and commit verified selections. Next mandatory near-128K and 256K DFlash2, including KV streaming if resident fit fails. The batch16K feature does not implement KV streaming.

Example aggressive experimental server (start with base kernels, then A/B candidates):

```sh
export CITRON_RDNA4_DELTA_PARITY=1 CITRON_DFLASH_VERIFY=block
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512
export CITRON_VRAM_RESERVE_MIB=512
export CITRON_PREFILL_CHECKPOINT_TOKENS=32768 CITRON_PREFILL_REUSABLE_TAILS=1
export CITRON_PROFILE_PREFILL_PHASES=1
export CITRON_RDNA4_PREFILL_DELTA=wave2 CITRON_RDNA4_PREFILL_BACKBONE=64 CITRON_RDNA4_PREFILL_ROUTED=32
bin/citron --experimental --listen 127.0.0.1:8082 --model "$MODEL" --draft "$DRAFT" --gpu "$GPU" --context-size 65536 --prefill-batch 16384 --dflash2-width 8 --dflash2-confidence 0.35 --cache-sessions 1 --cache-ram 4096 --reasoning high
```

For baseline use default/128/64. For scalar control set CITRON_RDNA4_PREFILL_DELTA=scalar. For benchmark final-only set checkpoint tokens 0. Keep known-good 4096/32K or 64K config available. Loopback binding is recommended; remote access requires a protected authenticated proxy. Performance objective 4000 then 4550–5000 t/s, not promised. No raw user prompt or model files committed.

## 2026-12-14 operator failure: native16384 is not runnable for this model with the current layout

The actual 64K/16384 run fails in Graph#alloc (uint32 virtual temporary addresses), even after splitting to single-layer graph, before MemoryPlan or Vulkan allocation. This is not proof of VRAM OOM. Temporary IDs begin at 2^31 words and schedule parameters are packed as uint32; widening or removing the check would risk aliasing/truncation. Do not claim native 16K support on this model. Use explicit CITRON_PREFILL_MICROBATCH=4096 with --prefill-batch 16384 and CITRON_PREFILL_CHECKPOINT_TOKENS=32768, or simply --prefill-batch 4096 with that checkpoint span and unset the microbatch env. The requested width sets the default server checkpoint span; actual native batch is logged and passed to CLI/HTTP graph. A 32768 span can run several 4096 dispatches and one final draft suffix/checkpoint for the current 20K workload. Native 8192 is not validated. For first recovery use default/128/64 kernel controls, then enable experimental candidates one at a time. SSE and nonstream expose the specific layout failure instead of only generic inference failed. No monitoring endpoint emulation. Native16384 requires virtual-address allocator redesign and a separate physical memory fit assessment. No silent fallback. Portable tests 9 runs/1132 assertions; GPU, HTTP integration and throughput pending.

## Physical profile disposition (2026-12-14)

Supersede experimental 64/K32 recommendation: use wave2/128/64, requested16384 physical4096, checkpoint32768. Operator profiles 3417.32 ->3633.99 prefill t/s; full-batch 5640.753 ->5108.910 ms, with same planned VRAM. PF01–PF02 confirmed on observed request and follow-up; wave2 remains pending numerical validation; smaller WMMA tiles rejected for this workload. Detailed evidence and PF06–PF08 implementation/validation in [PF06-PF08-OPTIMIZATION.md](PF06-PF08-OPTIMIZATION.md).

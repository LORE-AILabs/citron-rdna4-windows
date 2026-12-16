# Historical RX 9070 engineering ledger — 2026-12-13/14

**MP00 native modelpack research disposition — 2026-12-16:** Isolated IQ3_XXS SoA prototype validated for host tests/build, SPIR-V guards and GPU numerical parity (max relative L2 `8.35e-08`), but warm repeated projection showed no benefit: L2 regressed in 23/24 paired comparisons and best-config L0 beat best-config L2 on both full expert shapes. MP00-G decision: retain L0, freeze L2 SoA, do not proceed to MP01. A configured-256K launcher smoke passed as short regression evidence only; near-capacity 256K and production SoA remain untested/disabled. See [MP00-F validation and disposition](results/2026-12-16-mp00-f-validation.md). No ordinary beta defaults or release gates changed.

**2026-12-14 candidate disposition:** Validated fixed-width DFlash2 + PF08 candidate: 535.75 tok/s over 4096 emitted synthetic tokens (99.17% acceptance), 318.16 tok/s on a 22,014-input/512-output agent fixture, and exact greedy token-ID parity. Single measured trials after warmup; workload-specific, not production certification. Five-repeat performance statistics, sustained HTTP, nondegenerate sampled token distributions, near-capacity fits, extended draft lifecycle/soak and live llama-swap switching remain deferred, not passed. Adaptive optimization, new kernels, native large batches and 128K/256K are separate research. Ordinary beta defaults, guards and publication gates are unchanged. [Evidence](results/2026-12-14-dflash2-candidate.md). Historical entries below are retained.

**Latest EX05 disposition — 2026-12-14:** maintainer-approved experimental freeze at `ce7f196d5b4deec28ed087a3cabdf45c7720d19e`; PR #1 merged without creating a new metadata-bearing commit. Portable/native CI passed, 103/103 strict physical parity executions, 57 automated passes, zero failures, six inconclusive. Fixed DFlash2 + PF08 3903.05/318.12 long and 616.23/219.71 short prefill/decode tok/s (single measured trials). See [frozen baseline and deferred work](results/2026-12-14-ex05-baseline.md). No ordinary beta scope or publication change. Prior ledger remains historical.

> The focused independent beta contract now lives in [docs/release/BETA.md](../release/BETA.md). 128K/256K speculative requirements below remain open but are deferred from beta. Evidence is unchanged.

Reviewed local execution commit: 96bcbb5 (historical internal revision). This is historical technical evidence; current release gates are in docs/release/STATUS.md. Historical and current results must not be conflated.

**Historical research program: correct 128K/256K speculative inference remained blocked.** Ordinary mode is a conditional release candidate, not final production sign-off. Early DFlash2 failed parity; later selected parity fixtures passed as recorded below. Active-context KV streaming does not exist yet.

| Gate | Current state |
|---|---|
| G0 | Complete: environment/build, 42 Ruby tests / 288 assertions, C 27, SPIR-V and analyzer |
| G1 | RX 9070 validated; gfx1201 fragment correction; physical XTX unavailable |
| G2 | Host staging/guard validated, ordinary near-128K, short DFlash2 fit screen through 64K; 128K guarded draft rejected; 256K untested; active KV streaming required if full-resident fit fails |
| G3 | Corrected fragment layout, measured 3704.3 t/s long prefill; CPU-reference and cross-batch consistency unresolved |
| G4 | DFlash2 functional, strict verifier failure reproduced on original RX 9070 revision; root cause unconfirmed |
| G5 | API, cache/session, ordinary deployment validated; matched Strata, soak and speculative deployment pending |

## Current evidence and next action

- [LOCAL-EXECUTION-REVIEW.md](LOCAL-EXECUTION-REVIEW.md): executive findings, numerical investigation, upstream XTX comparison, benchmark/memory data, R01–R12.
- [KV-STREAMING-DESIGN.md](KV-STREAMING-DESIGN.md): capacity requirements, existing primitives, design, estimated memory and validation.
- [CONSOLIDATED-HANDOVER.md](CONSOLIDATED-HANDOVER.md): historical one-shot mission.
- [Local report](results/2026-12-13-local.md), [82 archived benchmark rows and compact logs](results/2026-12-13-logs/): authoritative local evidence, unchanged.
- [Deployment](../../deployment/rx9070/README.md): current guarded ordinary 16/32/64K only; historical 128K remains experimental. DFlash2 still experimental. Preserve existing config and no auto downloads.

Baseline: RX 9070 RADV gfx1201 16304 MiB board. Local GPU enumeration and storage paths omitted. Use the documented model first shard; reuse existing UD-Q4_K_XL shard2 symlink (IQ4_NL, [128,160003584], required 160003086), existing compatible Q8_0 DFlash2. Hashes and exact environment in local report.

Historical references: upstream base 1dae5ce5; original RX 9070 947a2c8 (294.57 t/s short DFlash2 functional smoke); prior handover 0da771e; corrected local implementation e8da13d. Preserve local rollback branches. The upstream XTX author reports same-width parity and accepted-prefix checks; no identical physical comparison on XTX here. RDNA4 is leading hypothesis, not confirmed root cause.

This update is documentation only. No engine implementation or new physical tests were performed. For current work follow the focused beta gates; the remaining capacity and correctness work belongs to the deferred experimental research program.

## P0 speculative verification remediation candidate

A scalar-reference control and opt-in scalar-arithmetic DeltaNet block/commit variant are implemented; see [DFLASH-RDNA4-PARITY.md](DFLASH-RDNA4-PARITY.md). Portable tests are not GPU parity. The actual source of the observed verifier failure remains unconfirmed. Existing fast block path remains default; do not promote DFlash2 until the strict verifier and end-to-end gates pass. No KV streaming or capacity implementation in this targeted round.

## 2026-12-14 — P0 validation and aggressive prefill implementation

The operator physically confirmed the e577e1b correction: 46 failing checks with parity disabled versus 29/29 passing accepted-prefix cases enabled, at batch32/16K and enabled at batch4096/32K with the same 23-token prompt. Corrected 326-token server workload at 32K/batch4096: 328.71 decode t/s, 1038.55 prefill t/s, 464/719 proposals accepted. 64K Hermes prompt: 20661 tokens, 3073.67 prefill t/s. See DFLASH-RDNA4-PARITY.md and [RDNA4-PREFILL-OPTIMIZATION.md](RDNA4-PREFILL-OPTIMIZATION.md). PF01–PF05 source changes and native 16384 batch support implemented; experimental kernels opt-in, hardware integration pending. No new physical test or throughput claim from this implementation. Prior ledger is historical where it conflicts with these results; mandatory full-context correctness/capacity remains open.

## 2026-12-14 — native 16K graph failure and explicit microbatch recovery

Operator log at 64K context / native16384 / checkpoint32768 shows repeated RangeError "temporary layout exceeds uint32" at Graph#alloc from Qwen4#combine, after graph slice recursion to a single layer; no memory plan or inference reached. HTTP /v1/models succeeds because graph is lazy; failed SSE has no completion timings. Missing /api/status and /metrics are unrelated unsupported endpoints. Implemented explicit CITRON_PREFILL_MICROBATCH=4096 with --prefill-batch 16384; server checkpoint span remains based on requested batch (or configured larger span). CLI and matrix use/report actual physical width. Native16K remains blocked; no automatic reduction, allocator range bypass, precision change or guard change. Source-only recovery; 9 portable tests/1132 assertions passed, integration tests added but local native execution pending. Restore validated default/128/64 kernels initially, then test aggressive candidates separately. Mandatory 128K/256K capacity unchanged.

## 2026-12-14 — measured prefill baseline and PF06–PF08

Physical server profiles confirm logical16384/physical4096 recovery, checkpoint32768, 2048 draft rows/one checkpoint, 64K capacity with DFlash2. wave2/64/32: 21030 fresh, 3417.32 prefill, 244.82 decode; wave2/128/64: 21085 fresh, 3633.99 prefill, 234.69 decode, 32/65 accepted; 361 fresh +21127 cached follow-up 676.98 prefill/198.50 decode. GPU full-batch sum 5640.753 -> 5108.910 ms; backbone 1168.982 ->960.855 and routed 1206.823 ->931.858. Retain larger tiles and wave2 as experimental performance baseline; 64/K32 rejected for current workload. Different prompts, no output hashes/extended numerical parity. Planned resident15247.92 MiB, not peak. PF06 direct operands, PF07 streamed grid unpack, PF08 16/8 prefill-only tail schedules implemented as independent opt-ins. Portable policy tests 4/86041 pass, device diagnostic Ruby syntax passes; full build and GPU validation pending. Earlier 1279.47 default control unexplained. See [PF06-PF08-OPTIMIZATION.md](PF06-PF08-OPTIMIZATION.md) for evidence, settings and integrated next execution. No native16K, active KV streaming or mandatory 128K/256K closure.

Final static integration review fixed a short-tail/state-transfer command slot collision: dedicated prefill modes25/26, native slots25, existing state transfers22/23 retained. Rebuild mandatory. No prior operator GPU evidence affected.

## 2026-12-14 — PF06–PF08 physical validation and benchmark failure remediation

Operator local suite: 58 Ruby tests/87843 assertions, 27 native GPU policy assertions, zero failures; 656 physical RDNA4 microtest comparisons byte-identical (8 backbone configurations, 648 routed comparisons). Combined live Hermes profile: 21138 fresh, 3442.70 prefill /193.89 decode, 32/89 draft acceptance; planned resident15249.26 MiB; full-batch backbone direct1113.595 ms and routed direct_stream1080.443 ms vs baseline960.855/931.858. Combined regresses; keep default operands/grid, wave2/128/64. PF08 observed mode16 in real request, not yet full state parity. PF07 independently unmeasured. Benchmark raw /v1/completions first baseline warmup returns HTTP500 generic Inference failed; no underlying stack supplied. Cannot attribute to recent changes or claim repaired. Restore pre-PF07 default grid GLSL body exactly (preprocessor normalized equality verified), preserve opt-in stream body. Request ID and typed Vulkan error, stage and command-mode context, log original exception; prefill actual dispatch schedule shared with portable checks incl scalar-only batch1. New raw greedy and JSON/SSE error integration tests added, not executed here. Portable tests actually run: 13 cases /87172 assertions, no failures, native compile/GPU integration pending. Rebuild mandatory; do not promote experimental kernels until strict parity. Mandatory 128K/256K still open.

## 2026-12-14 — PF08 P0 correction

Local recovery build/unit tests and 656 physical microtests pass. HTTP500 was workspace guard rejection with another server occupying GPU; stopping it restored inference. Controlled greedy baseline/PF07/old PF08 medians: prefill173.86/167.81/274.25; decode283.21/283.16/353.21; acceptance43.90/43.90/64.45%; PF08 text hash DIFFER. Prompt length not supplied; do not equate with 21K Hermes. Retire ordinary native16 tail mode25; mode26 now reuses parity-corrected eight-row verifier and all-accepted state commit in one command per group, no head, no new native/shader build. Same state-recording helper for speculative commit and PF08. Opt-in only, rejects incompatible graphs. New strict device parity diagnostic tests actual draft injection, KV/state/taps/full logits from same checkpoint. Portable 17 runs/87213 assertions pass, syntax check passes; new GPU parity and performance pending. See [PF08-CORRECTNESS.md](PF08-CORRECTNESS.md). No claim equivalent-workload 353 t/s or completed PF08; keep flag0 until physical gate. 128K/256K mandatory remains blocked.

## 2026-12-14 — PF08 physical evidence and HTTP operations

PF08 db6ecc2: 60/60 short/ring-boundary and 18/18 established long-history strict parity executions, 45 unique cases total; 23-token cyclic fixture, contexts32768/65536, physical4096. Greedy fixed-width HTTP 3 measured repeats baseline/PF08 prefill173.06/335.73 (+93.99%), decode282.71/281.22, acceptance43.90% both, 256 tokens each and matching rendered text. Live Hermes 21195 fresh prefill3680.19, decode40 at275.70; further 1577 output440.23 at85.30% and 7265 output404.84 at81.33%. Nonidentical workloads, not controlled decode gains. Conditionally close PF08 core; recommend opt-in for RX9070 test launcher only. Sampled/diverse prompts, cache/cancel stress and mandatory128K/256K remain open. HTTP monitoring added for missing /api/health,/api/status,/metrics and alias; portable5/60 passed; actual server integration pending local. See [HTTP-MONITORING.md](HTTP-MONITORING.md).

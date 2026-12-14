# DFlash2 support candidate — next PR

Status: **validated performance and deployment candidate; milestone closed, full support deferred.** Base `8a4e2af5f882690d111bd077285c3f22dbb4e30e`; immutable EX05 engine baseline `ce7f196d5b4deec28ed087a3cabdf45c7720d19e`. See [EX05 evidence](results/2026-12-14-ex05-baseline.md), [experimental tuning](EXPERIMENTAL.md), [model identity](MODEL-SETUP.md) and [ordinary beta scope](../release/BETA.md).

## Final disposition (PR #2)

Validated fixed-width DFlash2 + PF08 candidate: 535.75 tok/s over 4096 emitted synthetic tokens (99.17% acceptance), 318.16 tok/s on a 22,014-input/512-output agent fixture, and exact greedy token-ID parity. Single measured trials after warmup; workload-specific, not production certification. Five-repeat performance statistics, sustained HTTP, nondegenerate sampled token distributions, near-capacity fits, extended draft lifecycle/soak and live llama-swap switching remain deferred, not passed. Adaptive optimization, new kernels, native large batches and 128K/256K are separate research. Ordinary beta defaults, guards and publication gates are unchanged.

[Physical evidence and gate ledger](results/2026-12-14-dflash2-candidate.md) · [recommended default parameters](DFLASH2-PARAMETERS.md). The original full-support acceptance criteria below remain intact as future qualification requirements, not current milestone blockers. No inference-kernel changes are justified by the measured high-acceptance workload.

## Objective and scope

Qualify fixed width8 DFlash2 with corrected RDNA4 verifier and committed PF08 for RX 9070/Linux RADV, the exact pinned target/PLE/Q8_0 drafter, one active request, loopback API, greedy and sampled generation. Candidate capacity profiles: 16K, 32K, 64K using the previously measured 4096 physical microbatch. Current candidate smoke covers 16K/32K/64K allocations and inference; near-capacity and extended lifecycle checks remain deferred. Do not relax any memory guard, correctness requirement or existing ordinary policy. The new launcher is explicit opt-in and still passes `--experimental`. Do not remove that boundary or edit the ordinary release contract until the candidate gates and maintainer scope approval are complete. No 128K/256K or active KV streaming claim; adaptive remains separate greedy-only research until a measured advantage and its own coverage are established.

The historical 440.23 tok/s result was a 1,577-output live segment at 85.30% draft acceptance; the 404.84 tok/s result was a 7,265-output segment at 81.33%. They are observations, not independently matched sustained benchmarks. EX05's 22,014-input / 512-output matched PF08 smoke measured 3903.05 PP / 318.12 TG at 62.62% acceptance (one measured trial). It passed 103 strict cases but six follow-ups were inconclusive. Neither the higher live segment nor the matched smoke establishes general 440 tok/s throughput.

### Target and decision criteria

| Gate | Evidence required |
|---|---|
| C1 provenance | Clean candidate SHA, pinned target/PLE/draft hashes, driver/device, verified discrete GPU, unchanged submodules, portable/native CI |
| C2 exact greedy | Actual emitted token IDs (not merely rendered text hashes) equal across ordinary experimental-prefill control, fixed DFlash2 and fixed+PF08, on long and predeclared high-acceptance fixtures; full generation counts or explicitly record EOS. Stop on mismatch; never average divergent work. |
| C3 sustained speed | Five measured runs after one warmup, fresh uncached prompt, >=4096 emitted in each, >=80% draft acceptance in each candidate run, median >=440 tok/s on predeclared high-acceptance fixture. Record ranges, phases, exact IDs in direct engine and equal rendered output/count/finish in HTTP. A synthetic predictable fixture verifies only that workload; use the original historical prompt if available and freeze its hash before execution. Retain mixed long workload separately. |
| C4 sampled | Device-derived scalar target row after fixed anchor vs actual DFlash2.decode next-token draws (two positions, two temperatures, 4096 draws each). No same-seed identity requirement. Conservative total-variation bound, no observed token outside scalar filtered support, proposals/acceptance exercised. See limitations below. |
| C5 fit | Near-capacity fixtures for all candidate capacities, leaving room for output; board sampled headroom >=512 MiB, no Vulkan/guard failure; verify actual GPU mapping and no other inference resident. No instantaneous peak guarantee. |
| C6 service | API cache/reuse/edit/rewind/SSE, stop/UTF8/tool behavior, reasoning/penalties, cancellation/recovery, dedicated llama-swap switch and targeted soak on candidate profiles. Reuse EX05 evidence only where source/profile/behavior unchanged. Re-run affected tests, not all ordinary soak. |
| C7 integration | CI, privacy/tree guard, source-only dependency checks, maintainer review of any unresolved distributions, independent reference limitations and scope. No release publication or ordinary default change in this PR. |

C3 is a performance objective, not a requirement for all prompts to reach 440. A high-acceptance result alone cannot close correctness gates. If observed acceptance is below 80%, report that workload honestly; do not repeatedly select prompts after seeing rates. Early EOS is not a failure of inference correctness by itself, but cannot pass the sustained benchmark.

## Implementation

- `lib/citron/dflash_candidate.rb`: isolated, explicit EX05 environment, verified discrete Vulkan GPU selection, CLI, pinned model IDs, exact token digest and conservative statistical/throughput gates. Does not modify ReleasePolicy, tuning, verification kernels, DFlash2 decoding or ordinary launcher.
- `deployment/rx9070/serve-dflash2-candidate.rb`: guarded candidate launcher, loopback only, strips inherited CITRON_* overrides, fixed width8/confidence0.35/PF08, one session, 4096 MiB host cache. No auto-download. Verify hashes before using the profile.
- `diagnostics/dflash2-acceptance.rb`: uses the real server `PromptCache.generate` and `Server::Timings` for exact emitted-ID tests; separate HTTP path tests the actual service timing boundary and cache/stream/edit/rewind smoke. Single GPU sequentially. Only numeric evidence and hashes in the output; raw logs private. `--phase sample` exercises actual native target/draft and production DFlash2 decode on frozen checkpoints. `--phase profile` reuses existing width8 GPU timestamps and strict verifier separately from throughput measurements.
- `test/dflash_candidate_test.rb`: portable tests of GPU rejection, environment isolation, exact ID hashes, speed gates and statistical failure/inconclusive handling.

## Local execution

Stop other GPU engines. Use the existing native/shader build if its sources and pins match. No native changes in this PR. Set `MODEL`, `DRAFT`, `LONG_PROMPT` to absolute local paths (the previous actual 22,014-token fixture is appropriate for 64K). If the original historical high-acceptance prompt is available, use its actual preformatted bytes. Otherwise the committed synthetic fixture below is a predeclared alternative and must be reported as such. Do not add private prompt bytes or logs to Git.

```sh
HIGH_PROMPT=diagnostics/fixtures/dflash2-high-acceptance.prompt
ruby diagnostics/dflash2-acceptance.rb \
  --model "$MODEL" --draft "$DRAFT" --long-prompt "$LONG_PROMPT" \
  --high-prompt "$HIGH_PROMPT" --context 65536 --phase benchmark \
  --repeats 5 --limit 4096 --output dflash2-token-benchmark.out
```

The runner verifies the actual RX 9070 Vulkan index from `vulkaninfo --summary`; pass `--gpu N` only if needed. It identifies an unambiguous AMD discrete DRM board for sampled memory counters; in a multi-board system pass `--drm-card` and independently verify it is the same physical board. It refuses a board already above 1 GiB idle VRAM. Report files are exclusive-create and mode 0600. `--dry-run` checks options only. `--repeats 1 --limit 512` is a smoke, not a C3 result. An existing file is never overwritten.

After exact direct token parity passes, run the HTTP and sampled phases (separate outputs, or use `--phase all` with a new output to run them sequentially):

```sh
ruby diagnostics/dflash2-acceptance.rb \
  --model "$MODEL" --draft "$DRAFT" --long-prompt "$LONG_PROMPT" \
  --high-prompt "$HIGH_PROMPT" --phase http --output dflash2-http.out
ruby diagnostics/dflash2-acceptance.rb \
  --model "$MODEL" --draft "$DRAFT" --long-prompt "$LONG_PROMPT" \
  --phase sample --samples 4096 --output dflash2-sampled.out
```

Direct benchmark captures emitted IDs from the server inference core before HTTP output filtering. HTTP independently checks rendered hashes, actual counts, finish reason, cold-cache counters and service readiness. Warmup is excluded from medians; graph construction may occur at warmup. One token digest per run, no text, token IDs or raw sample counts in the report. Rates measured using the server's timing boundary (after first token); direct rates exclude text serialization and network overhead. The HTTP phase is required to compare the historical service observation. A `REVIEW_REQUIRED` exit (2) is intentional; the runner does not automatically certify or publish support. Exit 1 is blocked; 130 interrupted. Inspect private logs locally for exact exceptions.

For 16K and 32K, use appropriate distinct frozen near-limit raw prompt files and the matching `--context`, `--limit` (e.g. 256 tokens); record actual prompt+output capacity. Near-limit cases need separate fixtures, not cyclic extension or silent truncation. The long 22K fixture cannot fit 16K. The launcher supports only candidate capacity choices 16384/32768/65536; physical fit is not established by selecting a number. For 64K use a genuine near-capacity fixture as an additional run. Use existing API/soak/llama-swap tools for remaining C6 checks, adapted to draft-enabled expectations; the ordinary-specific swap smoke must not be misreported as a candidate test.

```sh
ruby deployment/rx9070/serve-dflash2-candidate.rb \
  --model "$MODEL" --draft "$DRAFT" --context 65536 --port 8083
```

## Sampled equivalence method and limits

At positions 41 and 8190 in the same long raw fixture, prefill the original token sequence, inject actual retained draft taps, snapshot target recurrent/PLE and draft ring, and fix the following original token as anchor. A scalar device step after that anchor supplies the filtered top-20 distribution. Rewind to the same checkpoint for each independent seed and call the actual DFlash2 decoder with two emitted-token limit. Compare the second token conditioned on the fixed anchor; group all EOG IDs because the production decoder stops before emitting them. No text proxy. Count proposals/accepted; zero exercised acceptance leaves the check inconclusive. Penalties off, top-p0.95/min-p0, temperatures0.7 and1.0. The fixed anchor cannot be EOG. Use actual samples, not host resampling from saved rows.

For each distribution with k positive-support categories and n independent draws, empirical TV = half L1. A conservative simultaneous radius is sqrt((k ln 2 + ln(1/alpha))/(2n)), alpha=0.0125 per test (Bonferroni family alpha 0.05 for four comparisons). Proposed practical tolerance TV=0.10: pass only if upper bound <=0.10; fail if lower bound >0.10 or any emitted ID outside the scalar support; otherwise inconclusive. This is an acceptance criterion for selected conditional distributions, not universal sampled equivalence, full-vocabulary numerical equality, phase/penalty coverage or CPU/GPU quality certification. 4096 draws are a starting point, not a guarantee of statistical power. No tolerance relaxation if a mismatch occurs. Longer multi-step sampled, nonzero penalty and reasoning-temperature transition checks remain explicit C6 follow-ups.

## Performance analysis and optimization sequence

EX05 PF08 long phase breakdown: target verification 11.294 ms/round (83.07%), injection/draft 2.296 ms (16.89%), commit 0.006 ms (0.04%). At the same 13.596 ms/round, sustaining 440 tok/s needs about 5.98 emitted tokens per round, compared with the measured 4.33; higher acceptance can plausibly achieve this without a kernel change. This is an approximate calculation using recorded phase times, not a prediction or proof. Acceptance is not the same as accepted tokens per round; confidence cutoff and width occupancy matter. First measure full-length matched high acceptance, then isolate target verification if still slow. Never increase speed by relaxing state/row parity.

```sh
ruby diagnostics/dflash2-acceptance.rb \
  --model "$MODEL" --draft "$DRAFT" --long-prompt "$LONG_PROMPT" \
  --phase profile --output dflash2-verifier-profile.out
```

The profiling phase runs the existing strict accepted-prefix verifier with PF08 off (split reference graph is incompatible), width8 timestamps, not the HTTP throughput loop. Inspect per-kernel timing and actual dispatch mix before proposing a narrowly targeted kernel optimization. No speculative wider-than-eight schedules, no new precision/quantization, no unsafe memory tricks. Repeat affected parity and matched benchmarks after any such change. Preserve frozen EX05 source as fallback.

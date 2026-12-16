# Citron-RDNA4 — experimental Hermes long-context baseline

**Decision, 2026-12-16:** Freeze the working 128K Hermes profile and commit the HTTP remediation with its two regression suites. Keep 256K as a separate experimental launcher. No further EX06 synthetic benchmarks are required for the closed static-context milestone. This document supplements [HTTP remediation](HERMES-128K-REMEDIATION.md) and [EX06 closure evidence](EX06-PR-CLOSURE.md).

## Scope and provenance

- RX 9070 (RADV GFX1201, Vulkan GPU index 1), 16,304 MiB reported board VRAM; original two-shard Qwen4-35B-A3B GSQ-RCO IQ3_XXS target with matching PLE and DFlash2 Q8_0 draft. The December 16 log identifies RADV driver value 109060100, API 1.4.354, Ruby 3.3.8 and WEBrick 1.9.2.
- EX06 PR #3 merged before HTTP remediation. HTTP patch reviewed against main `d27d2aefbbf9e2d382a61e6e23c3c4c38b4da86c`; the December 16 local run did not record the full tree or model hashes. Do not equate this base SHA with a verified final local commit. Historical model hashes are in EX06-PR-CLOSURE.md.
- Evidence: maintainer-reported December 14–15 EX06 validation and December 16 Hermes trace (five completed real inference requests). Raw logs, local paths, prompts and credentials remain local. The unit-test throughput messages use mocked inference and are not benchmarks.
- Frozen local 128K launcher SHA256: `d59c773022d5017938924aee030d25b6fbe85d6a0aea5e326752c34d2d8fe84e`. Keep the local executable outside public source; retain the reproducible settings below. 256K candidate launcher SHA256: `68181ff9c4238266351b43c28fcd8e579079114419242d219d72bd9cf134c6ff`.

## Frozen 128K and separate 256K profile

| Parameter | 128K Hermes frozen | 256K Hermes candidate |
|---|---:|---:|
| Context (total tokens) | 131072 | 262144 |
| Physical/requested prefill batch | 1024 | 4096 |
| DFlash2 width / confidence | 8 / 0.0 | 8 / 0.0 |
| Adaptive verification | off | off |
| Temperature default / top-k | 0 / 20 | 0 / 20 |
| Reasoning / seed | high / 42 | high / 42 |
| Presence / repetition penalty | 0 / 1 | 0 / 1 |
| VRAM planning cap (MiB) | 16000 | 16000 |
| Runtime guard and reserve (MiB) | 512 | 512 |
| Sparse planning allowance (MiB) | 256 | 256 |
| GPU payload ceiling (MiB) | 15232 | 15232 |
| Host K/V policy / budget (MiB) | minimum / 4096 | minimum / 4096 |
| Host prompt-cache budget (MiB) | 4096 | 4096 |
| Cache sessions / checkpoint interval | 1 / 8192 | 1 / 8192 |
| Reusable tails / committed short tails | 1 / 0 | 1 / 0 |
| Delta / backbone / routed | wave2 / 128 / 64 | wave2 / 128 / 64 |
| Operands / grid | default / default | default / default |
| Delta parity / DFlash verify | 1 / block | 1 / block |
| Host staging / memory trace / phase telemetry | 1 / 1 / 1 | 1 / 1 / 1 |

No forced reasoning temperature; per-request sampling can override defaults. Experimental mode required; use an explicit model alias only when needed for the actual client model identifier. Preserve trusted-network/proxy restrictions on unauthenticated HTTP. Launch only one of these profiles at a time (same GPU and endpoint). The 256K profile is derived from the tested physical 4096 EX06 profile and current 128K Hermes settings; the 16000 cap plus checkpoints is not yet measured on the 256K HTTP path. Do not claim validation by analogy. The historical 256K synthetic run used 16304 MiB budget, no prompt-cache checkpoints, and no host prompt-cache budget. The smaller 16000 planning cap is deliberately conservative and expected to spill another ~304 MiB versus that matched fixture; exact planning varies with graph shape and sampling.

## Findings and dispositions

| Finding | Evidence / disposition |
|---|---|
| Planner/runtime memory gap | Earlier 256K minimum-spill plans left no overhead beyond reserve; ordinary allocation shortfall ~98 MiB, DFlash2 ~121 MiB. EX06 adds 256 MiB planning allowance; guard preserved. |
| GPU hard recovery | Kernel recorded graphics-ring timeout and successful ring reset. Serialized sparse bulk-prefill plus memory correction subsequently passed native 4096. Underlying timeout cause not independently isolated; no watchdog relaxation. |
| 128K Hermes API compatibility | Nullable assistant reasoning_content/tool_calls, optional request fields, penalty alias validation and context-length diagnostic defects reproduced and fixed. Precise initial Hermes incident cause remains unknown because original failing request/exception is absent. |
| Prompt reuse | Original benchmark launcher disabled checkpoints. Restoring 8192-token checkpoints and 4096 MiB host cache materially reduces fresh prompt work in reported Hermes run. |
| Startup port conflict | Initial startup rejected because endpoint already in use; next startup succeeded. Do not start both profiles concurrently. |
| Connection resets | 29 WEBrick ECONNRESET messages in supplied trace, including between completed requests. Peer-side source/impact not established; no corresponding Vulkan OOM/device-loss trace. Keep investigation separate. |
| Memory visibility | Existing memory trace reports planning and allocation inputs. Board peak per HTTP request, deallocation totals and request-correlated memory lifecycle not yet instrumented. |
| DFlash efficiency | Real acceptance varies substantially. Preserve fixed width/zero cutoff/greedy defaults now; confidence/adaptive and RDNA4 cost-model tuning deferred. |

## Local HTTP regression evidence

Patch applied and diff check reported no errors. Request policy: 7 runs, 37 assertions; HTTP handler: 5 runs, 28 assertions. Total 12 runs, 65 assertions, zero failures/errors/skips. Mocked 131071-token prompt accepted with one token room; 131072-token input rejected. Native GPU inference was not exercised by those tests. Actual Hermes HTTP run subsequently completed five requests with one logged graph bind. No reported allocation failure or device loss in this excerpt. This establishes operation with allocated 128K context, not a near-capacity real Hermes prompt.

## Real Hermes benchmarks (December 16)

| Request | Prompt tokens | Fresh | Cached | Output | Prefill tok/s | Decode tok/s | Draft acceptance | Prefill wall ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| R1 | 20715 | 20715 | 0 | 41 | 3202.04 | 261.61 | 47.14% | 6469.303 |
| R2 | 20581 | 4197 | 16384 | 360 | 2855.75 | 180.66 | 25.80% | 1469.653 |
| R3 | 31888 | 11308 | 20580 | 23751 | 2258.24 | 286.81 | 47.91% | 5007.427 |
| R4 | 55736 | 23849 | 31887 | 185 | 3077.52 | 175.43 | 24.43% | 7749.398 |
| R5 | 55979 | 56 | 55923 | 279 | 239.09 | 214.21 | 37.18% | 234.211 |

Total fresh 60125; reused 124774 of 184899 prompt tokens (67.48%); generated 24616. Aggregate accepted/proposed 18884/40194 (46.98%). R3 emitted 23751 tokens at 286.81 tok/s (~82.8 s decode); its recorded verify phase was 69902.716 ms of ~82523.247 ms speculative phase sum (84.7%). R5 reused 99.90% of prompt; low short-tail throughput is not evidence of a bulk prefill regression. The maximum observed prompt was 55979 tokens; largest observed prompt-plus-output was 56258 tokens (R5). These are non-matched real agent requests; do not average them as a controlled benchmark.

### Memory evidence

Logged plan: target 15034.17 MiB (weights 13373.37); workspace 137.56; draft 298.73; resident 15230.46; host selector 242.50; K/V payload 1440; host K/V 240; overhead allowance 256. Final device-local allocation before draft: usage 15698186240 bytes, requested 313243712, budget 17022586880. Estimated usage after this allocation 15269.69 MiB and available 964.31 MiB, ~452.31 MiB above 512 MiB guard. This is a derived heap estimate, NOT a measured board peak. Host selector, PLE page cache and checkpoint RAM are distinct from the host K/V budget; monitor actual RAM/GTT if needed.

## Historical EX06 synthetic benchmarks (retained; no reruns)

| Allocated context / actual workload | Mode / physical batch | Prefill tok/s | Decode tok/s | Note |
|---|---|---:|---:|---|
| 64K / ~8195 input, 32 output | Ordinary resident / 4096 | 3296.38 | 164.00 | V3 smoke; short fixture |
| 64K / ~8195 input, 32 output | DFlash2 resident / 4096 | 3108.43 | 547.40 | V3 smoke; short fixture |
| 128K / near capacity, 256 output | Ordinary resident / 1024 | 3422.10 | 161.38 | Reserve 768 MiB |
| 128K / near capacity, 256 output | DFlash2 resident / 1024 | 3416.56 | 434.53 | Reserve 512 MiB, peak 15579.56 MiB |
| 256K / near capacity, 256 output | Ordinary minimum / 1024 | 2489.68 | 149.09 | Remediated |
| 256K / near capacity, 256 output | Ordinary minimum / 4096 | 2351.81 | 147.41 | Remediated |
| 256K / near capacity, 256 output | DFlash2 minimum / 4096 | 2166.91 | 371.55 | Remediated |
| 256K / 258048 input + 4096 output | Ordinary minimum / 4096 | — | 148.86 | Final focused closure |
| 256K / 258048 input + 4096 output | DFlash2 minimum / 4096 | — | 415.31 | Final focused closure |

Final focused pair: identical generated-token hash `5b1761e8129ad8ac4ffa429c5ccd545216d4400132ef7f05f9684d879509e4a1`; ordinary/DFlash2 worker wall 141.49/134.58 s; peak VRAM 15637.01/15658.53 MiB; unused 666.99/645.47 MiB; host K/V 1328/1872 MiB. Decode speedup 2.79x; total wall improvement 4.88% on this specific cyclic fixture. Native 4096 verified (62 full-width generation-prefill dispatches). Independent 256K resident reference remains BLOCKED, not waived as a numerical pass; release_certified:false. Cross-batch top-1 and generation token IDs matched, but candidate-logit hashes differed between 1024 and 4096; magnitude unknown. Static host backing is not dynamic K/V streaming. See prior EX06 closure for full evidence and hashes.

## Acceptance and next actions

P0: freeze 128K launcher unchanged; commit the HTTP remediation and this evidence with compliant GitHub noreply author and committer. Verify source diff and required repository CI; do not repeat completed tests or claim the remote commit already exists. Do not commit raw private logs or local filesystem paths. Keep ordinary beta release scope and defaults unchanged. Only one real 256K agent request is needed to check the new launcher's intended usage, if the maintainer wants to exercise it; no benchmark matrix. Start with 220K total formatted input or less if reserving ~32K for output; account for tool schemas, history and template. PDF size does not determine token count; extract text and count using model tokenizer. Direct PDF/multimodal attachment is not supported by Citron's text API. Client-side extraction may be possible; do not assume Hermes includes all text.

P1 (deferred from freeze): classify socket resets; opt-in request-correlated memory lifecycle and peak VRAM/GTT; graph reuse/rebind reason; allocation result/shortfall and cleanup totals. P2: workload-aware DFlash2 tuning, access-aware KV placement and dynamic streaming. Independent reference, sampled parity, lifecycle stress, native 8192/16384 and production certification remain separate. Do not lower the reserve, change kernels or repeat EX06 solely to close this HTTP remediation.

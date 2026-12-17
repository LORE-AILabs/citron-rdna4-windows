# Beta release status — 2026-12-14

**EX06 experimental static long-context milestone (not a beta gate):** Maintainer-reported near-capacity 128K/256K ordinary and DFlash2 inference, native physical 4096, rollback, and matched 4096-output greedy parity passed. The final 256K run achieved 148.86/415.31 tok/s ordinary/DFlash2 decode, with the 512 MiB reserve satisfied. Independent reference remains BLOCKED; production certification, native 8192/16384 and dynamic streaming are deferred. Hardware acceptance is complete for the reduced scope; final committed source identity, public history and CI remain merge gates. See [PR closure evidence](../rx9070/EX06-PR-CLOSURE.md).

**DFlash2 candidate milestone:** Validated fixed-width DFlash2 + PF08 candidate: 535.75 tok/s over 4096 emitted synthetic tokens (99.17% acceptance), 318.16 tok/s on a 22,014-input/512-output agent fixture, and exact greedy token-ID parity. Single measured trials after warmup; workload-specific, not production certification. Five-repeat performance statistics, sustained HTTP, nondegenerate sampled token distributions, near-capacity fits, extended draft lifecycle/soak and live llama-swap switching remain deferred, not passed. Adaptive optimization, new kernels, native large batches and 128K/256K are separate research. Ordinary beta defaults, guards and publication gates are unchanged. [Evidence](../rx9070/results/2026-12-14-dflash2-candidate.md).

**EX05 only:** the successful experimental source `ce7f196d5b4deec28ed087a3cabdf45c7720d19e` was frozen and merged in PR #1. See [physical baseline](../rx9070/results/2026-12-14-ex05-baseline.md), including matched single-run rates, 103/103 strict executions and six inconclusive follow-ups. No ordinary beta gate is closed by this experimental result; ordinary defaults and publication status are unchanged.

**BLOCKED — 0.1.0-beta.1 candidate; no publication.**

## 2026-12-17 PR #11 review follow-up

The ChatGPT quick review of PR #11 (`d7cfaf089086b06f7c7e0b7b65f83d5ec2b736b0`) was checked against WEBrick 1.9.2 and the server implementation. Findings CR01–CR06 were validated; probing the missing malformed-framing coverage also found that bad chunk framing and truncated bodies previously returned HTTP 500 through the generic inference rescue.

PR branch changes: oversized streamed bodies return a limit-derived HTTP 413 with code `request_too_large`; malformed/truncated/slow body reads return client errors (400/408) and close the connection; the raw body reference is cleared after JSON parsing; real-socket tests cover both completion routes, exact-limit chunked bodies, malformed framing, eight connection slots recovering after disconnect, and slow-upload timeout recovery; `ext/citron/langfix.rb` enforces the pinned LangFix v4 SHA-256 `5c9126410c4134b38753d3323f0c6848a629fd6fe8ffd919613f4fcbe8b5045b` and docs record it; native CI LFS remains issue #9.

Validated: `ruby -Itest test/server_test.rb` (21 runs, 201 assertions), `ruby -Itest test/hermes_http_test.rb` (5 runs, 28 assertions), `rake policy_test`, `JOBS=8 rake release_check`, `ruby diagnostics/check-public-tree.rb`, `git diff --check`, and LangFix extraction with the pinned checkpoint. Measured local 16K/32K/64K text fixtures produced completion/chat JSON bodies of 82,445/167,417/336,047 bytes and 92,897/177,869/346,499 bytes with 32 tool definitions, well below 128 MiB; the limit is therefore unchanged. The 8×128 MiB theoretical raw-body exposure (JSON/tokenization before the inference slot lock) and eight-slot slow/long-client health starvation remain documented beta limitations pending a separate aggregate-budget design.

Physical RX 9070 API smoke passed on commit `dbc4978ea9486b0105f4491846b0144eea02f52e` (RX 9070 Vulkan GPU 1, matching RX 9070 DRM sysfs card, verified model shard SHA-256 `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033`, model alias `qwen4-35b-a3b-rdna4`, draft disabled): sequential ordinary `serve-ordinary.sh` profiles 16K/32K/64K (batch 32/4096/4096) each passed `diagnostics/rx9070-api-smoke.rb` and `diagnostics/beta-api-smoke.rb`, with `/api/status` confirming the configured context, `graph_ready=true`, `busy=false`, and `draft_enabled=false`; total smoke time was about 31 seconds. Evidence is in ignored `build/beta-evidence/20261217T024832Z-smoke-dbc4978`. The longer 16/32/64K matrix plus 30-minute/50-request soak acceptance run was stopped at the maintainer's request before soak; the maintainer will run the full soak before final beta release. Final-candidate 30-minute soak, exclusive llama-swap switching, clean-checkout/native CI, and final-candidate physical matrix remain required.

Reviewed source: 81dd3bd73f3f4edd7136d38533dc762c710d8f3c; [portable and native CI passed](https://github.com/tmasabari/citron-rdna4/actions/runs/49289371172). The new release-closure tooling changes deployment and diagnostics only. Physical results below were reported by the maintainer on the same inference implementation; exact runtime source/model hashes were not captured in the later supplied excerpts. Do not represent them as a complete immutable-candidate run.

| Gate | State |
|---|---|
| R0 | Partial: independent sanitized reachable history; historical unreachable objects require hosting-side review |
| R1 | Reviewed-SHA CI passed; clean-device install and new candidate CI pending |
| R2 | Blocked: six selected final-position scalar/batch top-1 comparisons passed; historical CPU/GPU 21/23 unresolved, logits differ; diverse production-path/CPU comparison pending |
| R3 | Physical near-limit and 4096-output benchmarks previously passed; two controlled planner rejections/fresh-process recoveries passed with exact output parity. Actual same-process allocation failure not tested |
| R4 | 16/32/64K API smoke passed on `dbc4978`; historical 32K/64K API smoke and enhanced 64K soak passed; final-candidate 30-minute soak and exclusive llama-swap switching pending |
| R5 | Source-only dependency root notices reviewed, prior CI passed; final candidate source/checksum, CI and privacy verification pending |
| R6 | Blocked until mandatory gates close and maintainer explicitly approves publication |

## Physical evidence summary

- Ordinary 16K/32K/64K near-capacity medians: 920/167.322, 3776.2/165.606, 3779.0/164.348 prefill/decode tok/s respectively. 21808 input / 4096 output: 3761.1/167.154 tok/s. Historical physical runs; raw evidence stays local.
- Exact synthetic 23-token fixture SHA256 `328338bc8cdcf1289572c30eb3f432b02e05f3c2ff104d2a511b62ee7ccf3c40`. Nine physical probes at lengths 23, 33, 4097; six final-position top-1 comparisons agree. Minimum top-20 overlap 17/20, maximum common-logit delta 1.37077; not byte-identical. 4097-token cyclic fixture dispatched 4096-wide. Does not resolve the CPU-reference discrepancy or production greedy parity across all positions.
- Artificial 512 MiB planner budget rejected; normal baseline and fresh-process recovery produced nonempty identical text in two independent runs. Not a live same-process Vulkan allocation test.
- Ordinary 32K and 64K both passed cache/edit/rewind and monitoring/API smoke; status confirmed draft disabled. Both reused 31/32 prompt tokens; cold/warm prefill 139.02/7.65 ms (32K), 131.34/7.63 ms (64K). Short requests, not sustained performance benchmarks.
- 64K enhanced soak: 1805.81 seconds, 843 completed requests, 844 started, 0 failed, 1 intentional cancellation, 281 samples. All sampled graphs ready, idle, zero queue, ordinary mode. Sampled VRAM 15518420992 bytes and GTT 292319232 bytes unchanged; RSS range 164488 KiB, late median growth -2912 KiB. Cold/warm greedy parity passed throughout. No observed progressive leak in this short-prompt, two-session workload; not sustained full-context inference or a universal leak proof.

See [physical report](FINAL-VALIDATION.md), [benchmark](../../benchmark.md), [closure procedure](CLOSE-RELEASE.md), [mandatory contract](BETA.md). DFlash2/PF08/128K/256K and active KV streaming remain experimental/deferred. No numerical threshold relaxation or unsupported performance claim.

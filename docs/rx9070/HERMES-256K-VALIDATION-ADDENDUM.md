# Hermes 256K server validation — 2026-12-16

## Provenance and status
Maintainer-provided terminal log from 2026-12-16, server started 20:09:43 local time.
Local main commit `167ccee` ("Fix Hermes HTTP compatibility and freeze validated 128K baseline"): seven files, +334/-5. Author/committer checks passed; public history guard passed for 24 commits. Remote push/CI not established by this log. Prior 128K baseline is preserved.

## Configuration
RX 9070 RADV GFX1201; driver integer 109060100; Vulkan API 1.4.354. Original Qwen4 35B A3B GSQ-RCO IQ3_XXS target, two GGUF shards. Context 262144, physical/requested batch 4096, DFlash2 width 8, confidence 0.0, checkpoint interval 8192, reusable tails true. Launcher planning budget 16000 MiB and reserve 512 MiB per previous configuration; trace corroborates payload ceiling of 15232 MiB with 256 MiB allowance. Actual request sampling temperatures not reported. No model hash verification in this run.

## Measured request results

| Request | Total prompt | Fresh | Cached | Output | Prefill t/s | Decode t/s | Proposed | Accepted |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 20701 | 20701 | 0 | 203 | 3532.33 | 200.26 | 469 | 138 |
| 2 | 26998 | 6092 | 20906 | 362 | 2490.94 | 178.56 | 931 | 231 |
| 3 | 29301 | 1939 | 27362 | 283 | 2062.25 | 223.30 | 567 | 204 |

Totals: 77000 prompt tokens across requests, 28732 fresh, 48268 cached (62.69%); 848 emitted tokens; 573 accepted / 1967 proposed (29.13%). Maximum actual prompt 29301, not 262144. First request used five full 4096-token dispatches. Subsequent requests used smaller tails and reused cached prefixes. No reported GPU inference failure in this excerpt.

## Memory (MiB)
Weights 13373.37; target 16538.89; workspace 570.20; draft 298.73; total KV payload 2880; host KV 2176; planned resident payload 15231.82; host selector 242.50; planning allowance 256. Host KV is 75.56% of total KV payload (includes pooled index). This is static backing, not dynamic streaming.

Last device-local allocation trace: heap usage before 15712165888 bytes, requested 313243712 bytes, heap budget 17022513152 bytes. Estimated post-allocation usage 15283.02 MiB; remaining budget 950.91 MiB, or 438.91 MiB above the 512 MiB reserve. This is an estimate from the final allocation, not measured peak or continuous telemetry. No guard rejection, Vulkan OOM or device loss is reported.

## Comparison and interpretation
Historical 128K Hermes profile: five completed requests, maximum prompt 55979, maximum prefill 3202.04 t/s, maximum decode 286.81 t/s (23751 output tokens), aggregate cache reuse 67.48%. Different prompts, lengths and acceptance rates prevent controlled speedup conclusions. Previous 256K synthetic EX06: 258048 input + 4096 output, ordinary 148.86 and DFlash2 415.31 t/s, exact greedy parity. This server run adds HTTP/multi-turn evidence but not near-capacity HTTP certification.

## Remaining issues and disposition
27 WEBrick ECONNRESET errors at socket eof?; three inference requests complete despite errors. Source of resets not established; do not suppress errors blindly or classify as GPU OOM. No continuous VRAM/GTT samples. Keep frozen 128K and separate experimental 256K profile, retain guards. No additional EX06 benchmark matrix. If near-capacity Hermes behavior needs validation, use one real large text/document task, inspect actual submitted prompt token count, and reserve generation/system/tool headroom. Hermes file tools may read only chunks, so a large file alone does not prove a large model request. Independent reference, sampled parity, full HTTP lifecycle, dynamic KV streaming and production certification remain deferred.

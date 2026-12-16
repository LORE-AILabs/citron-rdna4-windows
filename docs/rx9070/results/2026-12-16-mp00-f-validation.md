# MP00-F validation and MP00-G disposition — 2026-12-16

Status: **MP00-F validated in isolation; MP00-G decision: retain L0, freeze L2 SoA; MP01 is not justified by current evidence.** No production tensor layout, ordinary default, memory guard or beta gate changed.

## Validated tree and environment

- Validated engine tree: `0a45d675949d7035015ec6bc339eff17a6b95c62` (merge of `origin/main` `723a937` into the MP00 research branch). Post-rebase engine commit `574cb17` has the identical tree; only commit identity metadata and ancestry changed.
- Host tools: Ruby 3.3.8, shaderc/glslc 2026.1-1, glslang 16.1.0, SPIR-V Tools v2026.1, Mesa RADV 26.2.4, Vulkan 1.4.354.
- GPU: AMD Radeon RX 9070 (RADV GFX1201), selected as Vulkan GPU index 1. Pinned submodules: llama.cpp `7258196bf3df9cd7d78e8a00111f5412cf8c55da`, qwen4-langfix `437916421358627f2f0c8b4d43002bdb8feaa6a9`.
- Target/PLE/draft hashes matched the documented artifacts: target `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033`, PLE `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4`, Q8_0 draft `7edcdaf1c20aa629e2638fbde50310db5f560aa3dabb863cddf47e7bd185ef18`.
- Raw logs and manifests stayed under the ignored `build/mp00-validation/` directory.

## Host, build and shader results

| Check | Result |
|---|---|
| `ruby test/iq3_soa_test.rb` | Pass: 5 runs, 8952 assertions, 0 failures/errors/skips |
| `JOBS=8 rake compile` | Pass: native extension, 97 production shaders and IQ tables built |
| `JOBS=8 rake policy_test` | Pass |
| `JOBS=8 rake test` | Pass: all 32 Ruby test files, including the main-branch Hermes HTTP/policy tests |
| `JOBS=8 rake release_check` | Pass: public-tree check, top-level SPIR-V validation, `bin/citron --version` (`0.1.0-beta.1`) |
| Diagnostic shader variants (`threads 128/256 × SOA off/on`) | Pass: 4/4 compiled and `spirv-val` clean |
| Fail-closed guard checks | Pass: 7/7 invalid compile combinations rejected (SOA without diagnostic opt-in, SOA with stream-grid, unsupported threads, and SOA with expert-tile, expert-pairs, DFlash-head or partial-window variants) |
| Full production SPIR-V validation | Pass: all 97 `build/*.spv` and all 90 `build/workspace/*.spv` validated for Vulkan 1.3 |
| Production shader equivalence vs `origin/main` | Pass: 187/187 compiled production artifacts (97 top-level + 90 workspace) have identical SHA-256 hashes when compiled from main and research sources; SHA-256 manifests/diff saved locally |

## GPU diagnostic: parity and performance

Command shape:

    CITRON_GPU=1 ruby diagnostics/mp00-soa-projection.rb --gpu 1 --model "$CITRON_MODEL" --rows 512 --repeats 7
    CITRON_GPU=1 ruby diagnostics/mp00-soa-projection.rb --gpu 1 --model "$CITRON_MODEL" --rows 4096 --repeats 7

- Each run produced 24 JSON records = **12 paired L0/L2 comparisons** across width 32/16/8 and threads 128/256. Comparisons for shape `K=2048,N=512` repeat across the two runs and are not 24 independent configurations.
- Every case ran on the RX 9070/gfx1201 target with the 512 MiB guard.
- Maximum relative L2 error against the CPU GGML-dequantization/double-dot oracle: **8.3513e-08** (gate `< 0.002`).
- L0 and L2 outputs were byte-identical at identical width/threads in every comparison (`actual == refs[[width,threads]]`).
- Model census: 10 IQ3_XXS expert tensors, shapes `[512,2048,256]` × 4 and `[2048,512,256]` × 6. `--rows 512` covered a 512-row partial window plus full `K=2048,N=512`; `--rows 4096` covered both full expert shapes.

Full-shape (`--rows 4096`) latency change of L2 relative to L0 at matched geometry (positive = L2 slower):

| Shape | w32/t128 | w32/t256 | w16/t128 | w16/t256 | w8/t128 | w8/t256 |
|---|---:|---:|---:|---:|---:|---:|
| K=512, N=2048 | -22.2% | +8.3% | +7.8% | +4.3% | +9.4% | +12.0% |
| K=2048, N=512 | +8.3% | +7.7% | +15.2% | +13.4% | +20.9% | +19.5% |

- `--rows 512`: L2 regressed in **12/12** paired comparisons (median +9.40%).
- `--rows 4096`: L2 regressed in **11/12** paired comparisons (median +8.82%); the sole faster point is the `K=512,N=2048,w32,t128` configuration (-22.2%).
- Combined across both runs: **23/24 paired comparisons regressed**. Allowing each layout its best measured configuration, L0 still wins both full shapes: `K=512,N=2048` 3.60 µs vs 3.84 µs (+6.67% L2 regression), and `K=2048,N=512` 3.88 µs vs 4.20 µs (+8.25% L2 regression).
- Scope limits: these are 3–7 µs warm repeated projection measurements on a 392 KiB expert matrix (about 1,048,576 weights). They are not DRAM-saturated, not multi-expert, not end-to-end inference, and do not include generated-ISA/register/occupancy counters. L2 also re-derives compact-style sign metadata from the raw auxiliary field inside the shader, while L0 uses pretransformed metadata, so layout-only isolation is incomplete. The model is mixed-quantization; IQ3_XXS is only 10 tensors (about 980 MiB of the reported ~13.4 GiB weight plan), not necessarily 7.3% of runtime.
- MP00-G threshold (`>=10%` ordinary or `>=15%` verification microkernel improvement) was not met.

## 256K launcher smoke

The existing 256K launcher was run unchanged against this research build (server stopped after the smoke):

- Configured context `262144`, prefill batch `4096`, DFlash2 width `8`, confidence `0.0`, checkpoint span `8192`.
- `/health` returned 200, `/v1/models` listed the model, `/api/status` reported `context_size: 262144`, `draft_enabled: true`, `graph_ready: true`, `last_outcome: completed`.
- One greedy completion (`max_tokens: 8`) returned HTTP 200, content `ok`, 30 prompt tokens and 1 completion token, with one speculative round (7 proposed, 2 accepted). Server shut down cleanly and port 8082 was closed.
- This confirms launcher/build regression behavior only. It does not test full 256K prompt processing, near-capacity generation, long-context KV correctness, sustained throughput, memory stability, or L2 SoA in the server (the server remained on L0). The response's `emitted_per_round: 0.0` telemetry should be documented/tested separately; it is not classified as an inference defect.

## Limitations and disposition

- Oracle independence: the oracle uses Citron's own GGML decoder/dequantization path; it is independent of the shader implementation but shares GGML unpacking.
- Coverage: one expert per shape with synthetic Q8 activations. Multi-expert GPU execution, route replay, DFlash2 verification integration, routed WMMA prefill, full `mp00-profile.sh` baseline profiling, extreme/zero-scale activation tests, and all ten actual IQ3_XXS tensors were not covered.
- The 256K smoke is short-prompt regression evidence only.
- Research commit identity metadata was rewritten to the public GitHub noreply identity (`tmasabari <tmasabari@users.noreply.github.com>`); public-tree and public-history guards pass for the branch. Hosting-side caches and old remote objects require separate review; raw evidence must stay local.
- **Decision:** retain L0 as the production compact representation; keep L2 SoA research-only and frozen; do not implement MP01 graph/loader/server integration from this evidence. Redirect future optimization to existing L0 hot paths, shared reconstruction, expert-route profiling, DFlash2 verification efficiency and IQ3_S analysis if profitable. If SoA is revisited, use a cache-evicted multi-expert benchmark rather than the 392 KiB projection test.

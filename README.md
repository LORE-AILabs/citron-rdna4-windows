# Citron-RDNA4

Independent downstream project based on [Citron](https://github.com/kazuho/citron) by Kazuho Oku (MIT). Optimized for single-user local Qwen4-35B-A3B inference on AMD Radeon RX 9070 16 GiB (gfx1201) using Ruby, native C and Vulkan. Original upstream copyright and MIT attribution are retained; this public repository uses a sanitized snapshot rather than importing the development history; we do not require merging changes upstream.

**0.1.0-beta.1 candidate — not a published release.** See [release gates](docs/release/BETA.md). This is the independent project; physical sign-off and CI are pending.

| Candidate feature | Scope |
|---|---|
| OS/GPU | Native Linux, RX 9070 gfx1201, RADV; other devices/OS not certified |
| Model | GSQ-RCO IQ3_XXS first shard plus the specifically validated compatible PLE shard |
| Ordinary | 16K/32K/64K total context, text only, one active inference |
| API | OpenAI-compatible subset: models, raw/chat completions, SSE, reasoning and tools; monitoring |
| Experimental | DFlash2, PF08, other quantizations/models, 128K/256K, nonbaseline batches; not supported beta modes |
| Not implemented | Active KV streaming; no transparent spill guarantee |

## Build from source

Install Ruby (development headers), Rake, Minitest, WEBrick, C/C++ compiler/OpenMP, CMake, Make, Vulkan headers and loader, recent glslc with GL_KHR_cooperative_matrix, SPIR-V Tools, Git LFS and unzip. Tested historical environment: Ubuntu 26.04, Ruby 3.3, RADV Mesa 26.2.4. The beta commit still needs clean-machine validation.

    git submodule update --init --recursive
    JOBS=8 rake release_check
    bin/citron --version

Optional browser UI: rake chat_ui (may fetch UI assets), then --ui. API-only mode does not fetch or require UI. No weights are shipped; download and verify independently. See [model provenance and checksums](docs/release/BETA.md#model-and-environment) before using a shard pair.

## Run

    export CITRON_MODEL=/absolute/path/to/first-shard.gguf
    vulkaninfo --summary
    read -r -p 'Vulkan index of the discrete RX 9070: ' CITRON_GPU
    export CITRON_GPU
    deployment/rx9070/serve-ordinary.sh 32768 4096

API: http://127.0.0.1:8083/v1 ; /v1/models, /api/health, /api/status, /metrics. HTTP has no authentication. Do not expose it publicly. --allow-remote is explicit and is only for a protected network/proxy. Health/readiness mean HTTP acceptance; graph_ready indicates graph creation, not a GPU probe.

CLI defaults to 32K and chooses the candidate batch (32 up to 16K, 4096 above). Explicit --experimental restores access to research configurations, including DFlash2, without a beta guarantee. No precision/context downgrade on memory errors. See [deployment](deployment/rx9070/README.md) and bin/citron --help.

## Performance and release evidence

[RX 9070 engineering status](docs/rx9070/STATUS.md), [historical measured results](docs/rx9070/results/2026-12-13-local.md), and [PF08 parity](docs/rx9070/PF08-CORRECTNESS.md). Historical upstream RX 7900 XTX results in benchmark.md are not RX 9070 claims. Current candidate performance must be reproduced on the final SHA.

## License and contributing

MIT; original copyright retained in LICENSE. See [third-party provenance](docs/release/THIRD-PARTY.md), [security](SECURITY.md) and [changelog](CHANGELOG.md). Report correctness problems with commit, driver, model hashes, prompt token count, minimal synthetic reproducer and redacted logs; never submit private prompts or model weights.

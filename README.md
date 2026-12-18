# Citron-RDNA4

**Local Qwen4-35B-A3B inference optimized for AMD Radeon RX 9070 (16 GiB).**

[![Beta candidate CI](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml/badge.svg)](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A lightweight, native Vulkan inference engine for local AI agents and developer workflows. Built on [Citron](https://github.com/kazuho/citron) by Kazuho Oku, with RDNA4-specific compute and memory improvements for gfx1201.

[Quick start](#quick-start) · [Benchmarks](benchmark.md) · [Documentation](docs/README.md) · [Troubleshooting](docs/GUIDE.md#troubleshooting)

## Why Citron-RDNA4?

- **AMD-first:** wave32 cooperative-matrix kernels tuned for RX 9070; no ROCm or CUDA required for native inference.
- **Compact inference:** Qwen4-35B-A3B IQ3_XXS, packed GGUF weights, host staging and memory guards.
- **Local agents:** OpenAI-compatible chat and raw completions, streaming, reasoning controls, tools and session/prefix caching.
- **Fast opt-in decoding:** validated DFlash2 + PF08 performance and deployment candidate; 535.75 tok/s on a matched 4096-token synthetic generation, ~318–322 tok/s on the tested long agent fixture.
- **Simple deployment:** native CLI and standalone local HTTP API; browser UI and external llama-swap profiles are optional.

**0.1.0-beta.1 candidate — unpublished.** Reviewed source CI passed; controlled recovery, 32K/64K API validation and the enhanced 843-request 64K soak passed on the ordinary engine. R3 physical acceptance is recorded and focused R2 CPU isolation/functional tests passed; R2 evidence linkage and risk disposition, final standalone lifecycle/soak and publication gates remain open. See the [release status](docs/STATE.md).

## Performance on RX 9070

The ordinary beta and opt-in DFlash2/PF08 candidate have measured RX 9070 results. See [benchmarks](benchmark.md) for matched controls, actual token counts, acceptance, timing boundaries and limitations. Synthetic peaks are not general agent throughput. See [experimental disposition](docs/EXPERIMENTS.md) for support boundaries.

## Quick start

### 1. Build

On Ubuntu 26.04 with recent Mesa RADV and cooperative-matrix-capable GLSL tooling:

```sh
sudo apt-get update
sudo apt-get install -y git git-lfs ruby ruby-dev ruby-minitest ruby-webrick rake \
  build-essential cmake libvulkan-dev mesa-vulkan-drivers vulkan-tools \
  glslc spirv-tools unzip ca-certificates curl
git lfs install
GIT_LFS_SKIP_SMUDGE=1 git clone --recurse-submodules https://github.com/tmasabari/citron-rdna4.git
cd citron-rdna4
git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt
rake compile
bin/citron --version
```

### 2. Configure model and GPU

Download or reuse the [tested two-shard model](docs/GUIDE.md#tested-model-setup) and verify its checksums. Set the first shard path and the Vulkan index of your discrete RX 9070.

```sh
read -r -p 'Absolute path to first GGUF shard: ' CITRON_MODEL
vulkaninfo --summary
read -r -p 'Vulkan index of RX 9070: ' CITRON_GPU
export CITRON_MODEL CITRON_GPU
```

### 3. Run

```sh
deployment/rx9070/serve-ordinary.sh 32768 4096
```

For higher throughput with the verified target, PLE and Q8_0 drafter, explicitly opt into the recommended 64K candidate:

```sh
read -r -p 'Absolute path to verified Q8_0 drafter: ' CITRON_DRAFT
export CITRON_DRAFT
ruby deployment/rx9070/serve-dflash2-candidate.rb
```

Stop the ordinary server first. This launcher auto-detects the RX 9070 if CITRON_GPU is unset, applies the verified fixed width8/PF08 profile, and defaults to greedy reasoning-off requests. It retains `--experimental`; choose reasoning/sampling per request. [All parameters](docs/EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters).

Connect your agent or OpenAI-compatible client to **http://127.0.0.1:8083/v1** using model **qwen4-35b-a3b-rdna4**.

```sh
curl -fsS http://127.0.0.1:8083/v1/models
curl -fsS http://127.0.0.1:8083/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen4-35b-a3b-rdna4","messages":[{"role":"user","content":"Explain binary search."}],"max_tokens":128,"temperature":0}'
```

The HTTP service has no built-in authentication. Keep it on loopback; model allocation is lazy on first inference.

## Choose a configuration

| Context | Physical prefill batch | Status |
|---:|---:|---|
| 16K | 32 | Small beta candidate |
| 32K | 4096 | Default beta candidate |
| 64K | 4096 | Long beta candidate |
| 128K ordinary | 4096 | Historical smoke; experimental |
| DFlash2 + PF08, 16K / 32K / 64K | 4096 | Validated opt-in performance and deployment candidate; not full support |

One GPU engine and one active inference at a time. Context includes input and output. Other GPUs, models, Windows/WSL and 256K are not certified. Active KV streaming is not implemented.

## Developer resources

| Guide | What you will find |
|---|---|
| [Getting started](docs/GUIDE.md#getting-started) | Prerequisites, CLI, API, UI, tests |
| [Model setup](docs/GUIDE.md#tested-model-setup) | Exact files, checksums, compatible PLE |
| [Deployment](deployment/rx9070/README.md) | Context profiles, llama-swap, monitoring |
| [Benchmarks](benchmark.md) | RX 9070 vs Strata vs original XTX |
| [Experimental tuning](docs/EXPERIMENTS.md#experimental-tuning) | DFlash2, PF08, memory controls |
| [Troubleshooting](docs/GUIDE.md#troubleshooting) | Build, device, memory and API failures |
| [Architecture](docs/PROJECT.md#architecture) | Compute, memory and scheduling |
| [Release status](docs/STATE.md) | Validation, limitations and open gates |

MIT licensed. Original upstream copyright and attribution retained. Contributions welcome with reproducible, privacy-reviewed evidence; see [contributing](CONTRIBUTING.md), [security](SECURITY.md) and [changelog](CHANGELOG.md).

# Citron-RDNA4

**Local Qwen4-35B-A3B inference optimized for AMD Radeon RX 9070 (16 GiB).**

[![Beta candidate CI](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml/badge.svg)](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A lightweight, native Vulkan inference engine for local AI agents and developer workflows. Built on [Citron](https://github.com/kazuho/citron) by Kazuho Oku, with RDNA4-specific compute and memory improvements for gfx1201.

[Quick start](#quick-start) · [Benchmarks](benchmark.md) · [Documentation](docs/README.md) · [Troubleshooting](docs/TROUBLESHOOTING.md)

## Why Citron-RDNA4?

- **AMD-first:** wave32 cooperative-matrix kernels tuned for RX 9070; no ROCm or CUDA required for native inference.
- **Compact inference:** Qwen4-35B-A3B IQ3_XXS, packed GGUF weights, host staging and memory guards.
- **Local agents:** OpenAI-compatible chat and raw completions, streaming, reasoning controls, tools and session/prefix caching.
- **Fast opt-in decoding:** validated DFlash2 + PF08 performance and deployment candidate; 535.75 tok/s on a matched 4096-token synthetic generation, ~318–322 tok/s on the tested long agent fixture.
- **Simple deployment:** native CLI, local HTTP API, optional browser UI and llama-swap profiles.

**0.1.0-beta.1 candidate — unpublished.** Reviewed source CI passed; controlled recovery, 32K/64K API validation and the enhanced 843-request 64K soak passed on the ordinary engine. Numerical reference investigation, final integration and publication gates remain open. See the [release status](docs/release/STATUS.md).

## Performance on RX 9070

| Measured workload | Prefill tok/s | Decode tok/s |
|---|---:|---:|
| Ordinary beta, 21,808 input / 4,096 output, 32K | 3,761 | 167 |
| Ordinary beta, near 64K context | 3,779 | 164 |
| Ordinary matched control, 22,014 input / 512 output, 64K | 3,884.96 | 166.16 |
| DFlash2 + PF08, same long workload, 64K | **3,900.78** | **318.16** |
| DFlash2 + PF08, 22,014 input / 624 output, 64K | 3,881.09 | 321.83 |
| Ordinary matched control, 326 synthetic input / 4,096 output, 64K | 1,404.32 | 168.17 |
| DFlash2 + PF08, same synthetic sustained generation, 64K | 1,392.33 | **535.75** |
| DFlash2 + PF08, 326 synthetic input / 512 output, 64K HTTP | 1,377.41 | 566.73 |
| DFlash2 + PF08, 326 synthetic input / 256 output, 16K | 1,345.89 | 573.72 |

**DFlash2 + PF08 validated performance and deployment candidate.** The synthetic sustained run exceeded the 440 tok/s objective at 99.17% acceptance; exact emitted IDs matched ordinary. The first two ordinary beta rows are historical medians; all new candidate rows are single measured trials after warmup, uncached, with matched references. The ordinary matched control uses experimental prefill, not ordinary deployment defaults. Short synthetic peaks and sustained synthetic rates do not predict general agent throughput. 16K/32K/64K allocation/inference smoke passed; full near-capacity, sampled equivalence, repeatability and extended lifecycle are deferred. See [candidate evidence](docs/rx9070/results/2026-12-14-dflash2-candidate.md), [benchmarks](benchmark.md), and [parameter reference](docs/rx9070/DFLASH2-PARAMETERS.md). The ordinary beta remains unpublished and unchanged.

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

Download or reuse the [tested two-shard model](docs/rx9070/MODEL-SETUP.md) and verify its checksums. Set the first shard path and the Vulkan index of your discrete RX 9070.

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

Stop the ordinary server first. This launcher auto-detects the RX 9070 if CITRON_GPU is unset, applies the verified fixed width8/PF08 profile, and defaults to greedy reasoning-off requests. It retains `--experimental`; choose reasoning/sampling per request. [All parameters](docs/rx9070/DFLASH2-PARAMETERS.md).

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
| [Getting started](docs/GETTING-STARTED.md) | Prerequisites, CLI, API, UI, tests |
| [Model setup](docs/rx9070/MODEL-SETUP.md) | Exact files, checksums, compatible PLE |
| [Deployment](deployment/rx9070/README.md) | Context profiles, llama-swap, monitoring |
| [Benchmarks](benchmark.md) | RX 9070 vs Strata vs original XTX |
| [Experimental tuning](docs/rx9070/EXPERIMENTAL.md) | DFlash2, PF08, memory controls |
| [Troubleshooting](docs/TROUBLESHOOTING.md) | Build, device, memory and API failures |
| [Architecture](docs/rx9070/ARCHITECTURE.md) | Compute, memory and scheduling |
| [Release status](docs/release/STATUS.md) | Validation, limitations and open gates |

MIT licensed. Original upstream copyright and attribution retained. Contributions welcome with reproducible, privacy-reviewed evidence; see [contributing](CONTRIBUTING.md), [security](SECURITY.md) and [changelog](CHANGELOG.md).

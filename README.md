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
- **Fast experimental decoding:** DFlash2 and eight-token committed prefill (PF08) with selected physical parity checks.
- **Simple deployment:** native CLI, local HTTP API, optional browser UI and llama-swap profiles.

**0.1.0-beta.1 candidate — unpublished.** Reviewed source CI passed; controlled recovery, 32K/64K API validation and the enhanced 843-request 64K soak passed on the ordinary engine. Numerical reference investigation, final integration and publication gates remain open. See the [release status](docs/release/STATUS.md).

## Performance on RX 9070

| Measured workload | Prefill tok/s | Decode tok/s |
|---|---:|---:|
| Ordinary, 21,808 input / 4,096 output, 32K | 3,761 | 167 |
| Ordinary, near 64K context | 3,779 | 164 |
| Ordinary, near 32K context | 3,776 | 166 |
| EX05 ordinary control, 22,014 input / 512 output, 64K | 3,867 | 165.79 |
| EX05 fixed DFlash2 + PF08, same long workload (experimental) | **3,903** | **318.12** |
| EX05 fixed DFlash2 + PF08, 41 input / 512 output (experimental) | 616.23 | 219.71 |
| DFlash2 + PF08, live 21K prompt (experimental) | 3,680 | 276 |
| DFlash2 + PF08, high-acceptance generation segment (experimental) | — | 440 |

The first three ordinary rows are maintainer-reported Dec 14 physical medians. The EX05 rows are matched single measured smoke trials after one warmup; 64K allocation, 4096 physical batch, uncached inputs and identical greedy rendered-output hashes. EX05 ordinary is an experimental-prefill control, not the supported beta launcher. The 440 tok/s observation is a separate 1,577-token segment, not a guaranteed sustained rate. Other ordinary and speculative rows use different workloads. **EX05 frozen experimental reference:** 103/103 strict physical checks, 57 automated checks passed, zero failed; six inconclusive (sampling distributions and repeatability). Fixed DFlash2 + PF08 remains opt-in. See the [baseline record](docs/rx9070/results/2026-12-14-ex05-baseline.md). [See full comparison with Strata on RX 9070 and upstream Citron on RX 7900 XTX](benchmark.md), including conditions, memory and correctness caveats.

## Quick start

### 1. Build

On Ubuntu 26.04 with recent Mesa RADV and cooperative-matrix-capable GLSL tooling:

```sh
sudo apt-get update
sudo apt-get install -y git git-lfs ruby ruby-dev ruby-minitest ruby-webrick rake \
  build-essential cmake libvulkan-dev mesa-vulkan-drivers vulkan-tools \
  glslc spirv-tools unzip ca-certificates curl
git lfs install
git clone --recurse-submodules https://github.com/tmasabari/citron-rdna4.git
cd citron-rdna4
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
| DFlash2 / PF08 | See tuning guide | Experimental |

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

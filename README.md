# citron-rdna4-windows

An unofficial Windows port of [Citron-RDNA4](https://github.com/tmasabari/citron-rdna4), [tmasabari](https://github.com/tmasabari)'s RDNA4 adaptation of Kazuho Oku's [Citron](https://github.com/kazuho/citron). Upstream targets Linux with Mesa RADV. This fork builds the same engine under MSYS2 and runs it on AMD's Windows driver.

I tested it on one machine: an RX 9070 XT 16 GB with AMD driver 26.11.2, also driving the display. At 32K context without speculation, prose decode was 175.1 tok/s and prefill over 21,603 tokens was 3,853 tok/s. Other cards and drivers aren't tested yet.

Start with [WINDOWS.md](WINDOWS.md). It covers what you need, the install, the memory guard change, and the limits I found.

---

Everything below is the upstream README, unchanged. Its numbers come from Linux on a non-XT RX 9070, and its 574 tok/s headline is a synthetic test where the drafter was almost always right.

<div align="center">

# Citron-RDNA4

### 35B models. 16 GB VRAM. Up to 574 tok/s.

High-speed local AI inference engineered for AMD RDNA4 GPUs, powered by native Vulkan adapted from [Citron](https://github.com/kazuho/citron). Its focus is fast Qwen4-35B-A3B inference on a single RX 9070 with 16 GiB VRAM, long-context agent workflows and efficient use of GPU memory.

[![Release](https://img.shields.io/badge/release-v0.1.0--beta.1-brightgreen)](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1)
[![Native Vulkan](https://img.shields.io/badge/backend-Vulkan-red)](#quick-start)
[![RX 9070](https://img.shields.io/badge/AMD-RDNA4-red)](benchmark.md)
[![CI](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml/badge.svg)](https://github.com/tmasabari/citron-rdna4/actions/workflows/beta-ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**[Get Citron-RDNA4](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1)** · [Quick start](#quick-start) · [Benchmarks](benchmark.md) · [Documentation](docs/README.md)

</div>



## Maximum performance. Minimum hardware.

| | |
| :---: | :---: |
| **574 tok/s**<br>Peak speculative decode | **536 tok/s**<br>Sustained 4,096-output speculative decode |
| **3,903 tok/s**<br>22K-input long-prompt prefill | **3.19×**<br>Matched speculative decoding acceleration |
| **128K**<br>Hermes-tested agent profile | **256K**<br>Experimental static context capacity |

Measured on one **RX 9070 16 GiB** with Qwen4-35B-A3B GSQ-RCO IQ3_XXS. The speed highlights use the experimental DFlash2/PF08 profile and are workload-specific. Ordinary inference is the supported public beta; the extended-context profiles remain opt-in.

### Real-world and synthetic performance

| Workload | Decode |
|---|---:|
| HTTP synthetic generation (512 tokens) | **566.73 tok/s** |
| Matched synthetic generation (4,096 tokens) | **535.75 tok/s** |
| Historical live generation (7,265 tokens) | **404.84 tok/s** |
| 22K-input fixture (624 tokens) | **321.83 tok/s** |
| 128K-configured Hermes (23,751 output tokens) | **286.81 tok/s** |
| Experimental full 256K synthetic context (258,048 input + 4,096 output) | **415.31 tok/s** |

The 535.75 tok/s probe matched the ordinary control's exact greedy token IDs (168.17 tok/s; 99.17% draft acceptance). The other rows are distinct workloads and are not comparable engine speedups. [See measured results and qualifications.](benchmark.md)

## Built for local AI agents

| | |
|---|---|
| **Agent-ready** — Hermes-tested; OpenAI-compatible chat/completions, tools, streaming, reasoning and prefix-cache reuse. | **AMD-first** — wave32 cooperative-matrix compute for RDNA4; no CUDA or ROCm runtime required. |
| **Long context** — 128K agent profile and static host-backed 256K feasibility on 16 GiB VRAM. | **Memory stability** — explicit guards, host staging, cache lifecycle and clean GPU resource recovery. |

### From 16K to 256K

| Profile | Context | Status |
|---|---:|---|
| Ordinary beta | 16K / 32K / 64K | Released and validated |
| Turbo — DFlash2 + PF08 | 16K / 32K / 64K | Experimental; [opt-in launcher](docs/EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters) |
| Long context — Hermes | 128K | Maintainer-used, Hermes-tested experimental [profile](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/HERMES-LONG-CONTEXT-BASELINE.md) |
| Long context — static host-backed KV | 256K | Experimental [preview](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/EX06-PR-CLOSURE.md) |

The 128K Hermes profile completed real multi-turn requests (up to 55,979 actual prompt tokens), including one 23,751-token generation at 286.81 tok/s. The 256K experiment exercised all 262,144 combined input/output tokens on a synthetic fixture. Context includes both input and output; formal ordinary beta support stops at 64K. Active KV streaming is still research, not an implemented feature.

**Beta stability:** final ordinary 64K-configured soak — **873 completed requests, 0 failed, no sampled VRAM/GTT growth**, and exact GPU idle memory recovery on all three server shutdowns. [Release acceptance](https://github.com/tmasabari/citron-rdna4/issues/21).

## Quick start

On Ubuntu 26.04 with recent Mesa RADV and cooperative-matrix-capable GLSL tooling.

### 1. Install the released source

```sh
sudo apt-get update
sudo apt-get install -y git git-lfs ruby ruby-dev ruby-minitest ruby-webrick rake \
  build-essential cmake libvulkan-dev mesa-vulkan-drivers vulkan-tools \
  glslc spirv-tools unzip ca-certificates curl

git lfs install
GIT_LFS_SKIP_SMUDGE=1 git clone --branch v0.1.0-beta.1 --recurse-submodules \
  https://github.com/tmasabari/citron-rdna4.git
cd citron-rdna4
git -C deps/qwen4-langfix lfs pull --include='/langfix_v4.pt' --exclude=''
rake compile
bin/citron --version
```

### 2. Configure the model and RX 9070

Download or reuse the exact [tested GGUF model pair and PLE](docs/GUIDE.md#tested-model-setup) and verify the hashes. Model weights are not bundled.

```sh
read -r -p 'Absolute path to first GGUF shard: ' CITRON_MODEL
vulkaninfo --summary
read -r -p 'Vulkan index of RX 9070: ' CITRON_GPU
export CITRON_MODEL CITRON_GPU
```

### 3. Start inference

```sh
deployment/rx9070/serve-ordinary.sh 32768 4096
```

For 64K ordinary inference, use `65536 4096`; for 16K use `16384 32`.

**Turbo (experimental):** stop the ordinary server first, verify the [Q8_0 drafter](docs/GUIDE.md#tested-model-setup), and run the fixed DFlash2 + PF08 profile:

```sh
read -r -p 'Absolute path to verified Q8_0 drafter: ' CITRON_DRAFT
export CITRON_DRAFT
ruby deployment/rx9070/serve-dflash2-candidate.rb
```

| Client setting | Value |
|---|---|
| OpenAI-compatible base URL | `http://127.0.0.1:8083/v1` |
| Model | `qwen4-35b-a3b-rdna4` |

```sh
curl -fsS http://127.0.0.1:8083/v1/models
```

Single active inference; trusted local loopback only. The HTTP API is unauthenticated; do not expose it directly to untrusted networks. Other GPUs/models, Windows/WSL and multi-tenant operation are not certified.

## Explore & contribute

[Full benchmarks](benchmark.md) · [Installation & model guide](docs/GUIDE.md) · [Deployment](deployment/rx9070/README.md) · [Experimental tuning](docs/EXPERIMENTS.md) · [Troubleshooting](docs/GUIDE.md#troubleshooting) · [Report an issue](https://github.com/tmasabari/citron-rdna4/issues) · [Release status](docs/STATE.md)

MIT licensed. Built on [Citron](https://github.com/kazuho/citron) by Kazuho Oku; original copyright, upstream attribution and dependency licenses retained. See [contributing](CONTRIBUTING.md), [security](SECURITY.md) and [changelog](CHANGELOG.md).

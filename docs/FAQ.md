# Frequently asked questions

**Citron-RDNA4 — 35B models. 16 GB VRAM. Up to 574 tok/s.**

[Home](README.md) · [Get the beta](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1) · [Benchmarks](benchmark.md) · [User guide](docs/GUIDE.md)

## Getting started

### What is Citron-RDNA4?

Citron-RDNA4 is a local AI inference engine adapted from [Citron](https://github.com/kazuho/citron) for AMD RDNA4 GPUs. Its focus is fast Qwen4-35B-A3B inference on a single RX 9070 with 16 GiB VRAM, long-context agent workflows and efficient use of GPU memory.

### Which GPUs and operating systems are supported?

The public beta is validated on the **AMD Radeon RX 9070 (gfx1201), 16 GiB, native Linux with Mesa RADV Vulkan**. Ubuntu 26.04 is the reference build environment.

RX 9070 XT, other AMD GPUs, NVIDIA, Windows and WSL are not certified by this release. Community testing is welcome, but sharing a GPU architecture does not guarantee compatibility.

### Do I need ROCm or CUDA?

No. The inference backend uses native Vulkan compute. You need a compatible Vulkan driver and recent shader compilation tools with cooperative-matrix support. ROCm is not a runtime requirement.

### How do I install it?

Follow the [README quick start](README.md#quick-start) to build the tagged source, install dependencies and configure the GPU. The [beta release](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1) includes a verified source archive and checksums, not precompiled binaries or runtime model weights.

## Models and memory

### Which models can I run?

The tested configuration is **Qwen4-35B-A3B GSQ-RCO IQ3_XXS**, paired with the specific IQ4_NL per-layer embedding (PLE) shard listed in the [model guide](docs/GUIDE.md#tested-model-setup).

The optional DFlash2 mode uses a separately verified Q8_0 drafter. Existing matching GGUF files can be reused. Other models, quantizations, PLE variants and draft formats are not automatically compatible.

### Where do I download the models?

- [ISTA-DASLab GSQ-RCO GGUF](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) — target model.
- [Unsloth Qwen4 GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) — tested compatible PLE shard.
- [DFlash2 drafter setup](docs/GUIDE.md#optional-experimental-drafter) — optional speculative generation.

Use the exact filenames, shard arrangement and SHA-256 hashes in the [model guide](docs/GUIDE.md#tested-model-setup). The engine does not automatically download these weights.

### How does a 35B model fit on a 16 GB GPU?

Compact quantized weights, host-backed model data, GPU memory planning and RDNA4-specific kernels reduce the VRAM requirement. System RAM is also used, so 16 GiB VRAM alone is not a complete hardware requirement.

The tested ordinary 64K near-capacity workload peaked at approximately 14.45 GiB of board VRAM. Close other GPU inference engines before starting and preserve the configured memory guards.

## Performance

### Can I really get 574 tokens per second?

Yes, on the measured experimental DFlash2 configuration. That is a peak synthetic decode measurement, not a guaranteed rate for every prompt.

| Measured workload | Speed |
|---|---:|
| Peak speculative decode | **573.72 tok/s** |
| Sustained 4,096-output speculative decode | **535.75 tok/s** |
| Long-prompt prefill (22K input) | **3,903.05 tok/s** |
| Historical live generation (7,265 output tokens) | **404.84 tok/s** |
| Hermes agent (23,751 output tokens, 128K configured) | **286.81 tok/s** |
| Ordinary 64K near-capacity decode | 164.57 tok/s |

These are separate workloads on one RX 9070. Prefill and decode measure different phases; neither includes every end-to-end latency component. See [benchmarks](benchmark.md) for exact token counts, settings and qualifications.

### What is DFlash2, and how do I enable the faster mode?

DFlash2 accelerates generation by proposing multiple tokens for target-model verification. The optimized fixed-width DFlash2 + PF08 candidate achieved **3.19×** the decode rate of its matched non-speculative control, with identical greedy output token IDs on the 4,096-output synthetic fixture. Acceptance and speed vary by workload; universal numerical or sampled equivalence has not been established.

After verifying the target, PLE and drafter files, export their paths using the [model guide](docs/GUIDE.md#tested-model-setup), stop the ordinary server and run:

```sh
ruby deployment/rx9070/serve-dflash2-candidate.rb
```

This opt-in experimental launcher defaults to 64K and applies the measured profile. See [DFlash2 configuration](docs/EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters).

### Why am I getting lower speeds than the headline benchmarks?

Draft acceptance, prompt length, cache reuse, reasoning, sampling, generation length, GPU headroom and driver versions all affect performance. A repeated agent prompt and a cold long prompt are not equivalent. Compare matching workloads, actual emitted tokens and timing definitions before drawing conclusions.

## Long context and AI agents

### How much context is available?

| Profile | Context | Status |
|---|---:|---|
| Ordinary inference | 16K / 32K / 64K | Released beta |
| DFlash2 + PF08 | 16K / 32K / 64K | Validated experimental candidate |
| Hermes long-context profile | 128K | Maintainer-used and Hermes-tested; experimental |
| Static host-backed KV | 256K | Experimental feasibility |

Context capacity includes input, history, tool messages and generated tokens. Choose a profile that leaves sufficient room for the response.

### Can I use 128K context with Hermes Agent?

Yes. The maintainer regularly uses a 128K-configured Hermes profile. Recorded real requests reached 55,979 actual prompt tokens, including a separate generation of 23,751 tokens at 286.81 tok/s. A separate synthetic near-capacity 128K test also succeeded.

This is practical agent usage, not merely a proposed feature. Full-capacity real-agent reliability remains outside the ordinary beta certification; connection resets were observed in the historical agent run. Use the [128K Hermes profile and evidence](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/HERMES-LONG-CONTEXT-BASELINE.md), rather than the ordinary 64K launcher.

### Can I run 256K context on 16 GB VRAM?

The static host-backed experiment completed 258,048 input and 4,096 output tokens with matching greedy output hashes. Experimental DFlash2 decode reached **415.31 tok/s**. This was a synthetic full-capacity test, not sustained real-agent certification.

Dynamic active KV streaming is not implemented. Independent reference validation and full HTTP/agent qualification remain incomplete. See the [256K experiment](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/EX06-PR-CLOSURE.md).

### Can I connect Hermes, OpenCode or other AI clients?

The local server provides a subset of the OpenAI-compatible API, including chat, streaming, reasoning and tool calls. Hermes has been tested; other compatible clients can be tried, but are not all certified.

For an ordinary 32K server, configure the tested model and GPU first, then run:

```sh
deployment/rx9070/serve-ordinary.sh 32768 4096
```

| Client setting | Value |
|---|---|
| Base URL | `http://127.0.0.1:8083/v1` |
| Model ID | `qwen4-35b-a3b-rdna4` |
| Context size | Match the server allocation (32,768 in this example) |

Optional [llama-swap integration](deployment/rx9070/README.md#llama-swap) and [local browser UI](docs/GUIDE.md#server-and-optional-ui) are available. Keep one active inference.

## Stability, privacy and support

### Is the beta ready for daily use?

The ordinary profile is released for trusted local beta testing. The final 30-minute, 64K-configured soak completed **873 requests, zero failed**, with one intentional cancellation and no sampled VRAM/GTT growth. All three lifecycle shutdowns returned GPU memory to the idle baseline.

That is meaningful stability evidence, not a production SLA. Speculative repeatability, extended-context certification and some numerical investigations remain open. See [release acceptance](https://github.com/tmasabari/citron-rdna4/issues/21) and [current state](docs/STATE.md).

### Does my data leave my computer? Can I expose the API publicly?

Inference is local and the engine does not require a cloud inference service. Dependency and model setup may require downloads, and external agent tools may independently access network services.

The HTTP API is unauthenticated. Keep it on loopback with trusted local clients; it is not a public, multi-tenant service. Do not expose it directly to the internet. See [security policy](SECURITY.md).

### What if the server fails to start, runs out of VRAM or reports a missing model?

- Verify the selected RX 9070 Vulkan index with `vulkaninfo --summary`.
- Check the exact model and adjacent PLE shard hashes.
- Stop other GPU engines and try the ordinary 16K or 32K profile.
- Inspect server logs and `/api/status`. A successful `/health` response alone does not prove GPU allocation succeeded; graph allocation is lazy.
- Never disable memory guards to force a model to fit.

See [troubleshooting](docs/GUIDE.md#troubleshooting).

### How can I contribute or report results?

Try the [released source](https://github.com/tmasabari/citron-rdna4/releases/tag/v0.1.0-beta.1), report reproducible results or open a [GitHub issue](https://github.com/tmasabari/citron-rdna4/issues). Include the GPU, driver, commit, model identity, context, actual token counts, profile and sanitized errors. Remove private prompts, credentials, local paths and machine identifiers.

Citron-RDNA4 is MIT-licensed, building on the original Citron by Kazuho Oku. Model weights and dependencies retain their own licenses. See [contributing](CONTRIBUTING.md) and [license](LICENSE).

[Back to home](README.md) · [Full benchmarks](benchmark.md) · [Documentation](docs/README.md)

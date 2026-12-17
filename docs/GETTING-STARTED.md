# Getting started on RX 9070

The candidate is tested historically on native Linux with Mesa RADV, gfx1201 and 16 GiB. Windows/WSL and other boards are not certified. A modern glslc supporting cooperative matrices is essential; an older package may reject required GLSL extensions. The inference path is Vulkan; HIP/ROCm is only relevant to optional external comparisons or the optional HIP diagnostic.

## Build

Follow the [quick start](../README.md#quick-start). To validate a checkout without downloading the target GGUF model, explicitly fetch the pinned LangFix checkpoint needed by the build check:

```sh
git lfs install --skip-repo
GIT_LFS_SKIP_SMUDGE=1 git submodule update --init --recursive
git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt
JOBS=8 rake release_check
bin/citron --help
```

Use `--skip-repo` when validating an existing checkout: this repository ships a privacy `pre-push` hook under `.githooks`, and a plain `git lfs install` exits 2 trying to add its own hook. `--skip-repo` sets the LFS filters without replacing the hook. A fresh clone runs `git lfs install` before the repository exists, so it needs no flag.

The check builds native C/ggml/Ruby and shaders, runs portable and native-backed tests and validates SPIR-V. It is not a physical inference test. Optional comparison tools: `rake reference`; extra GPU diagnostics: `rake diagnostics`. For portable tests only: `rake policy_test`.

## Models and first request

Follow [model setup](rx9070/MODEL-SETUP.md), then set CITRON_MODEL and CITRON_GPU as in the README. Verify the discrete device with vulkaninfo --summary and the engine's startup report. Automatic GPU selection still prefers a supported RX 7900 XTX if present, so select the RX 9070 explicitly.

```sh
printf 'What is the purpose of HTTP caching?\n' |
  bin/citron --model "$CITRON_MODEL" --gpu "$CITRON_GPU" \
    --context-size 32768 --reasoning off --temperature 0 --max-output-tokens 256
```

Ordinary profiles: 16384/32, 32768/4096, 65536/4096 (total context/physical batch). Defaults are context 32768 and its candidate batch. Use the guarded launcher for local API. A prompt and its generation must both fit the context. Stop other GPU workloads before loading.

## Server and optional UI

```sh
deployment/rx9070/serve-ordinary.sh 32768 4096
```

For the validated opt-in speculative performance candidate (stop ordinary server first):

```sh
# Verify all three pinned weight hashes first (see model setup).
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb --context 65536 --port 8083
```

See [recommended parameters](rx9070/DFLASH2-PARAMETERS.md). Candidate context allocation and core smoke passed 16K/32K/64K; full certification is deferred. The launcher fixes the measured profile and uses greedy, reasoning-off defaults; agent requests can specify their own reasoning/sampling settings.

For optional UI, stop the first server, prepare the assets (may fetch UI assets), then:

```sh
rake chat_ui
bin/citron --listen 127.0.0.1:8083 --ui --model "$CITRON_MODEL" \
  --gpu "$CITRON_GPU" --context-size 32768 --alias qwen4-35b-a3b-rdna4
```

Open http://127.0.0.1:8083/ in a browser. Do not expose unauthenticated HTTP. Reasoning options: off, low, high, xhigh. The launcher uses reasoning off; direct CLI defaults differ, so specify parameters explicitly for benchmarks. Use max_tokens in HTTP requests and max-output-tokens for CLI. Streaming is supported through stream:true in the JSON body. API compatibility is a subset; consult [monitoring and alias](rx9070/HTTP-MONITORING.md).

Completion request bodies, including JSON metadata and tools, are limited to 128 MiB; larger bodies receive HTTP 413 and the connection closes. At most eight HTTP clients are admitted at once, with one active inference. See the [security policy](../SECURITY.md) for the trusted-local-client boundary.

For llama-swap, see [deployment](../deployment/rx9070/README.md). For failures, see [troubleshooting](TROUBLESHOOTING.md). For draft and larger contexts, see [experimental tuning](rx9070/EXPERIMENTAL.md), not the ordinary profile.

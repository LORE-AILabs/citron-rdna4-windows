# User and operator guide

Start with [project scope](PROJECT.md), then choose an ordinary profile. Use [experiments](EXPERIMENTS.md) only by explicit opt-in.

## Getting started

The candidate is tested historically on native Linux with Mesa RADV, gfx1201 and 16 GiB. Windows/WSL and other boards are not certified. A modern glslc supporting cooperative matrices is essential; an older package may reject required GLSL extensions. The inference path is Vulkan; HIP/ROCm is only relevant to optional external comparisons or the optional HIP diagnostic.

### Build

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

### Models and first request

Follow [model setup](#tested-model-setup), then set CITRON_MODEL and CITRON_GPU as in the README. Verify the discrete device with vulkaninfo --summary and the engine's startup report. Automatic GPU selection still prefers a supported RX 7900 XTX if present, so select the RX 9070 explicitly.

```sh
printf 'What is the purpose of HTTP caching?\n' |
  bin/citron --model "$CITRON_MODEL" --gpu "$CITRON_GPU" \
    --context-size 32768 --reasoning off --temperature 0 --max-output-tokens 256
```

Ordinary profiles: 16384/32, 32768/4096, 65536/4096 (total context/physical batch). Defaults are context 32768 and its candidate batch. Use the guarded launcher for local API. A prompt and its generation must both fit the context. Stop other GPU workloads before loading.

### Server and optional UI

```sh
deployment/rx9070/serve-ordinary.sh 32768 4096
```

For the validated opt-in speculative performance candidate (stop ordinary server first):

```sh
# Verify all three pinned weight hashes first (see model setup).
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb --context 65536 --port 8083
```

See [recommended parameters](EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters). Candidate context allocation and core smoke passed 16K/32K/64K; full certification is deferred. The launcher fixes the measured profile and uses greedy, reasoning-off defaults; agent requests can specify their own reasoning/sampling settings.

For optional UI, stop the first server, prepare the assets (may fetch UI assets), then:

```sh
rake chat_ui
bin/citron --listen 127.0.0.1:8083 --ui --model "$CITRON_MODEL" \
  --gpu "$CITRON_GPU" --context-size 32768 --alias qwen4-35b-a3b-rdna4
```

Open http://127.0.0.1:8083/ in a browser. Do not expose unauthenticated HTTP. Reasoning options: off, low, high, xhigh. The launcher uses reasoning off; direct CLI defaults differ, so specify parameters explicitly for benchmarks. Use max_tokens in HTTP requests and max-output-tokens for CLI. Streaming is supported through stream:true in the JSON body. API compatibility is a subset; consult [monitoring and alias](#http-monitoring-and-alias).

Completion request bodies, including JSON metadata and tools, are limited to 128 MiB; larger bodies receive HTTP 413 and the connection closes. At most eight HTTP clients are admitted at once, with one active inference. See the [security policy](../SECURITY.md) for the trusted-local-client boundary.

For optional llama-swap integration, see [deployment](../deployment/rx9070/README.md). For failures, see [troubleshooting](#troubleshooting). For draft and larger contexts, see [experimental tuning](EXPERIMENTS.md#experimental-tuning), not the ordinary profile.

## Tested model setup

The [validated candidate](evidence/2026-12-14-dflash2-candidate.md) reuses these exact three pinned weights. Verify the adjacent PLE and drafter hashes before using the [recommended launcher](EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters); no new model download or quantization is required if they already match.

The RX 9070 evidence uses **Qwen4-35B-A3B GSQ-RCO IQ3_XXS** and a specific compatible IQ4_NL per-layer embedding (PLE) shard. Weight files are not shipped or automatically downloaded. Obtain files under their own licenses. The original upstream recipe uses the larger Q8_0 n-gram table; this project tested the IQ4_NL table below. Other compatible tables need separate validation.

| File | Source |
|---|---|
| Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf | [ISTA-DASLab model repository](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf | [Unsloth model repository](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), exact historical PLE file |

Use the named first shard and the target-named adjacent second shard. The tested second file may be a symlink to the Unsloth PLE shard. Do not overwrite an existing shard without inspecting it. Use absolute paths to the two local files:

```sh
read -r -p 'Absolute path of target first shard: ' CITRON_MODEL
read -r -p 'Absolute path of tested PLE shard: ' PLE
export CITRON_MODEL
shard2="${CITRON_MODEL%-00001-of-00002.gguf}-00002-of-00002.gguf"
printf '%s  %s\n' \
  6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033 "$CITRON_MODEL" \
  419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 "$PLE" |
  sha256sum -c -
# Only after both hashes match, and if the target-named shard does not exist:
ln -s -- "$PLE" "$shard2"
sha256sum "$CITRON_MODEL" "$shard2"
```

If the target-named second shard already exists, check its hash and use it if it matches; do not replace it blindly. The expected PLE tensor is per_layer_token_embd.weight, IQ4_NL, dimensions [128,160003584], at least 160003086 required rows. Hash and shape identity do not prove quality equivalence with Q8_0 PLE. Catalog contents can change; the hashes, rather than a filename alone, define the tested artifacts.

### Optional experimental drafter

The historical Q8_0 DFlash2 file (Qwen4-35B-A3B-DFlash2-Q8_0.gguf) has SHA-256:

`7edcdaf1c20aa629e2638fbde50310db5f560aa3dabb863cddf47e7bd185ef18`

The upstream [BF16 conversion](https://huggingface.co/gufo-org/Qwen4-35B-A3B-DFlash2-GGUF/resolve/66d7eb473e4a26ce6331e7cf78a2551b439e341a/Qwen4-35B-A3B-DFlash2-BF16.gguf) derives from [RadixArk](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2). The historical recipe uses an appropriate llama-quantize build and retains BF16 selectors:

```sh
llama-quantize --tensor-type 'selector_.*=bf16' \
  Qwen4-35B-A3B-DFlash2-BF16.gguf Qwen4-35B-A3B-DFlash2-Q8_0.gguf q8_0
```

The conversion's bytes can depend on tool revision; verify the output, do not assume a matching hash. The raw drafter is accepted by Citron; no separate Strata pack is interchangeable. See [experimental guide](EXPERIMENTS.md#experimental-tuning). No model distribution rights are implied by the engine license.

## HTTP monitoring and alias

The [validated candidate](evidence/2026-12-14-dflash2-candidate.md) passed ordinary/PF08 core HTTP smoke and matched 512-token HTTP benchmarks; 566.73 tok/s synthetic decode at 100% acceptance. Sustained HTTP and extended candidate lifecycle are deferred. The direct sustained result is not an HTTP throughput measurement.

Monitoring requires no additional dependency, GPU allocation or filesystem polling.

### Routes (GET or HEAD)

| Path | Meaning |
|---|---|
| /health, /api/health, /v1/health, /healthz, /livez | HTTP liveness, 200 status ok |
| /readyz | HTTP accepts requests, 200; graph_ready separately indicates a successfully bound target/draft graph |
| /api/status, /status | Alias, context capacity, graph_ready, busy, queued_requests, draft_enabled, uptime, last outcome, last successful timings |
| /metrics, /api/metrics | Prometheus text exposition 0.0.4 with correct content type |
| /v1/models, /v1/models/{id}, /props, /slots | Existing model discovery/configuration/slot behavior retained |

Cold graph is normal: Vulkan graph allocation occurs on the first inference request. Health and readiness are not GPU probes, memory-fit checks or Kubernetes strict GPU readiness. No fake GPU statistics. Unknown endpoints still 404; unsupported methods 405. --no-metrics disables metrics exposure (collection remains lightweight). No authentication added; keep trusted private network or protect with existing reverse proxy. Status contains no prompt, request IDs, internal paths or per-user labels.

### Alias

Add `--alias qwen4-35b-a3b-rdna4` for the public model. The alias is the advertised ID and returned in raw/chat responses, /v1/models and /props. Exact original GGUF metadata name remains accepted in requests and lookup; unknown model IDs stay 404. Without the option, old behavior is unchanged. Alias is server-only and does not alter tokenizer, weights or cache.

Example launcher argument: `--alias qwen4-35b-a3b-rdna4`. llama-swap useModelName must equal this alias; external proxy model ID and aliases may differ. Health check /v1/models or /health.

### Metrics

All citron_*_total counters are process-local and reset on restart. Request started/completed/failed/cancelled track generation attempts, not rejected request validation or health polls. Active/queued gauges refer to the single inference slot; scrape does not acquire that mutex. Counters prompt_tokens (fresh), cached_tokens, output_tokens, prompt_seconds, decode_seconds, draft_rounds, draft_proposed and draft_accepted represent successful generation accounting only; partial failed or cancelled work is excluded. Cancellation means a connection/IO exception observed during generation, not delivery confirmation after generation. Last successful rates and acceptance are omitted until available. Decode time/rate follows existing Timings semantics (excludes first emitted token); use rate counters for aggregate tokens/seconds with that caveat. No per-token locks or GPU query. Native names are not claimed to match the complete llama.cpp metrics schema.

```sh
curl -fsS http://127.0.0.1:8083/api/health
curl -fsS http://127.0.0.1:8083/readyz
curl -fsS http://127.0.0.1:8083/api/status | jq
curl -fsS http://127.0.0.1:8083/metrics
curl -fsS http://127.0.0.1:8083/v1/models | jq
```

For current integration evidence see [state](STATE.md); validate route and alias behavior with the procedure in [validation](VALIDATION.md). External monitoring clients may need schema adaptation.

## Troubleshooting

Start with the ordinary 16K or 32K profile on a clean environment and one GPU engine. Check stderr and /api/status rather than guessing.

| Symptom | Checks and recovery |
|---|---|
| Build fails on cooperative matrix GLSL extension | Use a recent glslc/shaderc with cooperative-matrix support; inspect glslc --version. The CI uses Ubuntu 26.04 packages. |
| Missing native extension, shaders or dependencies | Run `GIT_LFS_SKIP_SMUDGE=1 git submodule update --init --recursive`, then `rake compile`. Check Git LFS and Ruby development headers. If `ext/citron/langfix.rb` reports a Git LFS pointer, run `git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt` and verify the 30,046,716-byte checkpoint (SHA-256 `5c9126410c4134b38753d3323f0c6848a629fd6fe8ffd919613f4fcbe8b5045b`) before rebuilding. |
| `git lfs install` exits 2 with "Hook already exists: pre-push" | The repo ships a privacy `pre-push` hook under `.githooks`. Inside an existing checkout run `git lfs install --skip-repo` to set the LFS filters without replacing the hook. A fresh clone runs `git lfs install` before the repo exists, so it needs no flag. |
| Wrong GPU or unsupported device | Inspect vulkaninfo --summary; set CITRON_GPU to the verified RX 9070 index. Automatic selection may prefer another supported board. |
| Missing shard / tensor / checksum mismatch | Follow [model setup](#tested-model-setup); the adjacent second shard must match the tested PLE. Do not rename unrelated weights. |
| HTTP 500 on first generation, while health works | Graph is lazy. Inspect server stderr and /api/status; verify memory budget, other GPU engines, model pair and GPU. |
| Memory guard rejects allocation | Stop unrelated engines normally, inspect VRAM/GTT, restart with smaller supported context. Do not disable guard or silently reduce model quality. |
| temporary layout exceeds uint32 | Native batch too large; ordinary profiles already use safe dispatch sizes. In research use explicit microbatch4096 rather than native16384. |
| --experimental required | Remove nonbaseline env flags and use ordinary batch/context, or explicitly opt in with the [research guide](EXPERIMENTS.md#experimental-tuning). |
| Root URL returns 404 | Headless API-only is expected; use /v1/models or build UI and pass --ui. |
| Model not found / llama-swap fails | Match model ID from /v1/models and the proxy useModelName; export paths and GPU in proxy environment. |
| Health green but graph_ready false | HTTP is available, GPU graph not yet allocated; send a small request and inspect outcome. |
| Slow first request or unstable throughput | Separate model load, cold mapped PLE reads, fresh prefill, cached input and decode. Use repeated fixed prompts; check actual output lengths and memory. |
| Greedy output differs across batches | Known numerical investigation remains open. Preserve both outputs and exact prompt/seed/hash; do not weaken verifier checks. |

For the [DFlash2 + PF08 candidate](EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters), use the dedicated launcher rather than setting ambient tuning flags. A 440+ tok/s result is workload-specific: low draft acceptance reduces throughput and is not itself a correctness defect. `REVIEW_REQUIRED` / exit 2 from acceptance diagnostics means remaining evidence is not certified; distinguish it from `BLOCKED` / exit 1. If capacity, parity or guard fails, retain the exact report and return to the ordinary profile; do not disable safeguards.

```sh
bin/citron --version
vulkaninfo --summary
curl -fsS http://127.0.0.1:8083/readyz
curl -fsS http://127.0.0.1:8083/api/status
curl -fsS http://127.0.0.1:8083/metrics
```

For a new bug include source SHA, submodule pins, GPU model and driver, model hashes, context/batch, minimal synthetic fixture, actual token count, reproduction command with placeholders, and redacted error category. Never share raw local file paths, private addresses, machine identifiers, personal prompt contents, weights or credentials. See [security](../SECURITY.md) and [validation](VALIDATION.md#physical-validation-and-reproduction).

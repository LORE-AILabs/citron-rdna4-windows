# Troubleshooting

Start with the ordinary 16K or 32K profile on a clean environment and one GPU engine. Check stderr and /api/status rather than guessing.

| Symptom | Checks and recovery |
|---|---|
| Build fails on cooperative matrix GLSL extension | Use a recent glslc/shaderc with cooperative-matrix support; inspect glslc --version. The CI uses Ubuntu 26.04 packages. |
| Missing native extension, shaders or dependencies | Run `GIT_LFS_SKIP_SMUDGE=1 git submodule update --init --recursive`, then `rake compile`. Check Git LFS and Ruby development headers. If `ext/citron/langfix.rb` reports a Git LFS pointer, run `git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt` and verify the 30,046,716-byte checkpoint (SHA-256 `5c9126410c4134b38753d3323f0c6848a629fd6fe8ffd919613f4fcbe8b5045b`) before rebuilding. |
| `git lfs install` exits 2 with "Hook already exists: pre-push" | The repo ships a privacy `pre-push` hook under `.githooks`. Inside an existing checkout run `git lfs install --skip-repo` to set the LFS filters without replacing the hook. A fresh clone runs `git lfs install` before the repo exists, so it needs no flag. |
| Wrong GPU or unsupported device | Inspect vulkaninfo --summary; set CITRON_GPU to the verified RX 9070 index. Automatic selection may prefer another supported board. |
| Missing shard / tensor / checksum mismatch | Follow [model setup](rx9070/MODEL-SETUP.md); the adjacent second shard must match the tested PLE. Do not rename unrelated weights. |
| HTTP 500 on first generation, while health works | Graph is lazy. Inspect server stderr and /api/status; verify memory budget, other GPU engines, model pair and GPU. |
| Memory guard rejects allocation | Stop unrelated engines normally, inspect VRAM/GTT, restart with smaller supported context. Do not disable guard or silently reduce model quality. |
| temporary layout exceeds uint32 | Native batch too large; ordinary profiles already use safe dispatch sizes. In research use explicit microbatch4096 rather than native16384. |
| --experimental required | Remove nonbaseline env flags and use ordinary batch/context, or explicitly opt in with the [research guide](rx9070/EXPERIMENTAL.md). |
| Root URL returns 404 | Headless API-only is expected; use /v1/models or build UI and pass --ui. |
| Model not found / llama-swap fails | Match model ID from /v1/models and the proxy useModelName; export paths and GPU in proxy environment. |
| Health green but graph_ready false | HTTP is available, GPU graph not yet allocated; send a small request and inspect outcome. |
| Slow first request or unstable throughput | Separate model load, cold mapped PLE reads, fresh prefill, cached input and decode. Use repeated fixed prompts; check actual output lengths and memory. |
| Greedy output differs across batches | Known numerical investigation remains open. Preserve both outputs and exact prompt/seed/hash; do not weaken verifier checks. |

For the [DFlash2 + PF08 candidate](rx9070/DFLASH2-PARAMETERS.md), use the dedicated launcher rather than setting ambient tuning flags. A 440+ tok/s result is workload-specific: low draft acceptance reduces throughput and is not itself a correctness defect. `REVIEW_REQUIRED` / exit 2 from acceptance diagnostics means remaining evidence is not certified; distinguish it from `BLOCKED` / exit 1. If capacity, parity or guard fails, retain the exact report and return to the ordinary profile; do not disable safeguards.

```sh
bin/citron --version
vulkaninfo --summary
curl -fsS http://127.0.0.1:8083/readyz
curl -fsS http://127.0.0.1:8083/api/status
curl -fsS http://127.0.0.1:8083/metrics
```

For a new bug include source SHA, submodule pins, GPU model and driver, model hashes, context/batch, minimal synthetic fixture, actual token count, reproduction command with placeholders, and redacted error category. Never share raw local file paths, private addresses, machine identifiers, personal prompt contents, weights or credentials. See [security](../SECURITY.md) and [validation](rx9070/VALIDATION.md).

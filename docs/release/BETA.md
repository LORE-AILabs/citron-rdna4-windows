# Focused beta 0.1.0-beta.1

Separate [validated DFlash2 + PF08 candidate](../rx9070/results/2026-12-14-dflash2-candidate.md) is available by explicit opt-in; it does not change the supported ordinary contract or mandatory gates.

Focused independent candidate. Release scope: ordinary text inference 16/32/64K, single RX 9070/Linux RADV, single active request, GSQ-RCO IQ3_XXS + validated PLE. DFlash2, PF08 and 128K/256K are explicit experiments, not supported. Other models/GPUs, loop adapter, LangFix, native16K batch, active KV streaming and multi-tenant operation excluded. Do not claim experimental speed as supported throughput.

## Model and environment

Historical tested pair (verify exact files, including symlink target); see [model setup](../rx9070/MODEL-SETUP.md):
- [ISTA-DASLab target](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF): Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf SHA256 6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033.
- [Unsloth PLE](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF): Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf SHA256 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4. The adjacent target-named shard2 symlink must resolve to this specific file (IQ4_NL, [128,160003584]). Other compatible shards require separate quality validation. No automatic model downloads.
- Historical submodules llama.cpp 7258196bf3df9cd7d78e8a00111f5412cf8c55da; LangFix 437916421358627f2f0c8b4d43002bdb8feaa6a9; record actual final gitlinks.
- Ubuntu 26.04, RX 9070 16304 MiB board, Mesa RADV 26.2.4, Vulkan 1.4.354. Record actual versions, not assumed.

## Mandatory gates before publication

| Gate | Acceptance evidence |
|---|---|
| R0 identity | New independent non-fork repo, default main from a sanitized source snapshot, Issues enabled; original repo unchanged. |
| R1 build | Clean clone recursive with Git LFS fetched for deps/qwen4-langfix; rake release_check passes (native, portable, Ruby suite, every production SPIR-V validated); clean-machine headless install. |
| R2 correctness | Stable greedy expected-token fixtures, same-token reference/logit investigation of known 21/23 top-1 result and batch inconsistency; no unexplained critical divergence. Sampled outputs finite and valid, stop/UTF8/tool behavior. |
| R3 physical fit | 16K/32K/64K near capacity (input plus output within cap) at approved batch, measured >=512 MiB reserve, no unintended spill, guard rejection and recovery. 3 repeats, 4096-output generation where room allows. |
| R4 server | Cold/warm/session-isolated cache parity, JSON and SSE errors, monitoring routes before/during/after inference, alias, cancellation and rewind/edited prompts, llama-swap switch/restart. 30 min minimum soak + 50 requests; no OOM, stale state or sustained memory growth. |
| R5 supply chain | Review pinned dependencies/notices, source-only tag, reproducible source checksum and commit pin, CI passed at candidate SHA, no weights/secrets, redacted evidence. |
| R6 publication | Maintainer verifies all prior gates on same immutable candidate SHA; create annotated v0.1.0-beta.1 tag; mark GitHub release prerelease. Do not tag if any gate failed or unknown. |

No performance floor for the first beta unless separately approved; controlled benchmarks document regression vs prior validated baseline (investigate >3% on secondary workloads and >5% loss on primary). Do not compare different prompts, cache states or output counts. A 128K ordinary smoke is historical evidence only, not beta support. No requirement for XTX physical validation for this RX 9070-only beta.

## Local execution

From clean clone, fetch the pinned LangFix LFS object (`git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt`), stop all other GPU engines. Set CITRON_MODEL and CITRON_GPU to verified values. Capture git rev-parse HEAD, git submodule status --recursive, ruby -v, glslc --version, vulkaninfo --summary, lspci, model SHA256, DRM card and idle VRAM/GTT. Run JOBS=8 rake release_check and diagnostics/rx9070-matrix.rb --help before using pinned exact CLI. Run ordinary matrix at 16/32/64K with batch 32/4096/4096; use distinct fixed synthetic near-limit fixtures plus stable reference oracle. Include 22K/4096-output at 32K or 64K, 3 warmup-excluded repeats per configuration.

Start each profile sequentially via deployment/rx9070/serve-ordinary.sh; run ruby diagnostics/rx9070-api-smoke.rb and ruby diagnostics/beta-api-smoke.rb. Test genuine disconnected SSE, prompt edits, context overrun, competing GPU allocation guard with safe controlled limits, sampled generation and repeated requests. Capture actual peak VRAM/GTT, process RSS and per-request counters. Stop server before switching. Run llama-swap config validation and actual switching, then re-run smoke. Record failure details rather than masking errors.

Run security review of network surface, GGUF trust boundary, logs, HTTP request validation, and dependency licenses; fix critical findings before publishing. CI is not GPU evidence. Record exact commands, source hash, model hashes, driver, fixture hashes, outcomes and redacted logs in docs/release/STATUS.md or linked evidence. If unresolved correctness remains, narrow supported mode with owner approval or keep release blocked.

## Migration and publication

The independent repository is established. For a clean checkout:

    git lfs install
    GIT_LFS_SKIP_SMUDGE=1 git clone --recurse-submodules https://github.com/tmasabari/citron-rdna4.git
    cd citron-rdna4
    git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt

Enable Issues, protect main, set project description and topics. Keep the private development archive separate; do not import its history into this public project. After all gates pass, tag the tested commit and publish prerelease using GitHub CLI/UI. Source-only: git archive from exact tag, SHA256SUMS, release evidence and recursive clone instructions. Do not distribute binaries, bundled UI assets, or weights until third-party audit and portability validation. Release automation should prepare artifacts only; no automatic publication of unverified candidate.

## Automated local gate driver

Set CITRON_MODEL, CITRON_GPU, CITRON_DRM_CARD, CITRON_PROMPT_16K, CITRON_PROMPT_32K, CITRON_PROMPT_64K and CITRON_PROMPT_22K. Use synthetic raw fixtures sized by the actual tokenizer; each near-limit fixture must be within 2048 tokens of its configured capacity while leaving 256 output tokens. The 22K fixture must leave 4096 output tokens and force sustained generation (early EOS does not pass). Stop other GPU engines; use a dedicated local port and install curl, vulkaninfo and lspci.

    bash diagnostics/beta-acceptance.sh

The driver verifies the exact model hashes, builds/tests, runs sequential matrix and strict emitted-count/VRAM checks, then exercises API/cache/SSE and a minimum 30-minute/50-request soak on 64K. Evidence stays under build/beta-evidence (ignored); review memory trend and actual cancellation metrics. Remaining manual checks: reference logits and stable greedy fixtures, explicit budget rejection/recovery, llama-swap switching, clean install, CI, security and notice review. Never tag merely because this script exits zero.

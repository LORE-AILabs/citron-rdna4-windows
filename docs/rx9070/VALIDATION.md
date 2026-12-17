# RX 9070 validation and reproduction

**Current candidate milestone:** Validated fixed-width DFlash2 + PF08 candidate: 535.75 tok/s over 4096 emitted synthetic tokens (99.17% acceptance), 318.16 tok/s on a 22,014-input/512-output agent fixture, and exact greedy token-ID parity. Single measured trials after warmup; workload-specific, not production certification. Five-repeat performance statistics, sustained HTTP, nondegenerate sampled token distributions, near-capacity fits, extended draft lifecycle/soak and live llama-swap switching remain deferred, not passed. Adaptive optimization, new kernels, native large batches and 128K/256K are separate research. Ordinary beta defaults, guards and publication gates are unchanged. [Evidence](results/2026-12-14-dflash2-candidate.md) and [future full qualification procedure](DFLASH2-SUPPORT-CANDIDATE.md).

EX05 has a separate [frozen experimental reference](results/2026-12-14-ex05-baseline.md) with 103/103 strict physical cases and matched greedy output. Reuse that evidence for unchanged code; repeat affected parity and regression checks on changes. Five measured trials and direct sampled device-distribution characterization remain follow-up research. Do not rerun ordinary beta acceptance merely for documentation changes.

Current beta scope: ordinary 16K/32K/64K, 32/4096/4096 physical batches, exact [tested model](MODEL-SETUP.md). Historical research gates for 128K/256K DFlash2 remain open and deferred; they are not required modes in the focused beta.

## 1. Verify build and source

```sh
git lfs install --skip-repo
GIT_LFS_SKIP_SMUDGE=1 git submodule update --init --recursive
git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt
git rev-parse HEAD
JOBS=8 rake release_check
ruby diagnostics/check-public-tree.rb
ruby diagnostics/check-public-history.rb
```

No GPU inference is needed for build CI. Record actual driver/device properties locally. Set CITRON_MODEL, CITRON_GPU and CITRON_DRM_CARD (matching selected GPU sysfs directory) using local enumeration. Stop other GPU engines. Use a clean shell with ordinary flags.

## 2. Run a reproducible ordinary benchmark

Set PROMPT to a preformatted synthetic raw prompt file, actual length within context minus generation. Do not pass private chats. With explicit context/batch and mode, the matrix avoids historical experimental defaults:

```sh
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512 CITRON_VRAM_RESERVE_MIB=512
ruby diagnostics/rx9070-matrix.rb --modes ordinary \
  --model "$CITRON_MODEL" --gpu "$CITRON_GPU" --drm-card "$CITRON_DRM_CARD" \
  --prompt "$PROMPT" --contexts 32768 --batches 4096 \
  --limit 256 --warmups 1 --repeats 3 --temperature 0 --seed 42 --hash-models
```

Use --dry-run to inspect the planned commands. Run separately at 16384/32 and 65536/4096 with matching prompt fixtures. Use explicit --experimental on both the matrix and direct benchmark wrapper for research modes; inspect --dry-run first. Ordinary acceptance does not opt in. The historical default matrix includes experiments, so specify --modes ordinary and explicit context/batch or explicitly opt in. For the full gate driver set CITRON_PROMPT_16K, CITRON_PROMPT_32K, CITRON_PROMPT_64K, CITRON_PROMPT_22K to synthetic fixtures sized by the actual tokenizer (near-capacity within 2048 tokens and leave 256 output; 20K–24K fixture allows 4096 output).

```sh
bash diagnostics/beta-acceptance.sh
```

The driver checks model hashes, builds/tests, sequential matrix, exact output count and sampled VRAM reserve, API and soak. Output stays under ignored build directories. Early EOS is not a sustained generation pass.

## 3. Required acceptance

- Independent CPU reference/logit investigation and stable greedy token fixtures; batch differences and 21/23 top-1 comparison are unresolved.
- Near-limit actual inference at all three ordinary profiles, three repetitions, headroom at least configured 512 MiB, guard rejection/recovery, no silent fallback.
- JSON/SSE, cache edit/rewind/isolation, stop, sampled generation, real disconnect and recovery, llama-swap switching; at least 30 minutes and 50 requests on long profile, memory trend review.
- Final clean install and CI, security/license/source-only release checks.

Use [beta gate contract](../release/BETA.md) for exact release criteria. Use [comparison protocol](COMPARISON-METHOD.md) for matched engine workloads. Historical experimental diagnostics are in [PF08](PF08-CORRECTNESS.md), [DFlash2](DFLASH-RDNA4-PARITY.md) and [prefill](PF06-PF08-OPTIMIZATION.md); no relaxed thresholds or active KV streaming claims.

Publish only anonymized compact evidence: source, model and fixture hashes; backend/driver, actual input/output, timing boundaries, median/range, memory counters and correctness. Keep raw logs outside Git.

Replay current-format soak evidence with `ruby diagnostics/soak-validation.rb SOAK.jsonl`. Legacy logs lacking boundary metrics are partial only. See [remediation](../release/REMEDIATION.md) for the targeted hardware closure sequence.

# Recommended DFlash2 + PF08 candidate parameters

**Validated performance and deployment candidate**, separate from the ordinary beta defaults. The [physical record](results/2026-12-14-dflash2-candidate.md) establishes matched greedy performance and selected API/context smoke only. No full production support, no universal throughput promise. Use native Linux RADV RX 9070 16 GiB and the exact [target, PLE and Q8_0 drafter](MODEL-SETUP.md).

## Default setup

From the repository root, stop other GPU engines. Export absolute paths for CITRON_MODEL and CITRON_DRAFT (or pass --model/--draft explicitly). Verify the adjacent PLE shard and all SHA-256 hashes before launch. If one RX 9070 is present, leave CITRON_GPU unset to auto-detect the discrete card; otherwise set the verified Vulkan index. The launcher validates an explicit GPU index and rejects the integrated GPU.

```sh
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb
```

The launcher uses loopback port 8083 and alias qwen4-35b-a3b-rdna4. `--context 16384`, `--context 32768` or `--context 65536` (default) selects the tested allocation. `--port N` changes only the port. `--gpu N` overrides the inherited CITRON_GPU value. `--help` prints usage. It removes inherited CITRON_* tuning flags from the child process and applies the canonical profile from `lib/citron/dflash_candidate.rb`; it does not modify the calling shell. Weight hash verification is a separate setup step, not repeated on every server launch. One active engine and one active request. No remote binding or authentication.

| CLI option | Recommended value | Reason |
|---|---|---|
| --experimental | on (explicit) | Ordinary contract unchanged |
| --context-size | 65536 | Default candidate allocation, not near-limit certification |
| --prefill-batch | 16384 | Logical request, not native physical width |
| --dflash2-width | 8 | Verified speculative window |
| --dflash2-confidence | 0.35 | Frozen cutoff, not a universal optimum |
| --no-dflash2-adaptive | enabled | Fixed mode preferred; adaptive not faster on EX05 fixture |
| --cache-sessions | 1 | Tested candidate resident session policy |
| --cache-ram | 4096 MiB | Host cache payload budget |
| --reasoning | off | Reproducible launcher default; agents may request a different effort |
| --temperature | 0 | Greedy baseline; request nonzero only as desired, sampled equivalence deferred |
| --seed | 42 | Baseline reproducibility |
| --top-k / --top-p / --min-p | 20 / 0.95 / 0 | Matched sampling defaults |
| --presence-penalty / --repetition-penalty | 0 / 1 | Neutral penalties |

## Environment parameters applied by launcher

| Parameter | Value | Decision |
|---|---|---|
| CITRON_HOST_STAGING | 1 | Preserve host staging |
| CITRON_VRAM_GUARD_MIB | 512 | Do not reduce |
| CITRON_VRAM_RESERVE_MIB | 512 | Do not reduce |
| CITRON_RDNA4_DELTA_PARITY | 1 | Corrected verifier/commit arithmetic |
| CITRON_DFLASH_VERIFY | block | Fast verified block path |
| CITRON_RDNA4_PREFILL_DELTA | wave2 | Frozen prefill baseline |
| CITRON_RDNA4_PREFILL_BACKBONE | 128 | Frozen tile |
| CITRON_RDNA4_PREFILL_ROUTED | 64 | Frozen tile |
| CITRON_RDNA4_PREFILL_OPERANDS | default | Direct variant not promoted |
| CITRON_RDNA4_PREFILL_GRID | default | Stream variant not promoted |
| CITRON_PREFILL_MICROBATCH | 4096 | Actual GPU width; native16384 remains blocked |
| CITRON_PREFILL_CHECKPOINT_TOKENS | 32768 | Frozen checkpoint span |
| CITRON_PREFILL_REUSABLE_TAILS | 1 | Reusable schedules |
| CITRON_PREFILL_SHORT_TAILS | 1 | Corrected eight-row committed PF08 |

Do not export these flags into the ordinary launcher. The candidate script applies them itself. For agent usage, set `reasoning_effort` and `temperature` per request as needed; the fixed DFlash2 mode remains selected. Performance varies with prompt, acceptance, penalties, sampling and output length. See [API monitoring](HTTP-MONITORING.md), [validation](VALIDATION.md) and [candidate limitations](DFLASH2-SUPPORT-CANDIDATE.md). The supplied ordinary llama-swap profile remains unchanged; candidate live switching is deferred.

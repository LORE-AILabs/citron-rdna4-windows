# Experiments and research disposition

Experimental configurations are explicitly opt-in, never the ordinary beta defaults. [State](STATE.md) and [validation](VALIDATION.md) govern publication.

| Track | Disposition |
|---|---|
| EXP01–EXP07 | Post-beta research; #6/#8 numerical work and PR #11 residual HTTP hardening selected for [conditional post-beta deferral](VALIDATION.md#conditional-post-beta-deferrals). #10 controlled recovery is validated; #19 remains mandatory R3 work: review collected physical evidence and rerun only invalidated checks (see [STATE.md](STATE.md)). |
| EX05 | Frozen reference; 103/103 strict physical cases; six inconclusive follow-ups, not complete qualification. [Evidence](evidence/2026-12-14-ex05-baseline.md). |
| DFlash2 + PF08 | Fixed width8 candidate; 535.75 tok/s synthetic 4096-output at 99.17% acceptance; 318.16 tok/s matched agent fixture. Exact greedy parity in tested workloads. Single runs; repeatability, sampled equivalence, sustained HTTP, extended lifecycle/soak remain deferred. [Evidence](evidence/2026-12-14-dflash2-candidate.md). |
| EX06 | Reported static 128K/256K near-capacity, native physical4096, rollback and matched greedy parity; 256K 148.86/415.31 ordinary/DFlash2 tok/s, reserve satisfied. Independent fully resident reference BLOCKED; not certified. Native8192/16384 and dynamic streaming deferred. [EX06-PR-CLOSURE](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/EX06-PR-CLOSURE.md). |
| Hermes long context | Historical workload-specific 128K/256K remediation and smoke, not full certification. [HERMES-256K-VALIDATION-ADDENDUM](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/HERMES-256K-VALIDATION-ADDENDUM.md). |
| MP00 | Retain L0 compact layout, freeze L2 SoA; 23/24 microbenchmark pairs regressed, no end-to-end performance proof. MP01 not justified. [Evidence](evidence/2026-12-16-mp00-f-validation.md). |
| Active KV streaming | Design only; not implemented. [KV-STREAMING-DESIGN](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/KV-STREAMING-DESIGN.md). |

## Recommended DFlash2 + PF08 candidate parameters

**Validated performance and deployment candidate**, separate from the ordinary beta defaults. The [physical record](evidence/2026-12-14-dflash2-candidate.md) establishes matched greedy performance and selected API/context smoke only. No full production support, no universal throughput promise. Use native Linux RADV RX 9070 16 GiB and the exact [target, PLE and Q8_0 drafter](GUIDE.md#tested-model-setup).

### Default setup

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

### Environment parameters applied by launcher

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

Do not export these flags into the ordinary launcher. The candidate script applies them itself. For agent usage, set `reasoning_effort` and `temperature` per request as needed; the fixed DFlash2 mode remains selected. Performance varies with prompt, acceptance, penalties, sampling and output length. See [API monitoring](GUIDE.md#http-monitoring-and-alias), [validation](VALIDATION.md#physical-validation-and-reproduction) and [candidate limitations](https://github.com/tmasabari/citron-rdna4/blob/83dea1ba76c84471843b6fde40f2bdd94b96dd19/docs/rx9070/DFLASH2-SUPPORT-CANDIDATE.md). The supplied ordinary llama-swap profile remains unchanged; candidate live switching is deferred.

## Experimental tuning

The fixed DFlash2 + PF08 profile is a validated performance and deployment candidate, not the supported ordinary beta profile. Other settings remain research configurations. Use a separate shell and stop other GPU engines. CLI requires --experimental. Explicitly retain memory guards because experimental CLI bypasses ordinary policy validation. Never remove guard checks to force fit.

### DFlash2 and PF08

**Recommended default launcher** (64K, fixed width8/PF08):

```sh
# Verify all three pinned weight hashes first (see model setup).
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb --context 65536 --port 8083
```

See [complete parameter table](#recommended-dflash2--pf08-candidate-parameters) and [latest measured results](evidence/2026-12-14-dflash2-candidate.md). The following manual reference is retained for research; benchmark defaults are reasoning off, temperature 0, seed 42, top-k20/top-p0.95/min-p0, neutral penalties. The launcher is authoritative.

Use the exact [model and drafter](GUIDE.md#tested-model-setup). Set CITRON_MODEL, CITRON_GPU and the absolute Q8_0 drafter path in CITRON_DRAFT. The following is the frozen EX05 fixed-window + PF08 experimental reference at 64K logical16384/physical4096. Verify the discrete GPU index with `vulkaninfo --summary` rather than assuming GPU 0:

```sh
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512 CITRON_VRAM_RESERVE_MIB=512
export CITRON_RDNA4_DELTA_PARITY=1 CITRON_DFLASH_VERIFY=block
export CITRON_RDNA4_PREFILL_DELTA=wave2
export CITRON_RDNA4_PREFILL_BACKBONE=128 CITRON_RDNA4_PREFILL_ROUTED=64
export CITRON_RDNA4_PREFILL_OPERANDS=default CITRON_RDNA4_PREFILL_GRID=default
export CITRON_PREFILL_MICROBATCH=4096 CITRON_PREFILL_CHECKPOINT_TOKENS=32768
export CITRON_PREFILL_REUSABLE_TAILS=1 CITRON_PREFILL_SHORT_TAILS=1
bin/citron --experimental --listen 127.0.0.1:8083 \
  --model "$CITRON_MODEL" --draft "$CITRON_DRAFT" --gpu "$CITRON_GPU" \
  --context-size 65536 --prefill-batch 16384 \
  --dflash2-width 8 --dflash2-confidence 0.35 --no-dflash2-adaptive \
  --cache-sessions 1 --cache-ram 4096 --reasoning off \
  --temperature 0 --seed 42 --top-k 20 --top-p 0.95 --min-p 0 \
  --presence-penalty 0 --repetition-penalty 1 \
  --alias qwen4-35b-a3b-rdna4
```

The [frozen EX05 record](evidence/2026-12-14-ex05-baseline.md) documents 103/103 strict cases, 57 passes, zero failures and six inconclusive checks. Single warmup-excluded measured rates: 616.23/219.71 tok/s short prefill/decode; 3903.05/318.12 long. For the benchmark, request temperature=0 and the identical recorded sampling settings and fixture; nonzero-temperature or reasoning-high requests are not a throughput guarantee. PF08 requires the corrected parity path and compatible graph; legacy mode25 remains retired. Keep experimental opt-in, no ordinary default change. Repeatability and direct sampled distribution evidence remain open.

| Control | Decision |
|---|---|
| wave2 / backbone128 / routed64 | Experimental measured baseline; do not substitute smaller tiles by default |
| PF06 direct operands | Opt-in research; combined performance regressed |
| PF07 streamed grid | Opt-in research; not promoted |
| PF08 eight-row tails | Preferred frozen experimental opt-in; exact short/long checkpoint parity passed |
| Adaptive DFlash2 | Greedy parity passed; higher acceptance but no speed gain in smoke; leave off for the reference |
| Native 16384 physical | Not runnable on the tested layout; use explicit microbatch4096 |
| 128K ordinary | Historical near-limit probe, not beta support |
| 128K DFlash2 / 256K | Static EX06 reduced scope hardware evidence accepted; independent reference and production certification remain blocked |

Return to a clean shell with experimental variables unset and the ordinary launcher for beta tests. Do not set a fixed board capacity based on another machine. The actual GPU budget and workload matter. See [benchmark](../benchmark.md), [architecture](PROJECT.md#architecture), [physical validation](VALIDATION.md#physical-validation-and-reproduction).


## Issue #7 deferred explorations

The current cache validation is limited to reproducing cold/live/parked/edited
dispatch and exact-token parity. No experimental optimization is promoted
and no release gate is waived. The following are explicitly deferred:

| ID | Exploration | Disposition |
|---|---|---|
| EXP01 | Universal batch-invariant GPU kernels | #6, conditional post-beta after required R2 disposition |
| EXP02 | Shader-level numerical divergence research | #6/#8, post-beta after required R2 disposition; not a cache-lifecycle fix |
| EXP03 | Recurrent-state precision redesign | Deferred; no identified failing operation yet |
| EXP04 | New checkpoint storage architecture | Deferred; retain existing checkpoint ownership and budget |
| EXP05 | Speculative decoding algorithm redesign | Out of scope; DFlash2 remains experimental |
| EXP06 | Cross-vendor GPU reproducibility | Out of scope for the RX 9070 candidate |
| EXP07 | General cache performance research | Deferred; measure only matched affected paths if replay is required |

A schedule-aware selective replay policy is conditional on physical evidence,
not part of the current production contract. See [validation](VALIDATION.md#issue-7-prefix-cache-schedule-parity).

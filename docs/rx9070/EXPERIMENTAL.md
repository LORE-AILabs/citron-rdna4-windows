# Experimental RX 9070 tuning

The fixed DFlash2 + PF08 profile is a validated performance and deployment candidate, not the supported ordinary beta profile. Other settings remain research configurations. Use a separate shell and stop other GPU engines. CLI requires --experimental. Explicitly retain memory guards because experimental CLI bypasses ordinary policy validation. Never remove guard checks to force fit.

## DFlash2 and PF08

**Recommended default launcher** (64K, fixed width8/PF08):

```sh
# Verify all three pinned weight hashes first (see model setup).
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb --context 65536 --port 8083
```

See [complete parameter table](DFLASH2-PARAMETERS.md) and [latest measured results](results/2026-12-14-dflash2-candidate.md). The following manual reference is retained for research; benchmark defaults are reasoning off, temperature 0, seed 42, top-k20/top-p0.95/min-p0, neutral penalties. The launcher is authoritative.

Use the exact [model and drafter](MODEL-SETUP.md). Set CITRON_MODEL, CITRON_GPU and the absolute Q8_0 drafter path in CITRON_DRAFT. The following is the frozen EX05 fixed-window + PF08 experimental reference at 64K logical16384/physical4096. Verify the discrete GPU index with `vulkaninfo --summary` rather than assuming GPU 0:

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

The [frozen EX05 record](results/2026-12-14-ex05-baseline.md) documents 103/103 strict cases, 57 passes, zero failures and six inconclusive checks. Single warmup-excluded measured rates: 616.23/219.71 tok/s short prefill/decode; 3903.05/318.12 long. For the benchmark, request temperature=0 and the identical recorded sampling settings and fixture; nonzero-temperature or reasoning-high requests are not a throughput guarantee. PF08 requires the corrected parity path and compatible graph; legacy mode25 remains retired. Keep experimental opt-in, no ordinary default change. Repeatability and direct sampled distribution evidence remain open.

| Control | Decision |
|---|---|
| wave2 / backbone128 / routed64 | Experimental measured baseline; do not substitute smaller tiles by default |
| PF06 direct operands | Opt-in research; combined performance regressed |
| PF07 streamed grid | Opt-in research; not promoted |
| PF08 eight-row tails | Preferred frozen experimental opt-in; exact short/long checkpoint parity passed |
| Adaptive DFlash2 | Greedy parity passed; higher acceptance but no speed gain in smoke; leave off for the reference |
| Native 16384 physical | Not runnable on the tested layout; use explicit microbatch4096 |
| 128K ordinary | Historical near-limit probe, not beta support |
| 128K DFlash2 / 256K | Guarded 128K draft rejected; 256K unverified |

Return to a clean shell with experimental variables unset and the ordinary launcher for beta tests. Do not set a fixed board capacity based on another machine. The actual GPU budget and workload matter. See [benchmark](../../benchmark.md), [architecture](ARCHITECTURE.md), [physical validation](VALIDATION.md).

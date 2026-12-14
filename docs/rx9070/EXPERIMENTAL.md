# Experimental RX 9070 tuning

These settings are research configurations, not the supported ordinary beta profile. Use a separate shell and stop other GPU engines. CLI requires --experimental. Explicitly retain memory guards because experimental CLI bypasses ordinary policy validation. Never remove guard checks to force fit.

## DFlash2 and PF08

Use the exact [model and drafter](MODEL-SETUP.md). Set CITRON_MODEL, CITRON_GPU and the absolute Q8_0 drafter path in CITRON_DRAFT. Example research configuration derived from historical 64K logical16384/physical4096 tests:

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
  --dflash2-width 8 --dflash2-confidence 0.35 \
  --cache-sessions 1 --cache-ram 4096 --reasoning high \
  --alias qwen4-35b-a3b-rdna4
```

This is an example, not a new verified performance preset. For controlled fixed-width greedy comparison, set --temperature 0 --no-dflash2-adaptive; keep identical settings and change only the candidate flag. Do not mix that comparison with live agent rates. PF08 requires the corrected parity path and compatible graph; legacy 16-row tail mode was retired. Selected tests: [29 accepted-prefix cases](DFLASH-RDNA4-PARITY.md), [78 PF08 strict executions](PF08-CORRECTNESS.md); diverse and sampled prompts, cache/cancel stress, end-to-end reference parity remain open.

| Control | Decision |
|---|---|
| wave2 / backbone128 / routed64 | Experimental measured baseline; do not substitute smaller tiles by default |
| PF06 direct operands | Opt-in research; combined performance regressed |
| PF07 streamed grid | Opt-in research; not promoted |
| PF08 eight-row tails | Opt-in; targeted parity passes, further validation needed |
| Native 16384 physical | Not runnable on the tested layout; use explicit microbatch4096 |
| 128K ordinary | Historical near-limit probe, not beta support |
| 128K DFlash2 / 256K | Guarded 128K draft rejected; 256K unverified |

Return to a clean shell with experimental variables unset and the ordinary launcher for beta tests. Do not set a fixed board capacity based on another machine. The actual GPU budget and workload matter. See [benchmark](../../benchmark.md), [architecture](ARCHITECTURE.md), [physical validation](VALIDATION.md).

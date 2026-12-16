# Documentation

Citron-RDNA4 targets a single RX 9070, 16 GiB, Linux/RADV. Start with the product guides; historical research is separate from the current beta contract.

## Use the engine

- [Getting started](GETTING-STARTED.md) — installation, CLI and API.
- [Model setup](rx9070/MODEL-SETUP.md) — exact GGUF and PLE pair.
- [Deployment](../deployment/rx9070/README.md) — guarded profiles, llama-swap and monitoring.
- [Troubleshooting](TROUBLESHOOTING.md) — common failures and recovery.
- [Experimental tuning](rx9070/EXPERIMENTAL.md) — DFlash2 and PF08 opt-in.
- [Frozen EX05 baseline](rx9070/results/2026-12-14-ex05-baseline.md) — matched benchmarks, physical parity, exact reference and remaining exploration.

- [Validated DFlash2 + PF08 candidate](rx9070/results/2026-12-14-dflash2-candidate.md) — sustained 535.75 tok/s synthetic and matched smoke.
- [Recommended DFlash2 parameters](rx9070/DFLASH2-PARAMETERS.md) — guarded default setup and runtime settings.

## Performance and development

- [Benchmarks](../benchmark.md) — three-engine comparison.
- [Comparison protocol](rx9070/COMPARISON-METHOD.md) — matched-run design and Strata configuration provenance.
- [Architecture](rx9070/ARCHITECTURE.md) — compute and memory decisions.
- [Validation](rx9070/VALIDATION.md) — current physical acceptance workflow.
- [Monitoring API](rx9070/HTTP-MONITORING.md) — semantics and counters.
- [Beta contract](release/BETA.md), [release ledger](release/STATUS.md), [third-party notices](release/THIRD-PARTY.md), [privacy](release/PORTABILITY.md).

## Historical engineering evidence

The following records describe prior development, including rejected experiments. They are not current release instructions.

- [Physical report and test methods](rx9070/results/2026-12-13-local.md) and [compact evidence](rx9070/results/2026-12-13-logs/)
- [Engineering ledger](rx9070/STATUS.md), [review](rx9070/LOCAL-EXECUTION-REVIEW.md), [historical gate design](rx9070/IMPLEMENTATION.md)
- [DFlash2 parity](rx9070/DFLASH-RDNA4-PARITY.md), [prefill research](rx9070/RDNA4-PREFILL-OPTIMIZATION.md), [PF06–PF08 research](rx9070/PF06-PF08-OPTIMIZATION.md), [PF08 correction](rx9070/PF08-CORRECTNESS.md)
- [KV streaming design — not implemented](rx9070/KV-STREAMING-DESIGN.md), [historical handover](rx9070/CONSOLIDATED-HANDOVER.md)
- [MP00 native modelpack research](rx9070/RDNA4-NATIVE-MODELPACK-RESEARCH.md), [MP00-F validation and disposition](rx9070/results/2026-12-16-mp00-f-validation.md) — SoA L2 frozen; retain L0
- [Upstream RDNA3 benchmark archive](https://github.com/kazuho/citron/blob/1dae5ce55c21ef3165d47774005605222fc0f6f6/benchmark.md)

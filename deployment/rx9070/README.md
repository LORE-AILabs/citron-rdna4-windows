# Deploy Citron-RDNA4 on RX 9070

Follow [getting started](../../docs/GUIDE.md#getting-started) and [model setup](../../docs/GUIDE.md#tested-model-setup) first. Export CITRON_MODEL and CITRON_GPU; use actual Vulkan enumeration. Ordinary profiles (context / physical batch):

| Profile | Command |
|---|---|
| 16K | deployment/rx9070/serve-ordinary.sh 16384 32 |
| 32K | deployment/rx9070/serve-ordinary.sh 32768 4096 |
| 64K | deployment/rx9070/serve-ordinary.sh 65536 4096 |

Default port 8083; supply optional third argument for another port. All advertise qwen4-35b-a3b-rdna4 and use host staging, fixed 512 MiB guard and reserve, two sessions and 4096 MiB host cache payload budget. Stop other engines; only one active inference.

## Recommended opt-in DFlash2 + PF08 candidate

```sh
# Verify all three pinned weight hashes first (see model setup).
export CITRON_MODEL="$MODEL" CITRON_DRAFT="$DRAFT"
ruby deployment/rx9070/serve-dflash2-candidate.rb --context 65536 --port 8083
```

Use `--context 16384`, `32768` or `65536` (default). The candidate launcher validates the selected discrete RX 9070, isolates inherited experimental environment, fixes width8/confidence0.35/PF08 and retains 512 MiB guard/reserve. One session, 4096 MiB host cache, reasoning off and greedy defaults. Explicitly opt in; the ordinary launchers above remain unchanged. Validated fixed-width DFlash2 + PF08 candidate: 535.75 tok/s over 4096 emitted synthetic tokens (99.17% acceptance), 318.16 tok/s on a 22,014-input/512-output agent fixture, and exact greedy token-ID parity. Single measured trials after warmup; workload-specific, not production certification.

[Parameter reference](../../docs/EXPERIMENTS.md#recommended-dflash2--pf08-candidate-parameters) · [Physical evidence](../../docs/evidence/2026-12-14-dflash2-candidate.md). The supplied ordinary llama-swap config is unchanged; use the candidate standalone until its proxy switching is validated.

## llama-swap

llama-swap is an optional external integration, not required for standalone Citron or beta acceptance. Use the supplied [configuration](llama-swap.yaml) with a compatible llama-swap version (historical smoke used v279). From repo root:

```sh
export CITRON_ROOT="$PWD"
# CITRON_MODEL and CITRON_GPU must be exported in the proxy environment.
llama-swap -listen 127.0.0.1:8090 -config deployment/rx9070/llama-swap.yaml
```

Do not run a separate backend at the same time. Select citron-rx9070-16k, citron-rx9070-32k or citron-rx9070-64k through the proxy. Routing group is exclusive; only one resident profile. Validate flags against llama-swap --help, and test actual switching before deployment.

## Monitoring

```sh
curl -fsS http://127.0.0.1:8083/v1/models
curl -fsS http://127.0.0.1:8083/api/health
curl -fsS http://127.0.0.1:8083/readyz
curl -fsS http://127.0.0.1:8083/api/status
curl -fsS http://127.0.0.1:8083/metrics
```

Health is HTTP-only; graph_ready indicates allocation/binding, not a fit guarantee. No built-in authentication; bind loopback or protect via authenticated proxy. See [monitoring semantics](../../docs/GUIDE.md#http-monitoring-and-alias), [troubleshooting](../../docs/GUIDE.md#troubleshooting). DFlash2 and 128K intentionally absent from ordinary proxy config; see [experimental guide](../../docs/EXPERIMENTS.md#experimental-tuning).

Ordinary launchers discard inherited experimental `CITRON_*` flags. The dedicated acceptance driver preserves only its documented inputs. See [release closure](../../docs/VALIDATION.md#final-release-closure) for optional live switching and mandatory standalone lifecycle/source packaging.

# Citron HTTP monitoring and alias

The [validated candidate](results/2026-12-14-dflash2-candidate.md) passed ordinary/PF08 core HTTP smoke and matched 512-token HTTP benchmarks; 566.73 tok/s synthetic decode at 100% acceptance. Sustained HTTP and extended candidate lifecycle are deferred. The direct sustained result is not an HTTP throughput measurement.

The operator's server log contained repeated 404s for /api/health, /api/status and /metrics. These were missing routes, not inference failures. This Ruby-only change preserves existing inference and tuning. No additional dependency, GPU allocation or filesystem polling for monitoring.

## Routes (GET or HEAD)

| Path | Meaning |
|---|---|
| /health, /api/health, /v1/health, /healthz, /livez | HTTP liveness, 200 status ok |
| /readyz | HTTP accepts requests, 200; graph_ready separately indicates a successfully bound target/draft graph |
| /api/status, /status | Alias, context capacity, graph_ready, busy, queued_requests, draft_enabled, uptime, last outcome, last successful timings |
| /metrics, /api/metrics | Prometheus text exposition 0.0.4 with correct content type |
| /v1/models, /v1/models/{id}, /props, /slots | Existing model discovery/configuration/slot behavior retained |

Cold graph is normal: Vulkan graph allocation occurs on the first inference request. Health and readiness are not GPU probes, memory-fit checks or Kubernetes strict GPU readiness. No fake GPU statistics. Unknown endpoints still 404; unsupported methods 405. --no-metrics disables metrics exposure (collection remains lightweight). No authentication added; keep trusted private network or protect with existing reverse proxy. Status contains no prompt, request IDs, internal paths or per-user labels.

## Alias

Add `--alias qwen4-35b-a3b-rdna4` for the public model. The alias is the advertised ID and returned in raw/chat responses, /v1/models and /props. Exact original GGUF metadata name remains accepted in requests and lookup; unknown model IDs stay 404. Without the option, old behavior is unchanged. Alias is server-only and does not alter tokenizer, weights or cache.

Example launcher argument: `--alias qwen4-35b-a3b-rdna4`. llama-swap useModelName must equal this alias; external proxy model ID and aliases may differ. Health check /v1/models or /health.

## Metrics

All citron_*_total counters are process-local and reset on restart. Request started/completed/failed/cancelled track generation attempts, not rejected request validation or health polls. Active/queued gauges refer to the single inference slot; scrape does not acquire that mutex. Counters prompt_tokens (fresh), cached_tokens, output_tokens, prompt_seconds, decode_seconds, draft_rounds, draft_proposed and draft_accepted represent successful generation accounting only; partial failed or cancelled work is excluded. Cancellation means a connection/IO exception observed during generation, not delivery confirmation after generation. Last successful rates and acceptance are omitted until available. Decode time/rate follows existing Timings semantics (excludes first emitted token); use rate counters for aggregate tokens/seconds with that caveat. No per-token locks or GPU query. Native names are not claimed to match the complete llama.cpp metrics schema.

```sh
curl -fsS http://127.0.0.1:8083/api/health
curl -fsS http://127.0.0.1:8083/readyz
curl -fsS http://127.0.0.1:8083/api/status | jq
curl -fsS http://127.0.0.1:8083/metrics
curl -fsS http://127.0.0.1:8083/v1/models | jq
```

Validation: portable monitoring test 5 runs/60 assertions passed (counter arithmetic, exceptions, concurrent scraping, route and alias semantics). Exact tested module and test blob IDs verified. Real WEBrick mounted-route and server integration tests added to test/server_test.rb; native-backed CI passed on the initial public snapshot; physical candidate integration remains pending. Run rake policy_test test; restart server, scrape before and after a generation. No native rebuild required if previous binaries are current. External monitoring client-specific status schema may require adaptation; its source/config is not available.

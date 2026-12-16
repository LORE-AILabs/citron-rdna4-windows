# Experimental 128K Hermes HTTP remediation

Base main: d27d2aefbbf9e2d382a61e6e23c3c4c38b4da86c (EX06 PR #3 merged). No native kernels, quantization, memory guards or ordinary beta scope changed.

## Evidence and limits

The user reports a Hermes failure with the 128K server launcher, but has not supplied its HTTP status, request error, or server trace. The exact incident cause is not established. The original 128K synthetic run used one fresh request, greedy decoding, batch 1024, resident KV and 512 MiB reserve. It did not exercise repeated HTTP/tool-call history, changing sampling or cache restoration. Peak 15579.56 MiB left about 212.44 MiB above reserve on the 16304 MiB board.

Confirmed source defects, reproduced on CPU:
- Chat.prompt rejects nullable assistant reasoning_content and tool_calls; Chat.new rejects null optional tools/tool_choice.
- Server rejects null optional sampling and token-limit fields instead of using defaults. An explicit false repetition_penalty can be masked by its alias.
- Full-context rejection lacks a specific error code. Add context_length_exceeded and safe token-count diagnostic; retain capacity check and output clipping.

The launcher additionally disabled checkpoint caching and pinned reasoning_temperature to zero regardless of request answer temperature. A long edited agent history may repeatedly prefill instead of reusing checkpoints. Switching the original Swift model path to GSQ-RCO may also invalidate the client's old model ID. These are risks, not demonstrated causes of the reported incident.

## Configuration workaround (not yet measured in Hermes)

Preserve 131072 context, physical batch 1024, DFlash2 width 8, confidence 0, adaptive off, default greedy temperature, wave2/128/64, original benchmarked model pair, GPU 1 and the 512 MiB runtime guard. Enable existing experimental minimum sparse backing with 4096 MiB host budget and 16000 MiB planning cap; the merged planner includes an additional 256 MiB allowance. This yields a 15232 MiB payload ceiling, roughly 240 MiB spill on the historical DFlash2 plan. Actual graph sizes vary with request. Retain one active session, restore 4096 MiB host cache and 8192-token checkpoints. Do not force reasoning temperature. Enable memory trace. Use explicit --alias only for the model identifier actually configured in Hermes; never pretend the GGUF is a different model. LAN API is unauthenticated; preserve existing endpoint only behind trusted network/proxy controls.

## Verification

Exact source blobs for server, chat, sampling, monitoring and tuning checked against main. Targeted tests on Ruby 3.3.8: unpatched Chat fails four cases; unpatched HTTP handler fails five cases (including diagnostics/validation expectations). Patched portable request tests 7 runs/37 assertions and HTTP handler tests 5 runs/28 assertions, all pass. HTTP tests mock tokenizer and inference cache and use an isolated shim for native dependencies; they execute actual server, monitoring, chat, sampling and tuning. No GPU/real tokenizer/model inference. Source syntax and patch checks pass. Run only these two new tests locally; no EX06 benchmark rerun. Existing native suite/CI and actual Hermes request remain unverified.

If the failing Hermes operation recurs, retain only the relevant HTTP status/error and server log excerpt (no prompts, keys, or raw request payloads). Distinguish 404 model_not_found, 400 context_length_exceeded or unsupported API fields, Vulkan -2 allocation guard, Vulkan -4 device loss, and client read timeout. Do not reduce reserve, increase watchdog, or silently truncate prompts. Continue only on the observed failure path.

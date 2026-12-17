# Pareto review remediation and remaining physical gates

## Scope and real inference impact

Ordinary inference uses neither DFlash2 nor PF08 by default. Historical CPU reference discrepancy (21/23) and cross-batch divergence can affect output quality; no confirmed production kernel root cause. Memory pressure, conversation edit/cancel and profile switching can affect normal service. Tooling, publication and unmatched comparative benchmark issues do not change ordinary inference speed. No arithmetic, shader, model, memory policy or precision change is justified solely by the short reference report.

| Finding | Repository-side action | Hardware / external closure |
|---|---|---|
| CR01 / CR08 | Separate JSON soak validator; exact metric deltas, queue, sample coverage, VRAM/GTT/RSS and late trend; portable tests | Rerun soak on exclusive server; old evidence lacks boundary metrics |
| CR02 | Opt-in checked-in pre-push hook checks new commit trees, metadata and tagger | Existing public unreachable objects require GitHub-side handling; no guarantee of erasure |
| CR03 | Preserve strict thresholds; deterministic fixture and focused protocol below | Same-token production scalar/batch/reference traces, localize first divergence |
| CR04 / CR05 | Keep mandatory gates, improve acceptance reserve and DRM/port checks | Live llama-swap and controlled guard rejection/recovery |
| CR06 | Explicit research opt-in and dry-run in wrapper/matrix | Physical research rerun if desired |
| CR07 | Restore deterministic synthetic generator with expected hash | Regenerate on exact model |
| CR09 | Retain matched-vs-unmatched labels | Same-board Strata run if matching pack available |
| CR10 / CR11 / CR12 | Refresh product benchmarks, ledger and draft release notes | Final source workflow/checksum and maintainer approval |

## Minimal local closure sequence

1. Enable pre-push hook; verify noreply identity and clean source. Fetch the pinned LangFix LFS object (`git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt`), then run rake policy_test and rake release_check. The review changed tooling only, not inference kernels.
2. Recover the original 23-token artifact if locally available; otherwise generate the exact public synthetic reference with ruby diagnostics/make-fixed-23-tokens.rb MODEL.gguf. Verify the expected hash. Compare identical token IDs with CPU reference and GPU fixed-logits; repeat on stable, diverse synthetic sequences and trace the production graph with scalar and physical32/4096 prefill. Compare the same predicted positions, KV precision, state and expert selection; record top-token margins and candidate ranks. Do not conclude near-tie tolerance for position 2 from the GPU gap alone. Do not replace the historical input and call it an improvement. If a production discrepancy is found, fix the first diverging operation, add strict regression and rerun gates. No blanket tolerance approval.
3. Run ordinary profiles in sequence and exercise a controlled artificial budget rejection (without competing uncontrolled GPU allocations), then restart with normal budget and verify a stable known completion. Ensure correct Vulkan index and DRM board pair; PCI device ID alone does not prove mapping.
4. Run the API smoke with cache edit/rewind and live llama-swap 16K→32K→64K→16K. Validate endpoint output after each switch and close the prior backend. Use the updated acceptance driver for strict 30-minute soak. Validator uses range limits VRAM 256 MiB, GTT 512 MiB, RSS 1 GiB and late-window median growth 64/64/128 MiB, respectively; conservative evidence thresholds, not proof of absence of leaks. Record actual metric deltas and inspect memory trend.
5. Compare Strata on identical frozen prompt and compatible weights/PLE only if available. Else report observational comparison; do not modify its permanent config. Speculative and 128K research remain deferred from ordinary release.
6. Recheck current-SHA CI and prepare source-only artifact with checksum. Never publish until R0–R5 pass and approval obtained.

Hosting privacy: old unreachable commit objects may remain available even after deleting workflow runs. Use GitHub support/visibility controls if needed. Never introduce further non-noreply objects via connector/API commits. Do not repeat exposed metadata in docs.

### New targeted diagnostics

After a clean build, run `ruby diagnostics/check-ordinary-batch.rb --gpu "$CITRON_GPU" "$CITRON_MODEL" diagnostics/fixtures/fixed-23-tokens.bin` in a clean ordinary environment. This uses the ordinary HTTP graph with a 20-candidate audit head, compares teacher-forced scalar/32/4096 paths, and reports dispatch widths, candidate margins and differences. The 4097-token cyclic extension actually exercises the wide batch. It is not full-vocabulary CPU equivalence, nor a substitute for diverse prompts or exact production greedy output. `bash diagnostics/beta-guard-recovery.sh` tests artificial planner-budget rejection and fresh-process recovery; it is not a live same-process transient allocation test. Neither new GPU diagnostic has been executed by the repository-side review.

## Follow-up

Physical batch audit, controlled recovery, 32K/64K API and enhanced soak results are recorded in [STATUS.md](STATUS.md). Use [CLOSE-RELEASE.md](CLOSE-RELEASE.md) for outstanding gates. The updated launcher and acceptance driver isolate experimental environment settings.

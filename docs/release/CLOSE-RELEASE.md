# Final release closure

Keep raw evidence under ignored `build/` directories. Do not publish until all mandatory gates in [BETA.md](BETA.md) pass. No repeat full soak solely for documentation or shell-tool changes; retain exact evidence and prove the production inference source is unchanged. If it changes materially, repeat relevant physical gates.

## Local checks

1. Verify clean source and approved public Git identity. Run `rake policy_test`, `JOBS=8 rake release_check`, public tree/history checks, and record the commit and submodule pins. A clean recursive checkout on a target machine is still required for R1.
2. In a clean ordinary environment, run the 16K launcher on a dedicated port and both API smoke tests. Verify status context 16384 and draft disabled. Stop it before starting llama-swap.
3. Export `CITRON_ROOT="$PWD"` plus the verified model and Vulkan GPU index; launch `llama-swap -listen 127.0.0.1:8090 -config deployment/rx9070/llama-swap.yaml`. In another terminal obtain its actual PID from `ss -lptn 'sport = :8090'`; run `ruby diagnostics/beta-swap-smoke.rb http://127.0.0.1:8090 PROXY_PID`. This tests 16K→32K→64K→16K, directly checks each backend status, requires the previous process gone, and compares the first and final 16K message. It assumes Linux /proc and direct child/descendant ownership; if the proxy uses a different launch topology, inspect the backend processes manually rather than weakening the gate. Keep other inference engines stopped. Stop the dedicated proxy after testing.
4. R2: recover the original 23-token artifact if possible and compare identical token IDs with the CPU and GPU fixed-logit paths. Repeat the regenerated fixture and investigate positions 2 and 14; preserve low-margin evidence and localize the first diverging operation. The grouped GPU fixed-logits diagnostic is not production graph equivalence; use production teacher-forced candidate traces and diverse synthetic prompts, compare matched positions and precisions, validate greedy/sampled/stop/UTF8/tool behavior. No blanket near-tie waiver. See [REMEDIATION.md](REMEDIATION.md). If critical divergence remains, keep release blocked or explicitly revise scope with maintainer approval; do not claim full parity.
5. R0: historical unreachable objects/workflow metadata require GitHub-side review; local guards cannot erase prior disclosure. Do not import legacy history. Review source, network boundary and dependency notices. Never distribute weights or binaries with this beta.

## Source package (not publication)

After committing the reviewed source, run `bash diagnostics/package-beta-source.sh`. It validates the clean tree, public metadata, pinned initialized submodules, checks for common tracked model/binary/archive extensions, and writes an unapproved source archive, COMMIT, SUBMODULES and SHA256SUMS under `build/release-source/`. The archive intentionally excludes submodule contents; clone the exact commit recursively. The same script is used by the manually triggered beta-source workflow. Recheck CI for the exact final commit. Archive checks are guardrails, not a comprehensive legal or secret audit.

Only after all gates pass and approval is recorded, create the annotated `v0.1.0-beta.1` tag at the verified commit and publish as a prerelease with the checked source archive and checksums. No automatic tag or release.

# Beta release status

**BLOCKED — 0.1.0-beta.1 candidate; no tag or published release.**

The clean public snapshot [fabfba6](https://github.com/tmasabari/citron-rdna4/commit/fabfba62bde917e2369736ea60852ddb460bd7ca) passed [portable and native CI](https://github.com/tmasabari/citron-rdna4/actions/runs/49227276647): portable 42 Ruby runs / 87,781 assertions, C GPU policy 27 assertions; native release_check compiled native code/shaders, ran Ruby tests, validated 97 SPIR-V artifacts and printed version. Tree/history privacy checks passed. These tests do not run physical RX 9070 inference. Subsequent changes need current-SHA CI.

| Gate | State |
|---|---|
| R0 identity | Independent sanitized public project established |
| R1 build | Initial public snapshot CI passed; independent clean-machine validation pending |
| R2 correctness | CPU reference 21/23 top-1 and cross-batch divergence need resolution; final candidate validation pending |
| R3 fit | Historical ordinary near-128K and lower-context tests exist; exact beta profile matrix and sustained output pending |
| R4 server | API/cache historical and native-backed tests; final physical integration, disconnect and soak pending |
| R5 supply chain | Pinned root notices reviewed; final security, dependency notice, CI and checksum gates pending |
| R6 publish | Blocked; no tag or release |

See [benchmark](../../benchmark.md) for physical results and their limitations; [beta contract](BETA.md) for gates; [validation](../rx9070/VALIDATION.md) for reproducing. DFlash2/PF08/128K/256K are explicit experiments, not supported beta modes. Active KV streaming is unimplemented. Historical evidence is not invalidated by the new documentation, but no new hardware results are claimed.

The project preserves upstream MIT attribution and pinned submodules without importing legacy Git history. GitHub noreply and tracked-tree privacy guards are required. The public project must not link to private development artifacts or copy raw system information.

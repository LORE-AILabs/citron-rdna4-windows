# Beta release ledger

Status: BLOCKED — candidate preparation only. Source baseline 965c98364a5170914eb8b4909b28ed49b949e9cd. The owner approved narrower beta scope; no previous numerical failure is declared fixed by scope alone.

| Gate | State |
|---|---|
| R0 | Independent repository created; verify remaining repository settings |
| R1 | Code and CI/check task added; clean current-commit build/test evidence pending |
| R2 | Historical known reference and batch discrepancies; current candidate validation pending |
| R3 | Historical ordinary near-128K smoke, not final candidate physical sign-off |
| R4 | Monitoring portable evidence historical; live integration, cancellation, soak pending |
| R5 | Inventory and workflow added; exact license review, CI status, checksum pending |
| R6 | NO TAG / NO PUBLICATION |

Current changes do not alter GPU kernels, verifier math or KV architecture. Preserve experimental research code; no active KV streaming claim. Historical performance is in docs/rx9070. Record each result with immutable candidate SHA; if code changes, rerun relevant gates.

## Repository-side validation progress

- Gitlinks and pinned dependency root notices verified: llama.cpp MIT and LangFix Apache-2.0 (see THIRD-PARTY.md). No binary redistribution in this beta.
- Initial CI at efcbcb6: existing portable tests passed, new version test failed due literal interpolation. Corrected at caec17b; subsequent portable rake and launcher syntax steps passed. Native and final-commit CI must still be checked.
- Local gate driver and soak added; not run against physical hardware here. The active release is still BLOCKED.

- CI at caec17b portable completed successfully: 40 Ruby runs / 87,761 assertions, 27 C GPU-policy assertions (all zero failures/errors/skips), shell syntax passed. Native job failed before compilation due Git ownership in Ubuntu container; fix scopes safe.directory to checkout and two exact submodule paths. No wildcard trust. Final CI remains open.

- Independent main repository created. Public-tree portability cleanup removes workstation-specific storage/network/device-enumeration data; historical anonymous benchmark evidence retained. Automated public-tree guard added; full CI and history sanitization are separate checks.

- Portability CI at 2c2b9fe: all 42 portable Ruby runs (87,781 assertions), 27 C GPU-policy assertions passed. The public-tree guard detected only synthetic home-path fixtures in the inference error test; changed to neutral placeholders. Current-commit CI pending.

- Public history policy: publish a sanitized source snapshot with no inherited commit ancestry and a project/service noreply identity. Prior development references in historical measurements are non-publication provenance only; no hyperlinks to the legacy development repository. This does not certify removal from GitHub caches or other copies.

- Prior public-tree CI passed at 7628967 (all portable checks). Added a full-history noreply guard for the new root snapshot and subsequent commits. Final physical beta validation remains pending.

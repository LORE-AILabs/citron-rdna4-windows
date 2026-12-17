# Contributing to Citron-RDNA4

Contributions should be small, evidence-driven and focused on RX 9070 Linux/RADV. Read [engineering rules](AGENTS.md), [architecture](docs/PROJECT.md#architecture), [release gates](docs/VALIDATION.md#mandatory-gates-before-publication) and [privacy policy](docs/VALIDATION.md#public-repository-portability-and-privacy).

- Reproduce a bug with a synthetic prompt and exact model/driver/configuration. Distinguish source changes from physical measurements.
- Preserve ordinary fallback, strict numerical diagnostics, memory guards and pinned dependencies. Keep experimental changes opt-in.
- Run rake policy_test, rake release_check, python3 diagnostics/check-doc-links.py for documentation changes, the relevant physical diagnostics and privacy checks. No hardware claim without hardware evidence.
- Include benchmark method, actual output count, median/range and correctness outcome. Do not compare unmatched workloads as speedups.
- Configure Git author and committer to GitHub noreply addresses. Do not merge legacy private history. Never commit weights, raw logs, private prompts, machine paths or credentials.

Open a focused issue or PR with reproduction, proposed change, test results and limitations. MIT attribution must remain intact.

Before the first push, enable `git config --local core.hooksPath .githooks`. Use a verified GitHub noreply identity and inspect staged changes. The local hook checks pushed commit trees rather than only the working tree; it cannot protect direct API commits or remove already exposed objects.

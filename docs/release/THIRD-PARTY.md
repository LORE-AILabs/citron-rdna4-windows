# Third-party provenance and redistribution

- Citron: https://github.com/kazuho/citron ; MIT; copyright Kazuho Oku 2026, retain LICENSE and all relevant notices. Independent changes remain MIT.
- Optimized source baseline: independent sanitized snapshot of the RDNA4 development work; original MIT notice retained.
- llama.cpp submodule (including ggml and optional UI): https://github.com/ggml-org/llama.cpp ; pinned by gitlink. Native extension statically links llama/ggml. Audit all relevant pinned notices, including nested dependencies, before shipping binaries.
- LangFix submodule: https://github.com/yi-sudo/qwen4-langfix ; pinned by gitlink. Verify exact pinned repository license and bundled langfix_v4.pt redistribution terms before packaging. Do not distribute either binary or weights until confirmed.
- System dependencies: Ruby, WEBrick, Rake, Minitest, Vulkan loader/headers, shaderc/glslc, SPIR-V Tools, compiler and OpenMP. Not bundled by source-only release.
- Target GGUF, PLE shard and optional drafter have separate model licenses; users obtain independently. No weights, third-party binary artifacts or UI assets distributed in initial source-only beta.

Record actual git submodule status --recursive, license paths and hashes in release evidence. This inventory is not a completed legal audit. Source release links to the tagged sanitized snapshot and pinned submodules; a GitHub auto-generated archive alone does not contain the submodule contents. Clone the tagged commit recursively.

## Verified root notices at pinned gitlinks (2026-12-14)

| Dependency | Exact gitlink | Root LICENSE | Git blob |
|---|---|---|---|
| llama.cpp | 7258196bf3df9cd7d78e8a00111f5412cf8c55da | [MIT](https://github.com/ggml-org/llama.cpp/blob/7258196bf3df9cd7d78e8a00111f5412cf8c55da/LICENSE) | e7dca554bcb802f98408383a864404e3aa4eacca |
| qwen4-langfix | 437916421358627f2f0c8b4d43002bdb8feaa6a9 | [Apache-2.0](https://github.com/yi-sudo/qwen4-langfix/blob/437916421358627f2f0c8b4d43002bdb8feaa6a9/LICENSE) | 57bc88a15a0ee8266c259b2667e64608d3f7e292 |

Both gitlinks and LICENSE contents were read at these exact revisions. Keep dependencies as separate submodules; no redistribution of their compiled artifacts, model weights, or downloaded UI in the initial source-only beta. Nested notices and specific LangFix weight terms still require inspection if redistribution is proposed.

The pinned llama.cpp tree also retains `licenses/LICENSE-jsonhpp` (MIT), `vendor/cpp-httplib/LICENSE` (MIT), `vendor/hash/rotate-bits/LICENSE.md` (MIT), `vendor/hash/sha256/LICENSE` (public-domain declaration), and `vendor/hash/xxhash/LICENSE` (BSD-2-Clause), among other component notices. These are not an exhaustive dependency or legal review; retain the notices in the pinned submodule and review applicable terms before distributing additional artifacts. The LangFix repository license alone does not establish checkpoint redistribution rights.

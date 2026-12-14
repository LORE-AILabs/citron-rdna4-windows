#!/usr/bin/env bash
# Source-only archive, not publication; submodules are referenced, not bundled.
set -euo pipefail
cd "$(dirname -- "$0")/.."
[[ -z "$(git status --porcelain --untracked-files=normal)" ]] || { echo 'Clean tracked and untracked source required' >&2; exit 1; }
ruby diagnostics/check-public-tree.rb
ruby diagnostics/check-public-history.rb
version=$(cat VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+-beta\.[0-9]+$ ]]
sha=$(git rev-parse HEAD)
if git ls-tree -r --name-only HEAD | grep -Ei '\.(gguf|safetensors|pt|pth|onnx|spv|so|dll|dylib|zip|tar|gz)$' >/dev/null; then
    echo 'Unexpected tracked model, binary or archive' >&2; exit 1
fi
out=${1:-build/release-source/$sha}
mkdir -p "$out"
git submodule status --recursive > "$out/SUBMODULES"
if grep -Eq '^[-+U]' "$out/SUBMODULES"; then
    echo 'Submodules must be initialized at pinned revisions' >&2; exit 1
fi
git archive --format=tar --prefix="citron-rdna4-$version/" "$sha" | gzip -n > "$out/citron-rdna4-$version.tar.gz"
printf '%s\n' "$sha" > "$out/COMMIT"
(cd "$out" && sha256sum "citron-rdna4-$version.tar.gz" COMMIT SUBMODULES > SHA256SUMS && sha256sum -c SHA256SUMS)
printf 'Unapproved source artifact: %s\n' "$out"

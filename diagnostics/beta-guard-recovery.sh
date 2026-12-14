#!/usr/bin/env bash
# Controlled planner rejection and fresh-process recovery; not a live VRAM-pressure test.
set -euo pipefail
cd "$(dirname -- "$0")/.."
: "${CITRON_MODEL:?Set verified first shard}"
: "${CITRON_GPU:?Set RX 9070 Vulkan index}"
export CITRON_HOST_STAGING=1
export CITRON_VRAM_GUARD_MIB="${CITRON_VRAM_GUARD_MIB:-512}"
export CITRON_VRAM_RESERVE_MIB="${CITRON_VRAM_RESERVE_MIB:-512}"
mkdir -p build
out=$(mktemp -d "$PWD/build/guard-recovery.XXXXXX")
args=(bin/citron --model "$CITRON_MODEL" --gpu "$CITRON_GPU" --context-size 32768 --prefill-batch 4096 --reasoning off --temperature 0 --seed 42 --max-output-tokens 32)
if printf 'Reply with the identifier SKY-7.\n' | CITRON_VRAM_BUDGET_MIB=512 "${args[@]}" > "$out/rejected.txt" 2> "$out/rejected.log"; then
  echo 'Expected artificial budget rejection' >&2
  exit 1
fi
grep -Eq 'planned resident payload .* exceeds budget' "$out/rejected.log" || { echo 'Failure was not the expected planner rejection' >&2; exit 1; }
printf 'Reply with the identifier SKY-7.\n' | env -u CITRON_VRAM_BUDGET_MIB "${args[@]}" > "$out/recovered.txt" 2> "$out/recovered.log"
grep -Fq 'SKY-7' "$out/recovered.txt" || { echo 'Recovery output did not contain expected identifier' >&2; exit 1; }
printf 'Artificial budget rejection and fresh-process recovery passed. Evidence: %s\n' "$out"

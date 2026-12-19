#!/usr/bin/env bash
# Ordinary profiles on Windows. Usage: serve-ordinary.sh CONTEXT BATCH [PORT]
#
# Set CITRON_MODEL to the first GGUF shard. CITRON_UI=1 also serves the chat UI
# if you ran `rake chat_ui`. CITRON_GPU picks a Vulkan index when you need one.
#
# The guard reserve is 256 MiB instead of upstream's 512. Windows already
# subtracts other processes from the budget it reports, so the full 512
# 16K missed by 136 MiB on a card that also drives the display.
# drives the display. The source default hasn't changed.
#
# This fork's release policy allows an explicit 256 on Windows only, so the
# ordinary profile checks all still run. Nothing here passes --experimental.
set -euo pipefail

usage() { echo "Usage: $0 CONTEXT BATCH [PORT]" >&2; exit 2; }
[[ $# -ge 2 && $# -le 3 ]] || usage
context=$1; batch=$2; port=${3:-8083}

: "${CITRON_MODEL:?Set CITRON_MODEL to the first GGUF shard}"
[[ -r "$CITRON_MODEL" ]] || { echo "Model file not readable: $CITRON_MODEL" >&2; exit 2; }
case "$context:$batch" in
    16384:32|32768:4096) ;;
    *) echo "Ordinary Windows profiles are 16384:32 and 32768:4096." >&2
       echo "64K needs serve-experimental.sh; see WINDOWS.md." >&2; exit 2 ;;
esac

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
# Same environment hygiene as upstream's ordinary-env.sh: leftover CITRON_*
# from an experimental run must not leak into an ordinary one.
while IFS= read -r key; do
    case "$key" in CITRON_MODEL|CITRON_GPU|CITRON_UI) ;; CITRON_*) unset "$key" ;; esac
done < <(compgen -e)
export CITRON_HOST_STAGING=1
export CITRON_VRAM_GUARD_MIB=256
export CITRON_VRAM_RESERVE_MIB=256

args=(--listen "127.0.0.1:$port" --model "$CITRON_MODEL"
      --context-size "$context" --prefill-batch "$batch"
      --cache-sessions 2 --cache-ram 4096 --reasoning off
      --alias qwen4-35b-a3b-rdna4)
[[ -n "${CITRON_GPU:-}" ]] && args+=(--gpu "$CITRON_GPU")
[[ "${CITRON_UI:-}" == 1 ]] && args+=(--ui)

echo "Citron-RDNA4 (Windows, ordinary): context $context, batch $batch, port $port, guard $CITRON_VRAM_GUARD_MIB MiB"
cd "$root"
exec ruby bin/citron "${args[@]}"

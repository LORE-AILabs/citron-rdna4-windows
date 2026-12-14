#!/usr/bin/env bash
# Supported beta ordinary profiles only.
set -euo pipefail

usage() {
  printf 'Usage: CITRON_MODEL=/path/to/first-shard.gguf %s CONTEXT BATCH [PORT]\n' "${0##*/}" >&2
  exit 2
}
[[ $# -ge 2 && $# -le 3 ]] || usage
context=$1
batch=$2
port=${3:-8083}
[[ $context =~ ^[1-9][0-9]*$ && $batch =~ ^[1-9][0-9]*$ && $port =~ ^[1-9][0-9]{0,4}$ ]] || usage
(( port <= 65535 )) || usage
: "${CITRON_MODEL:?Set CITRON_MODEL to the existing first GGUF shard}"
[[ -r "$CITRON_MODEL" ]] || { printf 'Cannot read model: %s\n' "$CITRON_MODEL" >&2; exit 2; }
# Change the GPU index explicitly if Vulkan enumeration changes.
: "${CITRON_GPU:?Set CITRON_GPU to the verified discrete RX 9070 Vulkan index}"
gpu=$CITRON_GPU
[[ $gpu =~ ^[0-9]+$ ]] || usage
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

export CITRON_HOST_STAGING="${CITRON_HOST_STAGING:-1}"
export CITRON_VRAM_GUARD_MIB="${CITRON_VRAM_GUARD_MIB:-512}"
exec "$root/bin/citron" --listen "127.0.0.1:$port" --model "$CITRON_MODEL" --gpu "$gpu" \
  --context-size "$context" --prefill-batch "$batch" --cache-sessions 2 --cache-ram 4096 --reasoning off --alias qwen4-35b-a3b-rdna4

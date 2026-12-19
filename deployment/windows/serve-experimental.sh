#!/usr/bin/env bash
# 64K and DFlash2 on Windows, where the margin is thin.
# Usage: serve-experimental.sh ordinary|dflash CONTEXT BATCH GUARD_MIB [PORT]
#
# Set CITRON_MODEL, plus CITRON_DRAFT for dflash.
#
# On an RX 9070 XT that also drives the display, 64K needed a reserve of
# 37 MiB or less and DFlash2 at 16K needed 28 MiB or less. I ran both at 16.
# Display load can still make allocation fail, so the guard is an argument
# you have to type rather than a default you inherit.
set -euo pipefail

usage() { echo "Usage: $0 ordinary|dflash CONTEXT BATCH GUARD_MIB [PORT]" >&2; exit 2; }
[[ $# -ge 4 && $# -le 5 ]] || usage
mode=$1; context=$2; batch=$3; guard=$4; port=${5:-8083}

: "${CITRON_MODEL:?Set CITRON_MODEL to the first GGUF shard}"
[[ -r "$CITRON_MODEL" ]] || { echo "Model file not readable: $CITRON_MODEL" >&2; exit 2; }

echo "Experimental: guard reserve $guard MiB. Another GPU app can make this fail to allocate." >&2

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
export CITRON_HOST_STAGING=1
export CITRON_VRAM_GUARD_MIB=$guard
export CITRON_VRAM_RESERVE_MIB=$guard

common=(--experimental --listen "127.0.0.1:$port" --model "$CITRON_MODEL"
        --context-size "$context" --reasoning off --alias qwen4-35b-a3b-rdna4)
[[ -n "${CITRON_GPU:-}" ]] && common+=(--gpu "$CITRON_GPU")
[[ "${CITRON_UI:-}" == 1 ]] && common+=(--ui)
cd "$root"

if [[ "$mode" == dflash ]]; then
    : "${CITRON_DRAFT:?Set CITRON_DRAFT to the verified Q8_0 drafter}"
    [[ -r "$CITRON_DRAFT" ]] || { echo "Drafter not readable: $CITRON_DRAFT" >&2; exit 2; }
    # Upstream's PF08 candidate environment, guard excepted.
    export CITRON_RDNA4_DELTA_PARITY=1 CITRON_DFLASH_VERIFY=block
    export CITRON_RDNA4_PREFILL_DELTA=wave2 CITRON_RDNA4_PREFILL_BACKBONE=128
    export CITRON_RDNA4_PREFILL_ROUTED=64 CITRON_RDNA4_PREFILL_OPERANDS=default
    export CITRON_RDNA4_PREFILL_GRID=default CITRON_PREFILL_MICROBATCH=4096
    export CITRON_PREFILL_CHECKPOINT_TOKENS=32768 CITRON_PREFILL_REUSABLE_TAILS=1
    export CITRON_PREFILL_SHORT_TAILS=1
    exec ruby bin/citron "${common[@]}" --prefill-batch 16384 --cache-sessions 1 --cache-ram 4096 \
        --seed 42 --temperature 0 --top-k 20 --top-p 0.95 --min-p 0 \
        --presence-penalty 0 --repetition-penalty 1 \
        --draft "$CITRON_DRAFT" --dflash2-width 8 --dflash2-confidence 0.35 --no-dflash2-adaptive
elif [[ "$mode" == ordinary ]]; then
    exec ruby bin/citron "${common[@]}" --prefill-batch "$batch" --cache-sessions 2 --cache-ram 4096
else
    usage
fi

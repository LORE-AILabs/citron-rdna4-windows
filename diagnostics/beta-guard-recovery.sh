
#!/usr/bin/env bash

set -euo pipefail
cd "$(dirname -- "$0")/.."

: "${CITRON_MODEL:?Set verified first shard}"
: "${CITRON_GPU:?Set RX 9070 Vulkan index}"

export CITRON_HOST_STAGING=1
export CITRON_VRAM_GUARD_MIB="${CITRON_VRAM_GUARD_MIB:-512}"
export CITRON_VRAM_RESERVE_MIB="${CITRON_VRAM_RESERVE_MIB:-512}"

mkdir -p build
out=$(mktemp -d "$PWD/build/guard-recovery.XXXXXX")

args=(
    bin/citron
    --model "$CITRON_MODEL"
    --gpu "$CITRON_GPU"
    --context-size 32768
    --prefill-batch 4096
    --reasoning off
    --temperature 0
    --presence-penalty 0
    --repetition-penalty 1
    --seed 42
    --max-output-tokens 128
)

printf '%s\n' \
    'Explain in one sentence how binary search works.' \
    > "$out/prompt.txt"

validate_output() {
    local name=$1

    grep -Eq '^generated [1-9][0-9]* tokens$' \
        "$out/$name.log" || {
        echo "$name: no generated tokens" >&2
        exit 1
    }

    grep -q '[^[:space:]]' "$out/$name.txt" || {
        echo "$name: empty text output" >&2
        exit 1
    }
}

echo "1. Establishing normal inference baseline"

env -u CITRON_VRAM_BUDGET_MIB \
    "${args[@]}" \
    < "$out/prompt.txt" \
    > "$out/baseline.txt" \
    2> "$out/baseline.log"

validate_output baseline

echo "2. Testing intentional memory-budget rejection"

if CITRON_VRAM_BUDGET_MIB=512 \
    "${args[@]}" \
    < "$out/prompt.txt" \
    > "$out/rejected.txt" \
    2> "$out/rejected.log"
then
    echo "Expected memory-budget rejection" >&2
    exit 1
fi

grep -Eq 'planned resident payload .* exceeds budget' \
    "$out/rejected.log" || {
    echo "Unexpected rejection reason" >&2
    exit 1
}

echo "3. Testing inference recovery"

env -u CITRON_VRAM_BUDGET_MIB \
    "${args[@]}" \
    < "$out/prompt.txt" \
    > "$out/recovered.txt" \
    2> "$out/recovered.log"

validate_output recovered

echo "4. Comparing deterministic output"

cmp -s "$out/baseline.txt" "$out/recovered.txt" || {
    echo "Baseline/recovery output mismatch" >&2
    diff -u "$out/baseline.txt" \
        "$out/recovered.txt" || true
    exit 1
}

echo "PASS: Normal inference"
echo "PASS: Controlled memory rejection"
echo "PASS: Fresh-process recovery"
echo "PASS: Exact deterministic output parity"
echo "Evidence: $out"

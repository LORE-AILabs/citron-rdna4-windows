#!/usr/bin/env bash
# MP00 existing-harness driver. Evidence remains local. No installs or commits.
set -euo pipefail
umask 077
cd "$(git rev-parse --show-toplevel)"
: "${CITRON_MODEL:?target first shard required}" "${CITRON_PLE:?resolved PLE required}" "${CITRON_DRAFT:?draft required}" "${CITRON_GPU:?GPU index required}" "${CITRON_DRM_CARD:?DRM directory required}" "${MP00_PROMPT:?fixture required}"
[[ $CITRON_GPU =~ ^[0-9]+$ ]] || exit 2
for f in "$CITRON_MODEL" "$CITRON_PLE" "$CITRON_DRAFT" "$MP00_PROMPT"; do [[ -f $f ]] || exit 2; done
[[ -d $CITRON_DRM_CARD && $CITRON_MODEL == *00001-of-00002.gguf ]] || exit 2
[[ $(realpath "${CITRON_MODEL%00001-of-00002.gguf}00002-of-00002.gguf") == $(realpath "$CITRON_PLE") ]] || exit 2
run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
out="build/mp00/$run_id"; mkdir -p "$out"
limit=${MP00_LIMIT:-512}; [[ $limit =~ ^[1-9][0-9]*$ ]] || exit 2
mode=${1:---dry-run}; [[ $mode == --dry-run || $mode == --run ]] || exit 2
while IFS= read -r key; do case "$key" in CITRON_MODEL|CITRON_PLE|CITRON_DRAFT|CITRON_GPU|CITRON_DRM_CARD) ;; CITRON_*) unset "$key" ;; esac; done < <(compgen -e)
export CITRON_HOST_STAGING=1 CITRON_VRAM_GUARD_MIB=512 CITRON_VRAM_RESERVE_MIB=512
export CITRON_RDNA4_DELTA_PARITY=1 CITRON_DFLASH_VERIFY=block CITRON_PREFILL_MICROBATCH=4096 CITRON_PREFILL_CHECKPOINT_TOKENS=32768
common=(--experimental --gpu "$CITRON_GPU" --model "$CITRON_MODEL" --context-size 65536 --prefill-batch 16384 --prompt "$MP00_PROMPT" --seed 42 --temperature 0 --top-k 20 --top-p 0.95 --limit "$limit")
draft=(--draft "$CITRON_DRAFT" --dflash2-width 8 --dflash2-confidence 0.35 --no-dflash2-adaptive)
bench(){ local name=$1; shift; local args=("$@" --label "mp00-$run_id-$name"); if [[ $mode == --dry-run ]]; then args+=(--dry-run); fi; bin/citron-bench "${args[@]}" > "$out/$name.log" 2>&1; }
{ git rev-parse HEAD; git submodule status --recursive; ruby -v; for f in "$CITRON_MODEL" "$CITRON_PLE" "$CITRON_DRAFT" "$MP00_PROMPT"; do sha256sum "$f" | cut -d ' ' -f1; done; } > "$out/provenance.txt"
if [[ $mode == --run ]]; then
  command -v vulkaninfo >/dev/null && vulkaninfo --summary > "$out/vulkan.txt" 2>&1 || true
fi
for i in 0 1 2 3 4 5; do
  for kind in $(if (( i % 2 )); then echo dflash ordinary; else echo ordinary dflash; fi); do
    extra=(); [[ $kind != dflash ]] || extra=("${draft[@]}")
    bench "$kind-$i" "$kind" "${common[@]}" "${extra[@]}" --vram --drm-card "$CITRON_DRM_CARD"
  done
done
for p in decode weights gate-replay; do bench "ordinary-$p" ordinary "${common[@]}" --profile "$p"; done
bench draft-profile dflash "${common[@]}" "${draft[@]}" --profile draft
for w in 2 4 8; do
  if [[ $mode == --run ]]; then
    CITRON_PROFILE_VERIFY_WIDTH=$w ruby diagnostics/bench-qwen4-verifier --gpu "$CITRON_GPU" --context-size 65536 --prefill-batch 4096 "$CITRON_MODEL" "$MP00_PROMPT" > "$out/verify-$w.log" 2>&1
  else
    printf 'Verifier width %s: planned (no GPU)\n' "$w" > "$out/verify-$w.log"
  fi
done
bench routes routes --model "$CITRON_MODEL" --prompt "$MP00_PROMPT"
bench routes-fetch routes --model "$CITRON_MODEL" --prompt "$MP00_PROMPT" --fetch
printf 'Local evidence directory: %s\n' "$out"
printf 'Review actual counts, parity, stage times, reserve and failures before reporting. No automatic pass verdict.\n'

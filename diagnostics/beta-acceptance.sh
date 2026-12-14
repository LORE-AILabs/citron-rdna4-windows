#!/usr/bin/env bash
# Local GPU-only release gate driver; never publishes or kills unrelated processes.
set -euo pipefail
cd "$(dirname -- "$0")/.."
: "${CITRON_MODEL:?Set validated first GGUF shard path}"
: "${CITRON_GPU:?Set verified discrete Vulkan index}"
: "${CITRON_DRM_CARD:?Set corresponding /sys/class/drm/cardN}"
: "${CITRON_PROMPT_16K:?Set synthetic near-16K raw prompt fixture}"
: "${CITRON_PROMPT_32K:?Set synthetic near-32K raw prompt fixture}"
: "${CITRON_PROMPT_64K:?Set synthetic near-64K raw prompt fixture}"
: "${CITRON_PROMPT_22K:?Set synthetic 20K-24K raw prompt capable of 4096 output}"
[[ "$CITRON_GPU" =~ ^[0-9]+$ ]]
# Accept either the sysfs board directory or the /dev/dri/cardN node; the
# matrix and the sampler both expect the sysfs directory with device counters.
drm_name=$(basename -- "$CITRON_DRM_CARD")
if [[ -f "/sys/class/drm/$drm_name/device/vendor" ]]; then
  CITRON_DRM_CARD="/sys/class/drm/$drm_name"
fi
[[ "$(cat "$CITRON_DRM_CARD/device/vendor" 2>/dev/null)" == "0x1002" ]] || { echo 'DRM card is not an AMD device' >&2; exit 2; }
[[ -r "$CITRON_DRM_CARD/device/mem_info_vram_total" ]] || { echo 'Missing VRAM counters for DRM card' >&2; exit 2; }
export CITRON_DRM_CARD
[[ "$CITRON_MODEL" == *-00001-of-00002.gguf ]]
shard2="${CITRON_MODEL%-00001-of-00002.gguf}-00002-of-00002.gguf"
[[ -r "$CITRON_MODEL" && -r "$shard2" ]]
git diff --quiet && git diff --cached --quiet || { echo 'Commit source changes before validating' >&2; exit 1; }
export CITRON_HOST_STAGING="${CITRON_HOST_STAGING:-1}"
export CITRON_VRAM_GUARD_MIB="${CITRON_VRAM_GUARD_MIB:-512}"
export CITRON_VRAM_RESERVE_MIB="${CITRON_VRAM_RESERVE_MIB:-512}"
ruby -r ./lib/citron/release_policy -e 'Citron::ReleasePolicy.configure!(context:32768,batch:4096,draft:nil,looped:nil,langfix:false,experimental:false,host:"127.0.0.1",allow_remote:false)'
out="$PWD/build/beta-evidence/$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$out"
{
  git rev-parse HEAD
  git submodule status --recursive
  ruby -v
  glslc --version
  vulkaninfo --summary
  lspci
  cat "$CITRON_DRM_CARD/device/mem_info_vram_total"
  cat "$CITRON_DRM_CARD/device/mem_info_vram_used"
  cat "$CITRON_DRM_CARD/device/mem_info_gtt_used"
} > "$out/environment.log" 2>&1
printf '%s  %s\n' \
  6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033 "$CITRON_MODEL" \
  419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 "$shard2" \
  | sha256sum -c | tee "$out/model-verification.log"
JOBS="${JOBS:-8}" rake release_check 2>&1 | tee "$out/build-test.log"

matrix() {
  local context=$1 batch=$2 limit=$3 prompt=$4 label=$5
  ruby diagnostics/rx9070-matrix.rb --modes ordinary --contexts "$context" --batches "$batch" \
    --gpu "$CITRON_GPU" --drm-card "$CITRON_DRM_CARD" --model "$CITRON_MODEL" --prompt "$prompt" \
    --limit "$limit" --warmups 1 --repeats 3 --seed 42 --temperature 0 --output "$out/$label" \
    2>&1 | tee "$out/$label.log"
  ruby -rjson -e '
    dir,context,limit,kind,total,reserve=ARGV
    context,limit,total,reserve=[context,limit,total,reserve].map(&:to_i)
    meta=JSON.parse(File.read(File.join(dir,"metadata.json")))
    n=meta.fetch("prompt_tokens")
    abort "fixture is not near context limit: #{n}" if kind.start_with?("near") && n<context-2048
    abort "22K fixture out of range: #{n}" if kind=="long" && !n.between?(20000,24000)
    abort "context overflow" if n+limit>context
    rows=File.readlines(File.join(dir,"runs.jsonl")).map { |line| JSON.parse(line) }
    abort "expected one warmup and three measured runs" unless rows.size==4 && rows.count { |r| r["warmup"] }==1
    rows.each do |r|
      abort "incomplete generation" unless r["valid"] && r["emitted_tokens"]==limit
      peak=r.dig("memory","peak_bytes","vram")
      abort "missing memory headroom" unless peak.is_a?(Integer) && total-peak>=reserve*1024*1024
    end
    puts "Matrix gate passed: #{kind}, #{n} input, #{limit} output"
  ' "$out/$label" "$context" "$limit" "$label" "$(cat "$CITRON_DRM_CARD/device/mem_info_vram_total")" "$CITRON_VRAM_GUARD_MIB"
}
matrix 16384 32 256 "$CITRON_PROMPT_16K" near16
matrix 32768 4096 256 "$CITRON_PROMPT_32K" near32
matrix 65536 4096 256 "$CITRON_PROMPT_64K" near64
matrix 32768 4096 4096 "$CITRON_PROMPT_22K" long

port="${CITRON_BETA_PORT:-8083}"
[[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && ((port<=65535))
pid=""
cleanup() { if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; pid=""; fi; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
for entry in '16384 32' '32768 4096' '65536 4096'; do
  read -r context batch <<< "$entry"
  ruby -rsocket -e 'TCPServer.new("127.0.0.1",Integer(ARGV.fetch(0))).close' "$port"
  deployment/rx9070/serve-ordinary.sh "$context" "$batch" "$port" > "$out/api-$context.log" 2>&1 &
  pid=$!
  ready=0
  for ((i=0;i<120;i++)); do
    kill -0 "$pid" 2>/dev/null || { echo 'Server exited before readiness' >&2; exit 1; }
    if curl -fsS --max-time 2 "http://127.0.0.1:$port/health" >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  ((ready==1)) || { echo 'HTTP readiness timed out' >&2; exit 1; }
  ruby diagnostics/rx9070-api-smoke.rb "http://127.0.0.1:$port" | tee "$out/smoke-$context.json"
  ruby diagnostics/beta-api-smoke.rb "http://127.0.0.1:$port" | tee "$out/monitoring-$context.json"
  if [[ "$context" == 65536 ]]; then
    ruby diagnostics/beta-soak.rb "http://127.0.0.1:$port" "$pid" "$CITRON_DRM_CARD" | tee "$out/soak.jsonl"
    ruby -rsjson -e '
      rows = File.readlines(ARGV[0]).map { |l| JSON.parse(l) }.select { |r| r["event"] == "sample" }
      last = rows.last
      abort "soak did not reach 50 requests" unless last && last["requests"] >= 50
      abort "soak did not run for 30 minutes" unless last && last["seconds"] >= 1800
      abort "soak final outcome not completed" unless last && last["status"]["last_outcome"] == "completed"
      vram = rows.map { |r| r["memory"]["vram_bytes"] }
      rss = rows.map { |r| r["memory"]["rss_kib"] }
      abort "VRAM drift exceeds 256 MiB" if vram.max - vram.min > 256 * 1024 * 1024
      abort "RSS drift exceeds 1 GiB" if rss.max - rss.min > 1024 * 1024
      puts format("Soak memory trend OK: %d samples, %d requests, VRAM drift %.1f MiB, RSS drift %.1f MiB",
                  rows.size, last["requests"], (vram.max - vram.min) / 1024.0 / 1024.0, (rss.max - rss.min) / 1024.0)
    ' "$out/soak.jsonl"
  fi
  cleanup
done
printf 'Automated candidate checks passed; still requires reference correctness, guard/recovery, llama-swap, license/CI review and maintainer sign-off.\nEvidence: %s\n' "$out"

#!/usr/bin/env ruby
# Rebuild the compact evidence files from the original local run; runs no tests.
require 'digest'
require 'fileutils'
require 'json'

abort "Usage: ruby #{$PROGRAM_NAME} LOCAL_RUN_DIR ITERATE_DIR OUTPUT_DIR" unless ARGV.size == 3
local, iterate = ARGV.first(2).map { |path| File.realpath(path) }
out = File.expand_path(ARGV.last)
abort 'Use a new output directory' if File.exist?(out) || File.symlink?(out)

logs = {
  'run-status' => ['run-status.log', /\A[a-z0-9-]+ rc=\d+\z/],
  'build-tests' => ['build-tests.log', /\A(?:\[\s*\d+%\] Built target [\w-]+|GPU policy: \d+ assertions passed|\d+ runs, \d+ assertions, \d+ failures, \d+ errors, \d+ skips)\z/],
  'final-tests' => ['review-final-test.log', /\A(?:\[\s*\d+%\] Built target [\w-]+|GPU policy: \d+ assertions passed|\d+ runs, \d+ assertions, \d+ failures, \d+ errors, \d+ skips)\z/],
  'spirv' => ['spirv.log', /\AValidated \d+ SPIR-V files; \d+ failures\z/],
  'gpu-selection-matrix' => ['fixed-selection-matrix.log', /\A(?:WARNING: radv is not a conformant Vulkan implementation, testing use only\.|citron: using AMD Radeon RX 9070 \(RADV GFX1201\) \(vendor .+|(?:split|gated) attention matched FP32 within [\de.+-]+ across \d+ outputs at nine selection lengths|pooled indexer matrix scores matched FP32 within [\de.+-]+ across the selection boundary)\z/],
  'gpu-tiled-score' => ['fixed-tiled-audit.log', /\A(?:tiled pool scores and causal tails matched scalar replay|\{:count=>[\d =>.,:+e\-\[\]\w]+\})\z/],
  'verifier' => ['fixed-verifier.log', /\Awrong block logits at width \d+, keep \d+\z/],
  'rollback-verifier' => ['baseline-verifier.log', /\Awrong block logits at width \d+, keep \d+\z/],
  'rollback-output-parity' => ['baseline-output-parity.log', /\A(?:ordinary|dflash) matches starting revision output\z/],
  'cpu-reference' => ['reference-compare.log', /\Atoken \d+ relative L2 [\de.+-]+ reference top-1 \d+ actual top-1 \d+ top-20 overlap \d+\z/],
  'swap-smoke' => ['post-fix-swap-probe.log', /\A(?:config is valid: 4 model\(s\), 0 peer\(s\)|Testing citron-rx9070-(?:16|32|64|128)k|citron-rx9070-(?:16|32|64|128)k: passed)\z/],
  'context-rejection' => ['round2-boundary-128-ordinary.log', /\ANo case fits \d+ prompt \+ \d+ output tokens\z/]
}

files = {}
manifest = []
select_lines = lambda do |source, pattern, output|
  lines = File.readlines(source, chomp: true).grep(pattern)
  abort "No matching lines in #{File.basename(source)}" if lines.empty?
  manifest << [File.basename(source), output, Digest::SHA256.file(source).hexdigest, lines.size]
  lines.join("\n") + "\n"
end
logs.each do |name, (input, pattern)|
  output = "#{name}.log"
  files[output] = select_lines.call(File.join(local, input), pattern, output)
end
files['prefill-profile.log'] = select_lines.call(File.join(iterate, 'local-fixed-prefill-profile.log'),
  /\Afirst \d+ prompt tokens [a-z\d_ ]+\s+[\d.]+ ms\z/, 'prefill-profile.log')

rows = []
metadata = []
cases = %w[fit host guard plan-reject long-screen short-width boundary-128b-4096
           fixed-agent22 fixed-16k fixed-64k fixed-128k fixed-short]
cases += Dir.children(local).grep(/\Around2-(?:agent22-(?:ordinary-(?:512|1024|4096)-[0-3]|dflash-(?:cutoff|low|adaptive|sampled))|boundary-(?:16|64)-ordinary)\z/).sort
cases.each do |name|
  dir = File.join(local, name)
  source = File.join(dir, 'metadata.json')
  record = JSON.parse(File.read(source))
  options = record.fetch('options').slice('batches', 'confidence', 'contexts', 'limit',
    'modes', 'repeats', 'seed', 'temperature', 'warmups', 'widths', 'adaptive')
  submodules = record.fetch('submodules').scan(/^.([0-9a-f]{40}) (deps\/(?:llama\.cpp|qwen4-langfix))\b/).to_h { |sha, path| [path, sha] }
  checkpoint = record.fetch('files').map { |entry| entry.slice('size', 'sha256') }
  item = record.slice('prompt_tokens', 'prompt_sha256', 'git', 'memory_env')
  item.merge!(case: name, source_sha256: Digest::SHA256.file(source).hexdigest,
    options: options, submodules: submodules, checkpoints: checkpoint)
  rss = File.join(local, "#{name}.rss")
  if File.file?(rss) && (match = File.read(rss).match(/^max_rss_kib=(\d+)$/))
    item[:max_rss_kib] = match[1].to_i
  end
  metadata << item

  input = File.join(dir, 'runs.jsonl')
  batch_rows = File.readlines(input).map do |line|
    row = JSON.parse(line)
    memory = row.fetch('memory').slice('baseline_bytes', 'peak_bytes', 'total_bytes', 'sample_ms')
    row.slice('context', 'batch', 'mode', 'width', 'trial', 'warmup', 'exit', 'emitted_tokens',
      'prefill_tps', 'decode_tps', 'rounds', 'accepted', 'proposed', 'valid').merge(case: name, memory: memory)
  end
  abort "Missing rows for #{name}" if batch_rows.empty?
  manifest << ["#{name}/runs.jsonl", 'benchmark-runs.jsonl', Digest::SHA256.file(input).hexdigest, batch_rows.size]
  rows.concat(batch_rows)
end
files['benchmark-runs.jsonl'] = rows.map { |row| JSON.generate(row) }.join("\n") + "\n"
files['benchmark-metadata.json'] = JSON.pretty_generate(metadata) + "\n"

errors = {
  'guard' => /\Acitron memory guard: resident allocation of \d+ bytes exceeds available \d+ minus reserve \d+\z/,
  'plan-reject' => /\Aplanned resident payload [\d.]+ MiB exceeds budget [\d.]+ MiB minus reserve [\d.]+ MiB; reduce context or prefill batch explicitly\z/
}
errors.each do |name, pattern|
  output = "#{name}.log"
  files[output] = File.readlines(File.join(local, name, 'runs.jsonl')).map do |line|
    basename = File.basename(JSON.parse(line).fetch('engine_log'))
    abort "Invalid engine log name for #{name}" unless basename.match?(/\Arx9070-[\dT-]+\.log\z/)
    source = File.join(iterate, basename)
    select_lines.call(source, pattern, output) if File.foreach(source, chomp: true).any? { |s| pattern.match?(s) }
  end.compact.join
  abort "No budget rejection for #{name}" if files[output].empty?
end

%w[ordinary dflash].each do |mode|
  input = "api-#{mode}-probe.log"
  source = File.join(local, input)
  response = JSON.parse(File.read(source)).slice('cached_preencoded', 'cached_parked', 'cached_other',
    'cached_after_cancel', 'resume_seconds', 'stop_and_sse_parity', 'speculation')
  output = "api-#{mode}.json"
  files[output] = JSON.pretty_generate(response) + "\n"
  manifest << [input, output, Digest::SHA256.file(source).hexdigest, 1]
end
files['sources.tsv'] = ([%w[source archive source_sha256 retained_records]] + manifest).map { |row| row.join("\t") }.join("\n") + "\n"

FileUtils.mkdir_p(out)
files.each { |name, body| File.write(File.join(out, name), body) }
puts "Archived #{files.size} files and #{rows.size} benchmark rows from #{cases.size} cases"

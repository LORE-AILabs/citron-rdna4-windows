#!/usr/bin/env ruby
# Issue #5: real HTTP regression; run with an exclusive RX 9070.
require 'json'
require 'net/http'
require 'digest'
require 'open3'
require 'fileutils'
require 'socket'
require 'time'
require 'securerandom'

module PrefillHistory
  ROOT = File.expand_path('..', __dir__)
  PROMPT = 'A traveler wrote a postcard: Café, mañana, and 東京 are words from different places. The postcard says'.freeze
  MODEL_ALIAS = 'qwen4-35b-a3b-rdna4'.freeze
  FIRST_SHARD = /-00001-of-00002\.gguf\z/.freeze
  MODEL_HASHES = %w[
    6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033
    419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4
  ].freeze
  SERVER_ENV = {
    'CITRON_HOST_STAGING'=>'1', 'CITRON_VRAM_GUARD_MIB'=>'512', 'CITRON_VRAM_RESERVE_MIB'=>'512'
  }.freeze
  STARTUP_TIMEOUT = 120
  SHUTDOWN_TIMEOUT = 10
  # Beta-valid (context, batch) pairs. ReleasePolicy pins batch 32 for contexts
  # <= 16384 and batch 4096 above; 32K/4096 is the issue #5 reproduction.
  CONFIGS = [[32768, 4096], [16384, 32]].freeze

  module_function

  def command(*args)
    out, status = Open3.capture2e(*args, chdir: ROOT)
    verify(status.success?, "command failed (#{status.exitstatus}): #{args.join(' ')}\n#{out.strip}")
    out.strip
  end

  def verify(condition, message)
    raise ArgumentError, message unless condition
  end

  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def validate_gpu(gpu)
    verify(gpu.is_a?(String) && /\A[0-9]+\z/.match?(gpu), 'invalid GPU index')
    gpu
  end

  def parse_port(value)
    text = value.to_s
    verify(/\A[0-9]+\z/.match?(text), 'invalid port')
    port = Integer(text, 10)
    verify(port.between?(1024, 65535), 'invalid port')
    port
  end

  def second_shard(model)
    verify(model.end_with?('-00001-of-00002.gguf'), 'expected first shard')
    model.sub(FIRST_SHARD, '-00002-of-00002.gguf')
  end

  def server_environment(source = ENV)
    source.keys.grep(/\ACITRON_/).to_h { |key| [key, nil] }.merge(SERVER_ENV)
  end

  def log_tail(path, limit = 4096)
    return '(no log)' unless path && File.file?(path)
    File.open(path, 'rb') do |file|
      file.seek([file.size-limit, 0].max)
      file.read(limit).to_s.force_encoding(Encoding::UTF_8).scrub
    end
  rescue SystemCallError
    '(log unreadable)'
  end

  def request(port, path, data = nil, read_timeout: 600)
    http = Net::HTTP.new('127.0.0.1', port, nil)
    http.open_timeout = 2
    http.read_timeout = read_timeout
    http.max_retries = 0
    response = data ? http.post(path, JSON.generate(data), {'Content-Type'=>'application/json'}) : http.get(path)
    verify(response.code == '200', "#{path}: HTTP #{response.code} #{response.body.to_s.slice(0,200)}")
    JSON.parse(response.body)
  end

  def completion_body(prompt, reuse, model_alias: MODEL_ALIAS)
    {model: model_alias, prompt: prompt, max_tokens: 1, temperature: 0,
     presence_penalty: 0, repetition_penalty: 1, reasoning_effort: 'off',
     seed: 1, cache_prompt: reuse, stream: false}
  end

  def completion_result(body)
    raise ArgumentError, 'completion response must be an object' unless body.is_a?(Hash)
    usage = body['usage']
    raise ArgumentError, 'missing usage' unless usage.is_a?(Hash)
    details = usage['prompt_tokens_details']
    raise ArgumentError, 'missing prompt_tokens_details' unless details.is_a?(Hash)
    prompt_tokens = usage['prompt_tokens']
    cached = details['cached_tokens']
    verify(prompt_tokens.is_a?(Integer) && prompt_tokens.positive?, 'invalid prompt_tokens')
    verify(cached.is_a?(Integer) && cached.between?(0, prompt_tokens-1), 'invalid cached_tokens')
    verify(usage['completion_tokens'].eql?(1), 'expected exactly one emitted token')
    choices = body['choices']
    verify(choices.is_a?(Array) && choices.size == 1, 'expected exactly one choice')
    choice = choices[0]
    verify(choice.is_a?(Hash), 'invalid choice')
    text = choice['text']
    verify(text.is_a?(String) && !text.empty?, 'empty token text')
    finish = choice['finish_reason']
    verify(finish == 'length', 'expected length termination')
    {text: text, prompt_tokens: prompt_tokens, cached: cached, finish: finish}
  end

  def completion(port, prompt, reuse, model_alias: MODEL_ALIAS)
    body = completion_body(prompt, reuse, model_alias: model_alias)
    response = request(port, '/v1/completions', body)
    verify(response.is_a?(Hash) && response['model'] == model_alias, 'completion from unexpected model alias')
    completion_result(response)
  end

  def compare(expected, actual, reuse:)
    %i[text prompt_tokens finish].each do |field|
      verify(actual[field] == expected[field],
             "completion #{field} mismatch: expected #{expected[field].inspect}, got #{actual[field].inspect}")
    end
    if reuse
      verify(actual[:cached] == actual[:prompt_tokens]-1,
             "expected full cached prefix, got #{actual[:cached]}/#{actual[:prompt_tokens]}")
    else
      verify(actual[:cached].zero?, "expected no cached tokens, got #{actual[:cached]}")
    end
  end

  def validate_initial_status(status, context, model_alias: MODEL_ALIAS)
    verify(status.is_a?(Hash) && status['status'] == 'ok' &&
           status['model'] == model_alias && status['context_size'].eql?(context) &&
           status['draft_enabled'] == false && status['graph_ready'] == false &&
           status['busy'] == false && status['queued_requests'].eql?(0) &&
           status['last_outcome'] == 'none', 'server is not an unused ordinary instance of the requested profile')
  end

  def selected_device(summary, index)
    # Each GPU header precedes its associated block; discard the preamble.
    sections = summary.split(/^[ \t]*(GPU[0-9]+):[ \t]*$/)
    # split returns [preamble, header, body, header, body, ...].
    device = sections.drop(1).each_slice(2).find { |name, _| name == "GPU#{Integer(index, 10)}" }&.last
    verify(device && device.match?(/^\s*deviceName\s*=.*\bRX 9070\b(?!\s+(?:XT|GRE)\b)/i) &&
           device.match?(/^\s*driverName\s*=\s*radv\b/i), 'selected Vulkan index is not an RX 9070/RADV device')
    device.strip
  end

  def record_comparison(path, context:, batch:, repeat:, label:, baseline:, actual:, reuse:)
    record = {context: context, batch: batch, repeat: repeat, case: label,
              baseline: baseline, result: actual}
    begin
      compare(baseline, actual, reuse: reuse)
      record[:parity] = true
    rescue ArgumentError => e
      record[:parity] = false
      record[:error] = e.message
      raise
    ensure
      line = JSON.generate(record)
      File.open(path, 'a') { |file| file.puts(line) }
      puts line
    end
  end

  def child_exit_status(pid)
    done = Process.wait2(pid, Process::WNOHANG)
    done&.last
  end

  def stop_server(pid)
    # Only signal an owned, unreaped child. A recycled PID may belong to
    # an unrelated process after a previous wait.
    begin
      return if child_exit_status(pid)
    rescue Errno::ECHILD
      return
    end
    begin
      Process.kill('TERM', pid)
    rescue Errno::ESRCH
      # Child may have exited between wait and signal; still reap it.
    end
    deadline = monotonic + SHUTDOWN_TIMEOUT
    loop do
      begin
        return if Process.wait2(pid, Process::WNOHANG)
      rescue Errno::ECHILD
        return
      end
      if monotonic >= deadline
        begin
          Process.kill('KILL', pid)
        rescue Errno::ESRCH
        end
        begin
          Process.wait2(pid)
        rescue Errno::ECHILD
        end
        return
      end
      sleep 0.1
    end
  end

  def with_server(model, gpu, context, batch, port, log)
    env = server_environment
    begin
      TCPServer.open('127.0.0.1', port) { } # fail if already occupied
    rescue Errno::EADDRINUSE
      raise ArgumentError, "port #{port} is already in use"
    end
    # Unique per-child alias prevents a different HTTP server on the same port
    # from satisfying readiness after the bind preflight.
    model_alias = "#{MODEL_ALIAS}-issue5-#{SecureRandom.hex(8)}"
    pid = Process.spawn(env, File.join(ROOT,'bin/citron'), '--listen', "127.0.0.1:#{port}",
      '--model', model, '--gpu', gpu, '--context-size', context.to_s, '--prefill-batch', batch.to_s,
      '--cache-sessions', '2', '--cache-ram', '4096', '--reasoning', 'off', '--alias', model_alias,
      chdir: ROOT, out: log, err: [:child, :out])
    deadline = monotonic + STARTUP_TIMEOUT
    loop do
      if (status = child_exit_status(pid))
        pid = nil
        detail = status.exitstatus ? "status #{status.exitstatus}" : "signal #{status.termsig}"
        raise ArgumentError, "server exited during startup (#{detail}): #{log_tail(log)}"
      end
      begin
        status = request(port, '/api/status', read_timeout: 5)
        validate_initial_status(status, context, model_alias: model_alias)
        if (exited = child_exit_status(pid))
          pid = nil
          raise ArgumentError, "server exited during readiness: #{exited.inspect}"
        end
        break
      rescue Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EPIPE, EOFError, Net::OpenTimeout, Net::ReadTimeout
        raise ArgumentError, "server startup timeout: #{log_tail(log)}" if monotonic >= deadline
        sleep 0.25
      end
    end
    yield model_alias
  ensure
    stop_server(pid) if pid
  end
end

if $PROGRAM_NAME == __FILE__
  model_arg = ENV['CITRON_MODEL']
  abort 'CITRON_MODEL must name the first GGUF shard' if model_arg.nil? || model_arg.empty?
  begin
    gpu = PrefillHistory.validate_gpu(ENV['CITRON_GPU'] || abort('CITRON_GPU must name the RX 9070 Vulkan index'))
    port = PrefillHistory.parse_port(ENV.fetch('PORT', '18083'))
  rescue ArgumentError => e
    abort e.message
  end
  begin
    model = File.expand_path(model_arg)
    ple = PrefillHistory.second_shard(model)
    [model, ple].each { |path| PrefillHistory.verify(File.file?(path) && File.readable?(path), 'model shard missing or unreadable') }
  rescue Errno::ENOENT => e
    abort "model shard missing: #{e.message}"
  rescue ArgumentError => e
    abort e.message
  end
  PrefillHistory.verify(PrefillHistory.command('git', 'status', '--porcelain', '--ignore-submodules=none').empty?,
                        'require clean committed source')
  dir = File.join(PrefillHistory::ROOT, 'build', 'issue5',
                  Time.now.utc.strftime('%Y%m%dT%H%M%S') + "-#{Process.pid}")
  FileUtils.mkdir_p(dir)
  hashes = [model, ple].map { |path| Digest::SHA256.file(path).hexdigest }
  PrefillHistory.verify(hashes == PrefillHistory::MODEL_HASHES, "model hash mismatch: #{hashes.inspect}")
  source = PrefillHistory.command('git', 'rev-parse', 'HEAD')
  submodules = PrefillHistory.command('git', 'submodule', 'status', '--recursive')
  PrefillHistory.verify(submodules.lines.none? { |line| line.match?(/^[+U-]/) }, 'submodule checkout not pinned')
  vulkan = PrefillHistory.command('vulkaninfo', '--summary')
  selected = PrefillHistory.selected_device(vulkan, gpu)
  File.write(File.join(dir, 'environment.json'), JSON.pretty_generate(
    source: source, submodules: submodules,
    ruby: RUBY_DESCRIPTION, vulkan: vulkan, selected_device: selected,
    server_env: PrefillHistory::SERVER_ENV,
    gpu: gpu, model_hashes: hashes,
    fixture_sha256: Digest::SHA256.hexdigest(PrefillHistory::PROMPT),
    primer_sha256: Digest::SHA256.hexdigest('x')))
  evidence = File.join(dir, 'comparisons.jsonl')
  PrefillHistory::CONFIGS.each do |context, batch|
    canonical = nil
    3.times do |repeat|
      PrefillHistory.with_server(model, gpu, context, batch, port, File.join(dir, "#{context}-#{batch}-#{repeat}-cold.log")) do |model_alias|
        baseline = PrefillHistory.completion(port, PrefillHistory::PROMPT, false, model_alias: model_alias)
        PrefillHistory.verify(baseline[:prompt_tokens] == 24 && baseline[:cached].zero?,
                              'original fixture mismatch')
        canonical ||= baseline
        PrefillHistory.record_comparison(evidence, context: context, batch: batch, repeat: repeat,
          label: 'cold', baseline: canonical, actual: baseline, reuse: false)
        warm = PrefillHistory.completion(port, PrefillHistory::PROMPT, true, model_alias: model_alias)
        PrefillHistory.record_comparison(evidence, context: context, batch: batch, repeat: repeat,
          label: 'cold-warm', baseline: canonical, actual: warm, reuse: true)
      end
      PrefillHistory.with_server(model, gpu, context, batch, port, File.join(dir, "#{context}-#{batch}-#{repeat}-primed.log")) do |model_alias|
        primer = PrefillHistory.completion(port, 'x', false, model_alias: model_alias)
        PrefillHistory.verify(primer[:cached].zero? && primer[:prompt_tokens] < 24, 'invalid primer')
        actual = PrefillHistory.completion(port, PrefillHistory::PROMPT, false, model_alias: model_alias)
        PrefillHistory.record_comparison(evidence, context: context, batch: batch, repeat: repeat,
          label: 'primed', baseline: canonical, actual: actual, reuse: false)
        warm = PrefillHistory.completion(port, PrefillHistory::PROMPT, true, model_alias: model_alias)
        PrefillHistory.record_comparison(evidence, context: context, batch: batch, repeat: repeat,
          label: 'primed-warm', baseline: canonical, actual: warm, reuse: true)
      end
    end
  end
  PrefillHistory.verify(PrefillHistory.command('git', 'rev-parse', 'HEAD') == source &&
    PrefillHistory.command('git', 'status', '--porcelain', '--ignore-submodules=none').empty? &&
    PrefillHistory.command('git', 'submodule', 'status', '--recursive') == submodules, 'source changed during run')
  puts JSON.generate(status: 'passed', scope: 'issue5 HTTP text parity only', evidence: dir)
end

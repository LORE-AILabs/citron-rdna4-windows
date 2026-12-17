#!/usr/bin/env ruby
# Issue #5: real HTTP regression; run with an exclusive RX 9070.
require 'json'
require 'net/http'
require 'digest'
require 'open3'
require 'fileutils'
require 'socket'
require 'time'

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
    data = File.binread(path)
    data.byteslice([data.bytesize-limit, 0].max, limit).force_encoding(Encoding::UTF_8).scrub
  rescue SystemCallError
    '(log unreadable)'
  end

  def request(port, path, data = nil, read_timeout: 600)
    http = Net::HTTP.new('127.0.0.1', port, nil)
    http.open_timeout = 2
    http.read_timeout = read_timeout
    response = data ? http.post(path, JSON.generate(data), {'Content-Type'=>'application/json'}) : http.get(path)
    verify(response.code == '200', "#{path}: HTTP #{response.code} #{response.body.to_s.slice(0,200)}")
    JSON.parse(response.body)
  end

  def completion_body(prompt, reuse)
    {model: MODEL_ALIAS, prompt: prompt, max_tokens: 1, temperature: 0,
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
    verify(cached.is_a?(Integer) && cached.between?(0, prompt_tokens), 'invalid cached_tokens')
    verify(usage['completion_tokens'] == 1, 'expected exactly one emitted token')
    choices = body['choices']
    verify(choices.is_a?(Array) && !choices.empty?, 'missing choices')
    choice = choices[0]
    verify(choice.is_a?(Hash), 'invalid choice')
    text = choice['text']
    verify(text.is_a?(String) && !text.empty?, 'empty token text')
    finish = choice['finish_reason']
    verify(finish.is_a?(String) && !finish.empty?, 'missing finish_reason')
    {text: text, prompt_tokens: prompt_tokens, cached: cached, finish: finish}
  end

  def completion(port, prompt, reuse)
    body = completion_body(prompt, reuse)
    completion_result(request(port, '/v1/completions', body))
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

  def child_exit_status(pid)
    done = Process.wait2(pid, Process::WNOHANG)
    done&.last
  end

  def stop_server(pid)
    begin
      Process.kill('TERM', pid)
    rescue Errno::ESRCH
      return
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
    pid = Process.spawn(env, File.join(ROOT,'bin/citron'), '--listen', "127.0.0.1:#{port}",
      '--model', model, '--gpu', gpu, '--context-size', context.to_s, '--prefill-batch', batch.to_s,
      '--cache-sessions', '2', '--cache-ram', '4096', '--reasoning', 'off', '--alias', MODEL_ALIAS,
      chdir: ROOT, out: log, err: [:child, :out])
    deadline = monotonic + STARTUP_TIMEOUT
    loop do
      if (status = child_exit_status(pid))
        pid = nil
        detail = status.exitstatus ? "status #{status.exitstatus}" : "signal #{status.termsig}"
        raise ArgumentError, "server exited during startup (#{detail}): #{log_tail(log)}"
      end
      begin
        request(port, '/health', read_timeout: 5)
        break
      rescue Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EPIPE, EOFError, Net::OpenTimeout, Net::ReadTimeout
        verify(monotonic < deadline, "server startup timeout: #{log_tail(log)}")
        sleep 0.25
      end
    end
    yield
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
    model = File.realpath(model_arg)
    ple = File.realpath(PrefillHistory.second_shard(model))
  rescue Errno::ENOENT => e
    abort "model shard missing: #{e.message}"
  rescue ArgumentError => e
    abort e.message
  end
  PrefillHistory.verify(PrefillHistory.command('git', 'status', '--porcelain').empty?,
                        'require clean committed source')
  dir = File.join(PrefillHistory::ROOT, 'build', 'issue5',
                  Time.now.utc.strftime('%Y%m%dT%H%M%S') + "-#{Process.pid}")
  FileUtils.mkdir_p(dir)
  hashes = [model, ple].map { |path| Digest::SHA256.file(path).hexdigest }
  PrefillHistory.verify(hashes == PrefillHistory::MODEL_HASHES, "model hash mismatch: #{hashes.inspect}")
  File.write(File.join(dir, 'environment.json'), JSON.pretty_generate(
    source: PrefillHistory.command('git', 'rev-parse', 'HEAD'),
    submodules: PrefillHistory.command('git', 'submodule', 'status', '--recursive'),
    ruby: RUBY_DESCRIPTION,
    vulkan: PrefillHistory.command('vulkaninfo', '--summary'),
    gpu: gpu, model_hashes: hashes,
    fixture_sha256: Digest::SHA256.hexdigest(PrefillHistory::PROMPT),
    primer_sha256: Digest::SHA256.hexdigest('x')))
  PrefillHistory::CONFIGS.each do |context, batch|
    3.times do |repeat|
      baseline = nil
      PrefillHistory.with_server(model, gpu, context, batch, port, File.join(dir, "#{context}-#{batch}-#{repeat}-cold.log")) do
        baseline = PrefillHistory.completion(port, PrefillHistory::PROMPT, false)
        PrefillHistory.verify(baseline[:prompt_tokens] == 24 && baseline[:cached].zero?,
                              'original fixture mismatch')
        warm = PrefillHistory.completion(port, PrefillHistory::PROMPT, true)
        PrefillHistory.compare(baseline, warm, reuse: true)
        puts JSON.generate(context: context, batch: batch, repeat: repeat, case: 'warm', baseline: baseline, result: warm)
      end
      PrefillHistory.with_server(model, gpu, context, batch, port, File.join(dir, "#{context}-#{batch}-#{repeat}-primed.log")) do
        primer = PrefillHistory.completion(port, 'x', false)
        PrefillHistory.verify(primer[:cached].zero? && primer[:prompt_tokens] < 24, 'invalid primer')
        actual = PrefillHistory.completion(port, PrefillHistory::PROMPT, false)
        PrefillHistory.compare(baseline, actual, reuse: false)
        puts JSON.generate(context: context, batch: batch, repeat: repeat, case: 'primed', baseline: baseline, result: actual)
        warm = PrefillHistory.completion(port, PrefillHistory::PROMPT, true)
        PrefillHistory.compare(baseline, warm, reuse: true)
      end
    end
  end
  puts JSON.generate(status: 'passed', scope: 'issue5 HTTP text parity only', evidence: dir)
end

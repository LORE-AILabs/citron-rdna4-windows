require 'minitest/autorun'
require 'rbconfig'
require 'tmpdir'
require_relative '../diagnostics/check-prefill-history'
require_relative '../lib/citron/release_policy'

class PrefillHistoryTest < Minitest::Test
  H = PrefillHistory

  def response(text: ' the', prompt_tokens: 24, cached: 0, completion_tokens: 1, finish: 'length')
    {
      'choices' => [{'text' => text, 'finish_reason' => finish}],
      'usage' => {'prompt_tokens' => prompt_tokens, 'completion_tokens' => completion_tokens,
                  'prompt_tokens_details' => {'cached_tokens' => cached}}
    }
  end

  def test_completion_result_validates_exact_single_token_response
    assert_equal({text: ' the', prompt_tokens: 24, cached: 0, finish: 'length'}, H.completion_result(response))
    assert_raises(ArgumentError) { H.completion_result([]) }
    assert_raises(ArgumentError) { H.completion_result(response.tap { |b| b.delete('usage') }) }
    assert_raises(ArgumentError) { H.completion_result(response.tap { |b| b['usage'].delete('prompt_tokens_details') }) }
    assert_raises(ArgumentError) { H.completion_result(response.tap { |b| b['choices'] = [] }) }
    assert_raises(ArgumentError) { H.completion_result(response(text: '')) }
    assert_raises(ArgumentError) { H.completion_result(response(completion_tokens: 2)) }
    assert_raises(ArgumentError) { H.completion_result(response(prompt_tokens: 0)) }
    assert_raises(ArgumentError) { H.completion_result(response(cached: 25)) }
    assert_raises(ArgumentError) { H.completion_result(response(finish: nil)) }
    assert_raises(ArgumentError) { H.completion_result(response(finish: 'stop')) }
    assert_raises(ArgumentError) { H.completion_result(response(completion_tokens: 1.0)) }
    assert_raises(ArgumentError) { H.completion_result(response(cached: 24)) }
    assert_raises(ArgumentError) { H.completion_result(response.tap { |b| b['choices'] *= 2 }) }
  end

  def test_compare_requires_identical_result_and_cache_state
    baseline = {text: ':', prompt_tokens: 24, cached: 0, finish: 'length'}
    H.compare(baseline, baseline, reuse: false)
    H.compare(baseline, baseline.merge(cached: 23), reuse: true)
    assert_raises(ArgumentError) { H.compare(baseline, baseline.merge(text: ' the'), reuse: false) }
    assert_raises(ArgumentError) { H.compare(baseline, baseline.merge(prompt_tokens: 23), reuse: false) }
    assert_raises(ArgumentError) { H.compare(baseline, baseline.merge(finish: 'stop'), reuse: false) }
    assert_raises(ArgumentError) { H.compare(baseline, baseline.merge(cached: 1), reuse: false) }
    assert_raises(ArgumentError) { H.compare(baseline, baseline, reuse: true) }
    assert_raises(ArgumentError) { H.compare(baseline, baseline.merge(cached: 1), reuse: true) }
  end

  def test_completion_body_requests_greedy_single_token_and_cache_toggle
    cold = H.completion_body('x', false)
    warm = H.completion_body('x', true)
    assert_equal H::MODEL_ALIAS, cold[:model]
    assert_equal false, cold[:cache_prompt]
    assert_equal true, warm[:cache_prompt]
    assert_equal 1, cold[:max_tokens]
    assert_equal 0, cold[:temperature]
    assert_equal 0, cold[:presence_penalty]
    assert_equal 1, cold[:repetition_penalty]
    assert_equal 1, cold[:seed]
    assert_equal false, cold[:stream]
    assert_equal 'unique-alias', H.completion_body('x', false, model_alias: 'unique-alias')[:model]
  end

  def test_server_environment_keeps_only_ordinary_beta_controls
    source = {'PATH'=>'/bin', 'CITRON_MODEL'=>'/model.gguf', 'CITRON_GPU'=>'1',
              'CITRON_PREFILL_REUSABLE_TAILS'=>'1', 'CITRON_VRAM_GUARD_MIB'=>'1024'}
    env = H.server_environment(source)
    expected = {
      'CITRON_MODEL'=>nil, 'CITRON_GPU'=>nil, 'CITRON_PREFILL_REUSABLE_TAILS'=>nil,
      'CITRON_VRAM_GUARD_MIB'=>nil
    }.merge(H::SERVER_ENV)
    assert_equal expected, env
    refute env.key?('PATH')
  end

  def test_second_shard_requires_the_known_first_shard_suffix
    assert_equal '/tmp/model-00002-of-00002.gguf', H.second_shard('/tmp/model-00001-of-00002.gguf')
    assert_raises(ArgumentError) { H.second_shard('/tmp/model-00002-of-00002.gguf') }
    assert_raises(ArgumentError) { H.second_shard('/tmp/model.gguf') }
  end

  def test_port_and_gpu_validation
    assert_equal 18083, H.parse_port('18083')
    assert_equal 1024, H.parse_port('1024')
    assert_equal 65535, H.parse_port(65535)
    %w[0 1023 65536 abc -1].each { |value| assert_raises(ArgumentError) { H.parse_port(value) } }
    assert_equal '1', H.validate_gpu('1')
    ['', 'x', '-1', nil, 1].each { |value| assert_raises(ArgumentError) { H.validate_gpu(value) } }
  end

  # ReleasePolicy pins batch 32 for contexts <= 16384 and batch 4096 above; an
  # invalid pair aborts the spawned server at startup. Guard both settings.
  def test_configs_are_beta_valid_context_batch_pairs
    assert_equal [[32768, 4096], [16384, 32]], H::CONFIGS
    H::CONFIGS.each do |context, batch|
      env = H::SERVER_ENV.dup
      args = {context: context, batch: batch, draft: nil, looped: nil, langfix: false,
              experimental: false, host: '127.0.0.1', allow_remote: false, env: env}
      assert_equal batch, Citron::ReleasePolicy.configure!(**args)
      assert_raises(ArgumentError) do
        Citron::ReleasePolicy.configure!(**args.merge(batch: batch == 32 ? 4096 : 32))
      end
    end
  end

  def test_initial_status_requires_fresh_ordinary_profile
    status = {'status'=>'ok', 'model'=>H::MODEL_ALIAS, 'context_size'=>32768,
              'draft_enabled'=>false, 'graph_ready'=>false, 'busy'=>false,
              'queued_requests'=>0, 'last_outcome'=>'none'}
    H.validate_initial_status(status, 32768)
    assert_raises(ArgumentError) { H.validate_initial_status(status, 32768, model_alias: 'different-child') }
    {'model'=>'other', 'context_size'=>16384, 'draft_enabled'=>true, 'graph_ready'=>true,
     'busy'=>true, 'queued_requests'=>1, 'last_outcome'=>'completed'}.each do |key, value|
      assert_raises(ArgumentError) { H.validate_initial_status(status.merge(key=>value), 32768) }
    end
  end

  def test_selected_vulkan_device_is_checked_by_index_and_driver
    summary = "Devices:\nGPU0:\n  deviceName = AMD Radeon Graphics\n  driverName = radv\n" +
              "GPU1:\n  deviceName = AMD Radeon RX 9070 (RADV NAVI48)\n  driverName = radv\n"
    assert_match(/RX 9070/, H.selected_device(summary, '1'))
    assert_raises(ArgumentError) { H.selected_device(summary, '0') }
    assert_raises(ArgumentError) { H.selected_device(summary, '2') }
    assert_raises(ArgumentError) { H.selected_device(summary.sub('RX 9070', 'RX 9070 XT'), '1') }
    assert_raises(ArgumentError) { H.selected_device(summary.sub(/radv\n\z/, "amdvlk\n"), '1') }
  end

  def test_comparison_persists_success_and_mismatch
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'comparisons.jsonl')
      baseline = {text: ':', prompt_tokens: 24, cached: 0, finish: 'length'}
      args = {context: 32768, batch: 4096, repeat: 0, label: 'cold',
              baseline: baseline, actual: baseline, reuse: false}
      capture_io { H.record_comparison(path, **args) }
      capture_io do
        assert_raises(ArgumentError) do
          H.record_comparison(path, **args.merge(repeat: 1, actual: baseline.merge(text: ' the')))
        end
      end
      rows = File.readlines(path).map { |line| JSON.parse(line) }
      assert_equal [true, false], rows.map { |row| row.fetch('parity') }
      assert_equal ' the', rows.last.dig('result', 'text')
      assert_match(/mismatch/, rows.last.fetch('error'))
    end
  end

  def test_log_tail_returns_bounded_text_and_handles_missing_logs
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'server.log')
      File.write(path, "line1\nline2\n")
      assert_equal "line1\nline2\n", H.log_tail(path)
      assert_equal "line2\n", H.log_tail(path, 6)
      assert_equal '(no log)', H.log_tail(File.join(dir, 'missing.log'))
    end
  end

  def test_stop_server_terminates_and_reaps_child
    pid = Process.spawn(RbConfig.ruby, '-e', 'sleep 30')
    assert_nil H.child_exit_status(pid)
    H.stop_server(pid)
    assert_raises(Errno::ECHILD) { Process.waitpid(pid, Process::WNOHANG) }
    H.stop_server(pid)
  end

  def test_child_exit_status_reports_early_exit
    pid = Process.spawn(RbConfig.ruby, '-e', 'exit 7')
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    status = nil
    loop do
      status = H.child_exit_status(pid)
      break if status || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.01
    end
    refute_nil status
    assert_equal 7, status.exitstatus
    H.stop_server(pid)
  ensure
    H.stop_server(pid) if pid
  end
end

require 'minitest/autorun'
require 'tmpdir'
require_relative '../diagnostics/check-prefix-cache-parity'

class PrefixCacheParityTest < Minitest::Test
  P = PrefixCacheParity

  def result
    {cached:23,tokens:[7,8,9,10],finish:'length',
     trace:[[:restore,23],[:rewind,23,true],[:prefill,23,32],*9.times.map { |i| [:prefill,55+i,1] },
            *4.times.map { |i| [:head,64+i,'hash'] }]}
  end

  def test_trace_requires_the_exact_path_and_contiguous_dispatches
    assert_equal result,P.check_trace(result,64,23,limit:4,restored:true)
    assert_raises(ArgumentError) { P.check_trace(result,64,22,limit:4,restored:true) }
    assert_raises(ArgumentError) { P.check_trace(result,64,23,limit:4) }
    r = result
    r[:trace].delete([:rewind,23,true])
    assert_raises(ArgumentError) { P.check_trace(r,64,23,limit:4,restored:true) }
    r = result
    r[:trace][2] = [:prefill,24,32]
    assert_raises(ArgumentError) { P.check_trace(r,64,23,limit:4,restored:true) }
    r = result
    r[:trace].pop
    assert_raises(ArgumentError) { P.check_trace(r,64,23,limit:4,restored:true) }
  end

  def test_exact_token_and_finish_comparison_does_not_hide_logit_drift
    a = result
    b = result
    assert_equal({parity:true,head_bytes_equal:true},P.compare(a,b))
    b[:trace].last[2] = 'different'
    assert_equal({parity:true,head_bytes_equal:false},P.compare(a,b))
    b[:tokens][-1] = 99
    refute P.compare(a,b)[:parity]
    refute P.compare(a,a.merge(finish:'stop'))[:parity]
  end

  def test_natural_eog_requires_emission_and_actual_head
    r = result.merge(tokens:[7],finish:'stop')
    r[:trace] = r[:trace][0...-2]
    assert_equal r,P.check_trace(r,64,23,limit:4,restored:true)
    assert_raises(ArgumentError) { P.check_trace(r.merge(tokens:[]),64,23,limit:4,restored:true) }
    assert_raises(ArgumentError) { P.check_trace(r.merge(finish:'length'),64,23,limit:4,restored:true) }
  end

  def test_fixture_bounds_and_supported_profiles
    assert_equal [1,2,1,2,1], P.ids([1,2],4)
    assert_raises(ArgumentError) { P.ids([],1) }
    P::EXTENSIONS.each { |n| assert_operator P.final_boundary(n),:>,n }
    P::CONFIGS.each do |context,batch|
      assert_equal batch,Citron::ReleasePolicy.configure!(context:context,batch:batch,draft:nil,looped:nil,
        langfix:false,experimental:false,host:nil,allow_remote:false,env:{})
    end
  end

  def test_smoke_plan_is_explicit_and_full_remains_default
    full = P.plan(['--confirm-exclusive-gpu'])
    smoke = P.plan(['--smoke','--confirm-exclusive-gpu'])
    assert_equal 'full',full[:mode]
    assert_equal 198,full[:expected_comparisons]
    assert_equal P::CONFIGS,full[:configs]
    assert_equal P::FIXTURES,full[:fixtures]
    assert_equal 'smoke',smoke[:mode]
    assert_equal 11,smoke[:expected_comparisons]
    assert_equal [[32768,4096]],smoke[:configs]
    assert_equal [:structured],smoke[:fixtures].keys
    assert_equal [23,4095,4097],smoke[:extensions]
    assert_equal [8191,8193],smoke[:edits]
    [[],['--smoke'],['--confirm-exclusive-gpu','--bogus'],
     ['--confirm-exclusive-gpu','--smoke','--smoke']].each do |args|
      assert_raises(ArgumentError) { P.plan(args) }
    end
  end

  def test_sampled_reserve_is_not_relaxed
    sample = {vram_total:1024*1024**2,vram_used:512*1024**2}
    assert_equal result.merge(memory:sample),P.check_trace(result.merge(memory:sample),64,23,limit:4,restored:true)
    sample = sample.merge(vram_used:sample[:vram_used]+1)
    assert_raises(ArgumentError) { P.check_trace(result.merge(memory:sample),64,23,limit:4,restored:true) }
  end

  def test_real_memory_sampler_feeds_reserve_validation
    Dir.mktmpdir do |device|
      mib = 1024**2
      File.write(File.join(device,'mem_info_vram_total'),1024*mib)
      File.write(File.join(device,'mem_info_vram_used'),512*mib)
      File.write(File.join(device,'mem_info_gtt_used'),64*mib)
      sample = P.memory(device)
      assert_equal 1024*mib,sample.fetch(:vram_total)
      assert_equal 512*mib,sample.fetch(:vram_used)
      assert_equal 64*mib,sample.fetch(:gtt_used)
      assert_operator sample.fetch(:rss_kib),:>,0
      assert_equal result.merge(memory:sample),P.check_trace(result.merge(memory:sample),64,23,limit:4,restored:true)
      File.write(File.join(device,'mem_info_vram_used'),512*mib+1)
      error = assert_raises(ArgumentError) do
        P.check_trace(result.merge(memory:P.memory(device)),64,23,limit:4,restored:true)
      end
      assert_equal 'sampled VRAM headroom below reserve',error.message
    end
  end

  def test_trace_capture_resets_after_error
    assert_raises(RuntimeError) { P::Trace.capture { raise 'failed' } }
    value,events = P::Trace.capture { P::Trace.record(:test,1); 42 }
    assert_equal 42,value
    assert_equal [[:test,1]],events
  end
end

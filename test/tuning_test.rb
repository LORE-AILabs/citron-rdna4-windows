require 'minitest/autorun'
require_relative '../lib/citron/tuning'

class TuningTest < Minitest::Test
  def test_defaults
    t = Citron::Tuning.new
    assert_nil t.prefill_batch
    assert_equal 8,t.width
    assert_equal 0.35,t.confidence
    assert t.adaptive_for(true)
    refute t.adaptive_for(false)
  end

  def test_server_overrides
    t = Citron::Tuning.new(draft:'draft',prefill_batch:4096,dflash2_width:4,dflash2_confidence:0,dflash2_adaptive:false)
    assert_equal [4096,4,0],[t.prefill_batch,t.width,t.confidence]
    assert_equal 16384,Citron::Tuning.new(draft:'draft',prefill_batch:16384).prefill_batch
    refute t.adaptive_for(true)
    refute t.adaptive_for(false)
  end

  def test_explicit_microbatch
    t = Citron::Tuning.new(draft:'draft',prefill_batch:16384,env:{'CITRON_PREFILL_MICROBATCH'=>'4096'})
    assert_equal 16384,t.requested_prefill_batch
    assert_equal 4096,t.prefill_batch
    assert_equal 16384,Citron::Tuning.new(prefill_batch:16384,env:{}).prefill_batch
    %w[0 33 768 32768 invalid].each do |n|
      assert_raises(ArgumentError) { Citron::Tuning.new(prefill_batch:16384,env:{'CITRON_PREFILL_MICROBATCH'=>n}) }
    end
    assert_raises(ArgumentError) { Citron::Tuning.new(env:{'CITRON_PREFILL_MICROBATCH'=>'4096'}) }
    assert_raises(ArgumentError) { Citron::Tuning.new(draft:'draft',prefill_batch:16384,env:{'CITRON_PREFILL_MICROBATCH'=>'4'}) }
  end

  def test_invalid
    [{dflash2_width:4},{dflash2_adaptive:false},{dflash2_confidence:0}].each do |options|
      assert_raises(ArgumentError) { Citron::Tuning.new(**options) }
    end
    [0,33,4095,8193,1.5].each { |n| assert_raises(ArgumentError) { Citron::Tuning.new(prefill_batch:n) } }
    assert_raises(ArgumentError) { Citron::Tuning.new(draft:'draft',prefill_batch:4) }
    assert_raises(ArgumentError) { Citron::Tuning.new(draft:'draft',dflash2_width:3) }
    [-0.1,1.1,Float::NAN].each { |n| assert_raises(ArgumentError) { Citron::Tuning.new(draft:'draft',dflash2_confidence:n) } }
    assert_raises(ArgumentError) { Citron::Tuning.new(draft:'draft',dflash2_adaptive:true).adaptive_for(false) }
  end
end

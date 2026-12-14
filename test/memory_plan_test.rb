require 'minitest/autorun'
require_relative '../lib/citron/memory_plan'

class MemoryPlanTest < Minitest::Test
  Graph = Struct.new(:resident_arena_bytes,:resident_weight_bytes,:workspace_bytes)
  M = Citron::MemoryPlan::MIB

  def setup
    @plan = Citron::MemoryPlan.new([Graph.new(12000*M,11000*M,512*M),Graph.new(0,0,512*M),Graph.new(500*M,400*M,nil)],
                                  draft:800*M,host_selector:256*M)
  end

  def test_accounting
    assert_equal 12500*M,@plan.target
    assert_equal 11400*M,@plan.weights
    assert_equal 512*M,@plan.workspace
    assert_equal 13812*M,@plan.resident_bytes
    assert_equal 256*M,@plan.host_selector
    assert_match(/resident=13812.00/,@plan.report)
  end

  def test_budget
    assert_same @plan,@plan.check!({})
    assert_same @plan,@plan.check!({'CITRON_VRAM_BUDGET_MIB'=>'14324'})
    assert_raises(ArgumentError) { @plan.check!({'CITRON_VRAM_BUDGET_MIB'=>'14323'}) }
    assert_same @plan,@plan.check!({'CITRON_VRAM_BUDGET_MIB'=>'13812','CITRON_VRAM_RESERVE_MIB'=>'0'})
    assert_raises(ArgumentError) { @plan.check!({'CITRON_VRAM_BUDGET_MIB'=>'1','CITRON_VRAM_RESERVE_MIB'=>'2'}) }
    %w[-1 1.5 abc].each { |v| assert_raises(ArgumentError) { @plan.check!({'CITRON_VRAM_BUDGET_MIB'=>v}) } }
  end
end

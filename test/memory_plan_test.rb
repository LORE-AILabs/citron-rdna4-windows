require 'minitest/autorun'
require_relative '../lib/citron/memory_plan'

class MemoryPlanTest < Minitest::Test
  Graph = Struct.new(:resident_arena_bytes,:resident_weight_bytes,:workspace_bytes)
  M = Citron::MemoryPlan::MIB

  def setup
    @plan = Citron::MemoryPlan.new([Graph.new(12000*M,11000*M,512*M),Graph.new(0,0,512*M),Graph.new(500*M,400*M,nil)],
                                  draft:800*M,host_selector:256*M,env:{})
  end

  def test_accounting
    assert_equal 12500*M,@plan.target
    assert_equal 11400*M,@plan.weights
    assert_equal 512*M,@plan.workspace
    assert_equal 13812*M,@plan.resident_bytes
    assert_equal 256*M,@plan.host_selector
    assert_match(/resident=13812.00/,@plan.report)
  end

  def test_host_kv_accounting
    graph = Struct.new(:resident_arena_bytes,:resident_weight_bytes,:workspace_bytes,:allocated_kv_bytes,:host_kv_bytes)
    plan = Citron::MemoryPlan.new([graph.new(15000*M,13000*M,500*M,1800*M,1600*M)],draft:300*M,env:{})
    env = {'CITRON_KV_HOST_BACKING'=>'1','CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512','CITRON_KV_HOST_BUDGET_MIB'=>'1600'}
    assert_equal 14200*M,plan.resident_bytes
    assert_equal 1800*M,plan.kv_payload
    assert_equal 1600*M,plan.host_kv
    assert_same plan,plan.check!(env)
    assert_raises(ArgumentError) { plan.check!(env.merge('CITRON_KV_HOST_BUDGET_MIB'=>'1599')) }
    assert_raises(ArgumentError) { plan.check!({}) }
    assert_raises(ArgumentError) { @plan.check!(env) }
    assert_match(/host_kv=1600.00/,plan.report)
    assert_raises(ArgumentError) { Citron::MemoryPlan.new([graph.new(15000*M,13000*M,500*M,1800*M,1801*M)],env:{}) }
  end

  class SelectableGraph
    def resident_arena_bytes = 15500*M
    def resident_weight_bytes = 13000*M
    def workspace_bytes = 500*M
    def allocated_kv_bytes = 2000*M
    def eligible_host_kv_ranges(_env) = [[0,1000*M],[1200*M,1000*M]]
    def select_host_kv_ranges!(ranges) = (@ranges=ranges)
    def host_kv_bytes = @ranges.sum(&:last)
  end

  def test_minimum_policy_in_real_memory_plan
    env = {'CITRON_KV_HOST_BACKING'=>'1','CITRON_KV_HOST_POLICY'=>'minimum','CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512','CITRON_KV_HOST_BUDGET_MIB'=>'1000'}
    graph = SelectableGraph.new
    plan = Citron::MemoryPlan.new([graph],draft:300*M,env:env)
    assert_equal 764*M,plan.host_kv
    assert_equal 15536*M,plan.resident_bytes
    assert_same plan,plan.check!(env)
    assert_raises(ArgumentError) { Citron::MemoryPlan.new([SelectableGraph.new],draft:300*M,env:env.merge('CITRON_KV_HOST_BUDGET_MIB'=>'762')) }
  end

  def test_sparse_runtime_allowance_and_stricter_guard
    env = {'CITRON_KV_HOST_BACKING'=>'1','CITRON_KV_HOST_POLICY'=>'minimum','CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_GUARD_MIB'=>'768','CITRON_VRAM_RESERVE_MIB'=>'512','CITRON_KV_HOST_BUDGET_MIB'=>'2000'}
    plan = Citron::MemoryPlan.new([SelectableGraph.new],draft:300*M,env:env)
    assert_equal 1020*M,plan.host_kv
    assert_equal 15280*M,plan.resident_bytes
    assert_equal 256*M,plan.planning_overhead
    assert_match(/planning_overhead=256.00/,plan.report)
    assert_same plan,plan.check!(env)
    assert_raises(ArgumentError) { plan.check!(env.merge('CITRON_VRAM_BUDGET_MIB'=>'16303')) }
    assert_raises(ArgumentError) { Citron::MemoryPlan.new([SelectableGraph.new],env:env.merge('CITRON_VRAM_BUDGET_MIB'=>'1023')) }
    assert_equal 0,@plan.planning_overhead
    assert_equal 15792*M,Citron::MemoryPlan.payload_ceiling({'CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_RESERVE_MIB'=>'512'})
  end

  # Replay the exact failed 256K/4096 model payloads. The new planner
  # moves another 256 MiB (128 aligned pages), without touching weights.
  def test_ex06_recorded_256k_bind_failures
    env = {'CITRON_KV_HOST_BACKING'=>'1','CITRON_KV_HOST_POLICY'=>'minimum','CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512','CITRON_KV_HOST_BUDGET_MIB'=>'4096'}
    graph_class = Struct.new(:resident_arena_bytes,:resident_weight_bytes,:workspace_bytes) do
      def allocated_kv_bytes = 2880*1024**2
      def eligible_host_kv_ranges(_env) = [[0,2800*1024**2]]
      def select_host_kv_ranges!(ranges) = (@ranges=ranges)
      def host_kv_bytes = @ranges.sum(&:last)
    end
    [[17116928756,564345856,0,1328,426916224,861036544],
     [17342282048,597900288,313243712,1872,313243712,723148800]].each do |target,workspace,draft,spill,allocation,available|
      plan=Citron::MemoryPlan.new([graph_class.new(target,14022996480,workspace)],draft:draft,env:env)
      assert_equal spill*M,plan.host_kv
      assert_operator plan.resident_bytes,:<=,15536*M
      assert_same plan,plan.check!(env)
      assert_operator allocation,:>,available-512*M
      # Counterfactual check against recorded heap state, not GPU execution.
      assert_operator allocation,:<=,available+256*M-512*M
    end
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

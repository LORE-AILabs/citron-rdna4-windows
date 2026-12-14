require_relative 'sparse_kv'

module Citron
  # Steady-state payload estimate, not a measured heap allocation.
  class MemoryPlan
    MIB = 1024**2
    # Measured EX06 bind failures exceeded the payload estimate by 98–122 MiB.
    # Keep a separate conservative allowance; never subtract it from the runtime guard.
    SPARSE_BIND_OVERHEAD_MIB = 256
    attr_reader :target, :weights, :workspace, :draft, :host_selector, :host_kv, :kv_payload, :planning_overhead

    def initialize(graphs, draft: 0, host_selector: 0, env: ENV)
      @target = graphs.sum(&:resident_arena_bytes)
      @weights = graphs.sum(&:resident_weight_bytes)
      @workspace = graphs.map { |g| g.workspace_bytes.to_i }.max || 0
      @draft, @host_selector = draft, host_selector
      @planning_overhead = self.class.planning_overhead(env)
      if SparseKV.enabled?(env) && SparseKV.policy(env) == 'minimum'
        host_budget = SparseKV.budget!(env)
        ceiling = self.class.payload_ceiling(env)
        eligible = graphs.map { |g| g.eligible_host_kv_ranges(env) }
        selected = SparseKV.minimum_ranges(eligible, [target+workspace+draft-ceiling,0].max,host_budget)
        graphs.zip(selected).each { |g,ranges| g.select_host_kv_ranges!(ranges) }
      end
      @host_kv = graphs.sum { |g| g.respond_to?(:host_kv_bytes) ? g.host_kv_bytes : 0 }
      @kv_payload = graphs.sum { |g| g.respond_to?(:allocated_kv_bytes) ? g.allocated_kv_bytes : 0 }
      raise ArgumentError, 'invalid host K/V accounting' unless host_kv.between?(0,[target,kv_payload].min)
    end

    def resident_bytes = target - host_kv + workspace + draft

    def self.mib(env, key, default = nil)
      value = env.fetch(key, default)
      return nil if value.nil?
      text = value.to_s
      raise ArgumentError, "#{key} must be a nonnegative integer in MiB" unless /\A[0-9]+\z/.match?(text)
      Integer(text,10) * MIB
    end

    def self.planning_overhead(env)
      SparseKV.enabled?(env) ? SPARSE_BIND_OVERHEAD_MIB * MIB : 0
    end

    def self.effective_reserve(env)
      reserve = mib(env,'CITRON_VRAM_RESERVE_MIB',512)
      # Sparse allocation must meet the stricter of the two existing guards.
      SparseKV.enabled?(env) ? [reserve,mib(env,'CITRON_VRAM_GUARD_MIB',512)].max : reserve
    end

    def self.payload_ceiling(env)
      budget = mib(env,'CITRON_VRAM_BUDGET_MIB')
      return nil unless budget
      ceiling = budget-effective_reserve(env)-planning_overhead(env)
      raise ArgumentError, 'VRAM reserve and planning overhead exceed budget' if ceiling < 0
      ceiling
    end

    def check!(env = ENV)
      host_budget = SparseKV.budget!(env)
      if SparseKV.enabled?(env) && host_kv.zero?
        raise ArgumentError, 'host K/V requested but no eligible aligned K/V pages exist'
      end
      raise ArgumentError, 'planned host K/V exceeds explicit host K/V budget' if host_kv > host_budget
      ceiling = self.class.payload_ceiling(env)
      if ceiling && resident_bytes > ceiling
        raise ArgumentError, "planned resident payload %.1f MiB exceeds budget payload ceiling %.1f MiB (after reserve and planning overhead); reduce prefill batch explicitly or evaluate experimental host K/V backing; do not silently reduce context" %
          [resident_bytes.to_f/MIB,ceiling.to_f/MIB]
      end
      self
    end

    def report
      'citron memory plan MiB: target=%.2f (weights=%.2f) workspace=%.2f draft=%.2f resident=%.2f host_selector=%.2f kv_payload=%.2f host_kv=%.2f planning_overhead=%.2f; payload estimate only; runtime guard remains authoritative; excludes host PLE page cache' %
        [target,weights,workspace,draft,resident_bytes,host_selector,kv_payload,host_kv,planning_overhead].map { |n| n.to_f/MIB }
    end
  end
end

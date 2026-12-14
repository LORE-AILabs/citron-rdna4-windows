module Citron
  # Steady-state payload estimate, not a measured heap allocation.
  class MemoryPlan
    MIB = 1024**2
    attr_reader :target, :weights, :workspace, :draft, :host_selector

    def initialize(graphs, draft: 0, host_selector: 0)
      @target = graphs.sum(&:resident_arena_bytes)
      @weights = graphs.sum(&:resident_weight_bytes)
      @workspace = graphs.map { |g| g.workspace_bytes.to_i }.max || 0
      @draft, @host_selector = draft, host_selector
    end

    def resident_bytes = target + workspace + draft

    def self.mib(env, key, default = nil)
      value = env.fetch(key, default)
      return nil if value.nil?
      text = value.to_s
      raise ArgumentError, "#{key} must be a nonnegative integer in MiB" unless /\A[0-9]+\z/.match?(text)
      Integer(text,10) * MIB
    end

    def check!(env = ENV)
      budget = self.class.mib(env,'CITRON_VRAM_BUDGET_MIB')
      reserve = self.class.mib(env,'CITRON_VRAM_RESERVE_MIB',512)
      if budget && (reserve > budget || resident_bytes > budget-reserve)
        raise ArgumentError, "planned resident payload %.1f MiB exceeds budget %.1f MiB minus reserve %.1f MiB; reduce context or prefill batch explicitly" %
          [resident_bytes.to_f/MIB,budget.to_f/MIB,reserve.to_f/MIB]
      end
      self
    end

    def report
      'citron memory plan MiB: target=%.2f (weights=%.2f) workspace=%.2f draft=%.2f resident=%.2f host_selector=%.2f; excludes upload staging, driver overhead and host PLE page cache' %
        [target,weights,workspace,draft,resident_bytes,host_selector].map { |n| n.to_f/MIB }
    end
  end
end

module Citron
  # Opt-in, static host backing of whole aligned K/V pages. The logical
  # addresses and quantized payload are unchanged; this is not a hot-page cache.
  module SparseKV
    ALIGNMENT = 2 * 1024**2
    MIB = 1024**2
    def self.enabled?(env = ENV)
      value = env.fetch('CITRON_KV_HOST_BACKING', '0')
      raise ArgumentError, 'CITRON_KV_HOST_BACKING must be 0 or 1' unless %w[0 1].include?(value)
      value == '1'
    end

    def self.budget!(env = ENV)
      return 0 unless enabled?(env)
      unless env['CITRON_HOST_STAGING'] == '1' && %w[CITRON_VRAM_BUDGET_MIB CITRON_VRAM_GUARD_MIB CITRON_VRAM_RESERVE_MIB CITRON_KV_HOST_BUDGET_MIB].all? { |k| /\A[0-9]+\z/.match?(env[k].to_s) } &&
             env['CITRON_VRAM_BUDGET_MIB'].to_i > 0 && env['CITRON_VRAM_GUARD_MIB'].to_i >= 512 && env['CITRON_VRAM_RESERVE_MIB'].to_i >= 512 && env['CITRON_KV_HOST_BUDGET_MIB'].to_i > 0
        raise ArgumentError, 'host K/V backing requires host staging=1, explicit VRAM and host K/V budgets, and both VRAM guards >=512 MiB'
      end
      env['CITRON_KV_HOST_BUDGET_MIB'].to_i * MIB
    end

    def self.policy(env = ENV)
      value = env.fetch('CITRON_KV_HOST_POLICY', 'all')
      raise ArgumentError, 'CITRON_KV_HOST_POLICY must be all or minimum' unless %w[all minimum].include?(value)
      value
    end

    # Select the smallest aligned spill across all eligible ranges, spreading
    # pages fairly across K/V tensors and retaining their high-position tails.
    # No migration: this is a static capacity policy, not a dynamic hot cache.
    def self.minimum_ranges(groups, bytes, host_budget)
      raise ArgumentError, 'invalid host K/V budget' unless bytes.is_a?(Integer) && bytes >= 0 && host_budget.is_a?(Integer) && host_budget >= 0
      entries = groups.each_with_index.flat_map do |ranges, group|
        ranges.map do |offset, length|
          raise ArgumentError, 'invalid aligned K/V range' unless offset.is_a?(Integer) && offset >= 0 && length.is_a?(Integer) && length > 0 && (offset % ALIGNMENT).zero? && (length % ALIGNMENT).zero?
          [group, offset, length / ALIGNMENT]
        end
      end
      pages = [(bytes + ALIGNMENT - 1) / ALIGNMENT, 1].max
      raise ArgumentError, 'minimum host K/V exceeds explicit host K/V budget' if pages * ALIGNMENT > host_budget
      raise ArgumentError, 'insufficient eligible K/V pages for requested VRAM budget' if pages > entries.sum(&:last)
      lo, hi = 0, entries.map(&:last).max || 0
      while lo < hi
        mid = (lo + hi + 1) / 2
        if entries.sum { |_,_,n| [mid,n].min } <= pages
          lo = mid
        else
          hi = mid - 1
        end
      end
      extra = pages - entries.sum { |_,_,n| [lo,n].min }
      result = Array.new(groups.size) { [] }
      entries.each do |group,offset,n|
        count = [lo,n].min
        if extra > 0 && count < n
          count += 1
          extra -= 1
        end
        result[group] << [offset,count*ALIGNMENT] if count > 0
      end
      result
    end

    def self.ranges(layout, capacity, arena_bytes, env: ENV)
      return [] unless enabled?(env)
      budget!(env)
      raise ArgumentError, 'invalid K/V capacity or arena' unless capacity.is_a?(Integer) && capacity.positive? && arena_bytes.is_a?(Integer) && arena_bytes.positive?
      # Only ratio-1 K/V rows; keep the complete pooled indexer (ratio 4) local.
      ranges = layout.filter_map do |offset,stride,ratio|
        next unless ratio == 1
        raise ArgumentError, 'invalid K/V layout' unless offset.is_a?(Integer) && offset >= 0 && stride.is_a?(Integer) && stride.positive?
        first = offset * 4
        last = first + capacity * stride * 4
        raise RangeError, 'K/V layout exceeds arena' if last > arena_bytes
        lo = (first + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT
        hi = last / ALIGNMENT * ALIGNMENT
        [lo,hi-lo] if hi > lo
      end.sort
      raise ArgumentError, 'overlapping host K/V ranges' if ranges.each_cons(2).any? { |a,b| a[0]+a[1] > b[0] }
      ranges
    end
  end
end

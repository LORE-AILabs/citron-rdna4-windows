require_relative 'sparse_kv'

module Citron
  # Public beta CLI contract. Internal diagnostic APIs remain unchanged.
  module ReleasePolicy
    VERSION = File.read(File.expand_path('../../VERSION', __dir__)).strip.freeze
    DEFAULT_CONTEXT = 32_768
    MAX_CONTEXT = 65_536
    LOOPBACK = %w[127.0.0.1 ::1 localhost].freeze
    SAFE_ENV = {
      'CITRON_RDNA4_PREFILL_DELTA'=>'default',
      'CITRON_RDNA4_PREFILL_BACKBONE'=>'128',
      'CITRON_RDNA4_PREFILL_ROUTED'=>'64',
      'CITRON_RDNA4_PREFILL_OPERANDS'=>'default',
      'CITRON_RDNA4_PREFILL_GRID'=>'default',
      'CITRON_PREFILL_SHORT_TAILS'=>'0',
      'CITRON_PREFILL_REUSABLE_TAILS'=>'0'
    }.freeze
    EXPERIMENTAL_ENV = %w[CITRON_PREFILL_MICROBATCH CITRON_PREFILL_CHECKPOINT_TOKENS CITRON_SPLIT_FFN
      CITRON_KV_HOST_BACKING CITRON_KV_HOST_POLICY CITRON_KV_HOST_BUDGET_MIB CITRON_REPLAY CITRON_RDNA4_DELTA_PARITY CITRON_ATTN_SPLIT CITRON_JOIN_ALL CITRON_PROFILE_GATE_REPLAY].freeze

    def self.configure!(context:, batch:, draft:, looped:, langfix:, experimental:, host:, allow_remote:, env: ENV)
      raise ArgumentError, 'Remote HTTP is unauthenticated; use --allow-remote only behind a trusted authenticated proxy' if host && !LOOPBACK.include?(host) && !allow_remote
      if experimental
        if SparseKV.enabled?(env)
          raise ArgumentError, 'host K/V backing does not support loop adapters' if looped
          SparseKV.budget!(env)
          SparseKV.policy(env)
        end
        return batch
      end
      raise ArgumentError, 'Beta supports at most 65536 total tokens; use --experimental for larger contexts' unless context.between?(1,MAX_CONTEXT)
      raise ArgumentError, 'DFlash2, loop adapters and LangFix require --experimental in this beta' if draft || looped || langfix
      expected = context <= 16_384 ? 32 : 4096
      raise ArgumentError, "Beta prefill batch must be #{expected} for this context; use --experimental for other widths" if batch && batch != expected
      SAFE_ENV.each do |key,value|
        raise ArgumentError, "#{key} requires --experimental for nonbaseline values" if env.key?(key) && env[key] != value
      end
      EXPERIMENTAL_ENV.each do |key|
        raise ArgumentError, "#{key} requires --experimental" if env.key?(key)
      end
      raise ArgumentError, 'Beta requires CITRON_HOST_STAGING=1' if env.key?('CITRON_HOST_STAGING') && env['CITRON_HOST_STAGING'] != '1'
      # Windows fork: the WDDM budget already accounts for other processes,
      # and on a display-driving 16 GiB card a 512 MiB reserve refused 16K
      # by 136 MiB. Allow an explicit 256 there. Every other ordinary check
      # above still applies, and the default stays 512 on every platform.
      guard_floor = RUBY_PLATFORM =~ /mingw|mswin/ ? 256 : 512
      %w[CITRON_VRAM_GUARD_MIB CITRON_VRAM_RESERVE_MIB].each do |key|
        value = env.fetch(key,'512')
        raise ArgumentError, "#{key} must be an integer >=#{guard_floor} for beta" unless /\A[0-9]+\z/.match?(value) && value.to_i >= guard_floor
      end
      env['CITRON_HOST_STAGING'] ||= '1'
      env['CITRON_VRAM_GUARD_MIB'] ||= '512'
      env['CITRON_VRAM_RESERVE_MIB'] ||= '512'
      batch || expected
    end
  end
end

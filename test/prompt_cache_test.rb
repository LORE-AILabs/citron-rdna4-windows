require 'minitest/autorun'
require_relative '../lib/citron/prompt_cache'

class PromptCacheTest < Minitest::Test
  # Model the distinction between position-indexed attention rows and recurrent
  # state, which can rewind only to a saved boundary.
  class Target
    attr_reader :tokens, :prefill_calls
    def initialize
      @tokens, @rows = [], []
      @prefill_calls = []
    end
    def position = @tokens.size
    def state_bytes = 16
    def kv_bytes(n) = 8*n
    def snapshot = position
    def rewind(n,state)
      raise 'wrong checkpoint' unless (state || 0) == n
      @tokens.slice!(n..)
      raise 'wrong attention rows' unless @rows.first(n) == @tokens
    end
    def prefill(ids)
      @prefill_calls << ids.size
      n = position
      @rows[n,ids.size] = ids
      @tokens.concat(ids)
      yield n,ids.size
    end
    def transfer_kv(n, data=nil)
      if data
        @rows = data.first(n)
      else
        @rows.first(n)
      end
    end
  end

  def setup
    @sampling = Citron::Sampling.new
  end

  def with_cache(sessions: 4, ram_mib: 8192)
    cache = Citron::PromptCache.new(nil,nil,32768,sessions:sessions,ram_mib:ram_mib)
    open = ->(*, **, &ready) { ready.call(Target.new) }
    Citron::Qwen4Verifier.stub(:open, open) { yield cache }
  ensure
    cache.close
  end

  def warm(cache, ids, key=nil, reuse:true)
    cache.generate(ids,0,sampling:@sampling,seed:1,reuse:reuse,key:key)
    cache.cached_tokens
  end

  def test_explicit_prefill_batch_reaches_graph
    tuning = Citron::Tuning.new(prefill_batch:4096)
    cache = Citron::PromptCache.new(nil,nil,32768,tuning:tuning)
    open = ->(*, **options, &ready) do
      assert_equal 4096,options.fetch(:batch)
      ready.call(Target.new)
    end
    Citron::Qwen4Verifier.stub(:open,open) { assert_equal 0,warm(cache,[1,2,3]) }
  ensure
    cache&.close
  end

  def test_ordinary_graph_schedule_does_not_depend_on_first_prompt_length
    [32,4096].each do |batch|
      [3,24].each do |length|
        cache = Citron::PromptCache.new(nil,nil,32768,tuning:Citron::Tuning.new(prefill_batch:batch))
        open = ->(*, **options, &ready) do
          assert_nil options.fetch(:prompt_tokens), "batch #{batch}, first length #{length}"
          ready.call(Target.new)
        end
        Citron::Qwen4Verifier.stub(:open,open) { warm(cache,Array.new(length,1),reuse:false) }
        cache.close
      end
    end
  end

  def test_explicit_microbatch_preserves_logical_checkpoint_span
    previous = ENV.delete('CITRON_PREFILL_CHECKPOINT_TOKENS')
    tuning = Citron::Tuning.new(prefill_batch:16384,env:{'CITRON_PREFILL_MICROBATCH'=>'4096'})
    cache = Citron::PromptCache.new(nil,nil,32768,tuning:tuning)
    target = Target.new
    open = ->(*, **options, &ready) do
      assert_equal 4096,options.fetch(:batch)
      ready.call(target)
    end
    Citron::Qwen4Verifier.stub(:open,open) do
      assert_equal 0,warm(cache,(0...20661).to_a)
      assert_equal [16384,4276],target.prefill_calls
      assert_equal 20660,target.position
    end
  ensure
    ENV['CITRON_PREFILL_CHECKPOINT_TOKENS'] = previous
    cache&.close
  end

  def test_native_16k_batch_with_final_only_checkpoint
    previous = ENV['CITRON_PREFILL_CHECKPOINT_TOKENS']
    ENV['CITRON_PREFILL_CHECKPOINT_TOKENS'] = '0'
    tuning = Citron::Tuning.new(prefill_batch:16384)
    cache = Citron::PromptCache.new(nil,nil,32768,tuning:tuning)
    target = Target.new
    open = ->(*, **options, &ready) do
      assert_equal 16384,options.fetch(:batch)
      assert_nil options.fetch(:prompt_tokens)
      ready.call(target)
    end
    Citron::Qwen4Verifier.stub(:open,open) do
      ids = (0...20661).to_a
      assert_equal 0,warm(cache,ids)
      assert_equal [20660],target.prefill_calls
      assert_equal 20660,warm(cache,ids+[99])
      edit = ids.dup
      edit[12000] = -1
      assert_equal 0,warm(cache,edit)
      assert_equal edit.first(edit.size-1),target.tokens
    end
  ensure
    ENV['CITRON_PREFILL_CHECKPOINT_TOKENS'] = previous
    cache&.close
  end

  def test_four_sessions_restore_exact_rows_and_evict_the_least_recently_used
    with_cache do |cache|
      %w[A B C D].each { |k| assert_equal 0,warm(cache,[1,k,3],k) }
      assert_equal 2,warm(cache,[1,'A',9],'A')
      assert_equal 0,warm(cache,[1,'E',3],'E')
      assert_equal 2,warm(cache,[1,'C',3],'C')
      assert_equal 0,warm(cache,[1,'B',3],'B')
    end
  end

  def test_branch_uses_valid_checkpoint_and_discards_abandoned_suffix
    with_cache do |cache|
      ids = (0...17000).to_a
      assert_equal 0,warm(cache,ids)
      edit = ids.dup
      edit[12000] = -1
      assert_equal 8192,warm(cache,edit)
      assert_equal edit.size-1,warm(cache,edit)
      assert_equal 0,warm(cache,edit,reuse:false)
    end
  end

  def test_zero_host_budget_retains_only_live_state
    with_cache(ram_mib:0) do |cache|
      assert_equal 0,warm(cache,[1,2,3],'A')
      assert_equal 2,warm(cache,[1,2,3,4],'A')
      assert_equal 0,warm(cache,[1,2,3],'B')
      assert_equal 0,warm(cache,[1,2,3],'A')
    end
  end

  def test_parked_sessions_share_one_host_budget
    with_cache(ram_mib:1) do |cache|
      ids = Array.new(27000,7)
      %w[A B C D].each { |key| assert_equal 0,warm(cache,ids,key) }
      assert_equal ids.size-1,warm(cache,ids,'C')
      assert_equal 0,warm(cache,ids,'A')
    end
  end

  def test_automatic_restore_and_model_graph_change
    with_cache do |cache|
      assert_equal 0,warm(cache,[1,2,3,4])
      assert_equal 0,warm(cache,[5,6,7,8])
      assert_equal 3,warm(cache,[1,2,3,9])
      @sampling = Citron::Sampling.new(temperature:0.5,top_k:4)
      assert_equal 3,warm(cache,[1,2,3,4])
    end
  end
end

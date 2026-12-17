require 'minitest/autorun'
require_relative '../lib/citron/prompt_cache'
require_relative '../diagnostics/check-prefix-cache-parity'

class PromptCacheTest < Minitest::Test
  # Model the distinction between position-indexed attention rows and recurrent
  # state, which can rewind only to a saved boundary. Dispatch widths mirror
  # PrefillPolicy so a graph recorded from one prompt length is exercised by
  # later requests on the same cache.
  class Target
    attr_reader :tokens, :prefill_calls, :dispatch_widths, :tails, :step_inputs, :lineage, :rewinds, :transfers
    def initialize(batch: 32, prompt_tokens: nil, ordinary: true)
      @tokens, @rows = [], []
      @prefill_calls = []
      @dispatch_widths = Hash.new(0)
      @step_inputs = []
      @lineage, @rewinds, @transfers = [], [], []
      @batch = batch
      @tails = if ordinary
                 Citron::PrefillPolicy.tail_modes(batch,prompt_tokens)
               else
                 Citron::PrefillPolicy.tail_modes(batch,prompt_tokens,committed_short:true)
               end
    end
    def position = @tokens.size
    def state_bytes = 16
    def kv_bytes(n) = 8*n
    def snapshot = [position, @lineage.dup]
    def rewind(n,state)
      saved_position, saved_lineage = state || [0, []]
      raise 'wrong checkpoint' unless saved_position == n && saved_lineage.sum { |_,width| width } == n
      @lineage = saved_lineage.dup
      @rewinds << n
      @tokens.slice!(n..)
      @rows.slice!(n..)
      raise 'wrong attention rows' unless @rows.first(n) == @tokens
    end
    def prefill(ids)
      @prefill_calls << ids.size
      base = position
      Citron::PrefillPolicy.each_batch(ids.size,@batch,@tails) do |offset,width,_mode|
        @dispatch_widths[width] += 1
        @lineage << [base+offset,width]
        yield base+offset,width
      end
      @rows[base,ids.size] = ids
      @tokens.concat(ids)
    end
    def step(id)
      @step_inputs << id
      n = position
      @rows[n] = id
      @tokens << id
      @lineage << [n,1]
      next_id = 100 + (((id+1)*131 + n*17 + @tokens.first(4).sum*7) % 800)
      [next_id,1.0].pack('L<e')
    end
    def transfer_kv(n, data=nil)
      @transfers << [data ? :restore : :park,n]
      if data
        @rows = data.first(n)
      else
        @rows.first(n)
      end
    end
    def draft_buffers = Array.new(6) { Object.new }
    def accumulate_prefill_times(_sums) = nil
    def clear_dispatch_widths = @dispatch_widths.clear
  end

  # Simulates a device allocation failure mid-request: the first dispatch
  # succeeds, any later one raises like an exhausted GPU arena.
  class FailingTarget < Target
    def prefill(ids)
      raise 'simulated allocation failure' if prefill_calls.any?
      super
    end
  end

  class FakeDraftGraph
    attr_reader :taps, :device_arena_bytes, :host_selector_bytes
    def initialize
      @taps = [4,8,12,16,20]
      @device_arena_bytes = 4096
      @host_selector_bytes = 2048
    end
    def run(buffers:, lifetime:)
      raise 'expected shared draft buffers' unless buffers.size == 6
      yield FakeDrafter.new
    end
  end

  class FakeDrafter
    def initialize = @state = []
    def state_bytes = 16
    def snapshot = @state.dup
    def rewind(state) = @state = state ? state.dup : []
    def inject(pos,n,data=nil,source_row:0,defer:false)
      @state << [pos,n,source_row,defer]
    end
    def flush_injection = nil
  end

  def setup
    @sampling = Citron::Sampling.new
  end

  def greedy
    Citron::Sampling.new(reasoning: 'off',temperature: 0,presence_penalty: 0,repetition_penalty: 1)
  end

  def with_cache(sessions: 4, ram_mib: 8192)
    cache = Citron::PromptCache.new(nil,nil,32768,sessions:sessions,ram_mib:ram_mib)
    open = ->(*, **options, &ready) { ready.call(Target.new(batch:options.fetch(:batch),prompt_tokens:options[:prompt_tokens])) }
    Citron::Qwen4Verifier.stub(:open, open) { yield cache }
  ensure
    cache&.close
  end

  def warm(cache, ids, key=nil, reuse:true)
    cache.generate(ids,0,sampling:@sampling,seed:1,reuse:reuse,key:key)
    cache.cached_tokens
  end

  def open_recorder(opens, targets)
    lambda do |*_args, **options, &ready|
      opens << options
      target = Target.new(batch: options.fetch(:batch),prompt_tokens: options[:prompt_tokens],
                          ordinary: options.fetch(:ordinary,true))
      targets << target
      ready.call(target)
    end
  end

  def related_prompts(first_length, second_length)
    base = Array.new([first_length,second_length].max) { |i| ((i*11+3) % 29)+1 }
    [base.first(first_length),base.first(second_length)]
  end

  def generate(cache, ids, limit, sampling, reuse:, key: 'session')
    emitted = []
    cache.generate(ids,limit,sampling:sampling,seed:1,reuse:reuse,key:key) { |id| emitted << id }
    emitted
  end

  def verify_same_cache(first_ids, second_ids, batch, draft:)
    sampling = greedy
    @reuse_cases.each do |reuse|
      fresh_cache = fresh_target = fresh_opens = fresh_emitted = nil
      same_cache = same_target = same_opens = same_emitted = nil
      common = if draft
                 lambda do |&work|
                   Citron::DraftGraph.stub(:new, ->(*, **) { FakeDraftGraph.new }) do
                     Citron::DFlash2.stub(:decode, lambda { |target, _drafter, _vocab, anchor, limit, _capacity, _width,
                                                        sample, rng, _draft_rng, _confidence, _adaptive, &emit|
                       token = anchor
                       count = 0
                       while count < limit
                         emit.call(token)
                         count += 1
                         break if count >= limit
                         token = sample.sample(target.step(token),rng)
                       end
                       [0,count,0,0,{}]
                     }) { work.call }
                   end
                 end
               else
                 ->(&work) { work.call }
               end
      Citron::Vocab.stub(:eog?, ->(*_) { false }) do
        common.call do
          fresh_opens, fresh_targets = [], []
          fresh_cache = Citron::PromptCache.new(nil,nil,32768,
            **{draft: draft,tuning: Citron::Tuning.new(draft: draft,prefill_batch: batch)}.compact,
            sessions: 4,ram_mib: 8192)
          fresh_open = open_recorder(fresh_opens,fresh_targets)
          fresh_emitted = Citron::Qwen4Verifier.stub(:open,fresh_open) do
            generate(fresh_cache,second_ids,2,sampling,reuse: reuse)
          end
          fresh_target = fresh_targets.fetch(0)

          same_opens, same_targets = [], []
          same_cache = Citron::PromptCache.new(nil,nil,32768,
            **{draft: draft,tuning: Citron::Tuning.new(draft: draft,prefill_batch: batch)}.compact,
            sessions: 4,ram_mib: 8192)
          same_open = open_recorder(same_opens,same_targets)
          same_emitted = Citron::Qwen4Verifier.stub(:open,same_open) do
            generate(same_cache,first_ids,2,sampling,reuse: true)
            same_target = same_targets.fetch(0)
            same_target.clear_dispatch_widths
            generate(same_cache,second_ids,2,sampling,reuse: reuse)
          end
          same_target = same_targets.fetch(0)

          assert_equal 1, fresh_opens.size, "fresh graph count (#{first_ids.size}->#{second_ids.size}, bi=#{batch}, draft=#{!!draft})"
          assert_equal 1, same_opens.size, "same-cache graph count (#{first_ids.size}->#{second_ids.size}, bi=#{batch}, draft=#{!!draft})"
          assert_nil fresh_opens.first.fetch(:prompt_tokens)
          assert_nil same_opens.first.fetch(:prompt_tokens)
          assert_equal fresh_opens.first.fetch(:batch), same_opens.first.fetch(:batch)
          assert_equal fresh_opens.first.fetch(:ordinary,true), same_opens.first.fetch(:ordinary,true)
          assert_equal !!draft, !same_opens.first.fetch(:ordinary,true)
          assert_equal fresh_target.tails, same_target.tails
          assert_equal fresh_emitted, same_emitted, "generated tokens (#{first_ids.size}->#{second_ids.size}, reuse=#{reuse}, draft=#{!!draft})"
          assert_equal fresh_target.tokens, same_target.tokens
          assert_equal fresh_target.position, same_target.position
          if reuse
            allowed = [batch] + fresh_target.tails.map(&:first) + [1]
            assert_empty same_target.dispatch_widths.keys - allowed
            prefilled = same_target.dispatch_widths.sum { |width,count| width*count }
            assert_equal second_ids.size-1-same_cache.cached_tokens, prefilled
            assert_operator same_cache.cached_tokens, :>=, 0
          else
            assert_equal 0, same_cache.cached_tokens
            assert_equal fresh_target.dispatch_widths, same_target.dispatch_widths,
              "dispatch widths (#{first_ids.size}->#{second_ids.size}, batch=#{batch}, draft=#{!!draft})"
            assert_equal second_ids.size-1, same_target.dispatch_widths.sum { |width,count| width*count }
          end
          if draft
            assert_equal [4,8,12,16,20], same_opens.first.fetch(:taps)
            assert_equal 4096, same_opens.first.fetch(:draft_arena_bytes)
            assert_equal 2048, same_opens.first.fetch(:draft_host_bytes)
            assert_equal false, same_opens.first.fetch(:ordinary)
          end
        end
      end
    ensure
      fresh_cache&.close
      same_cache&.close
    end
  end

  def test_same_cache_ordinary_graph_reuse_matches_fresh_schedules_and_tokens
    @reuse_cases = [true,false]
    [[3,4097,4096],[4097,3,4096],[3,33,32],[33,3,32],[24,22088,4096]].each do |first_length,second_length,batch|
      first_ids, second_ids = related_prompts(first_length,second_length)
      verify_same_cache(first_ids,second_ids,batch,draft: nil)
    end
  end

  def test_same_cache_dflash_graph_reuse_matches_fresh_schedules_and_tokens
    @reuse_cases = [true,false]
    [[3,4097,4096],[4097,3,4096],[3,33,32],[33,3,32],[24,22088,4096]].each do |first_length,second_length,batch|
      first_ids, second_ids = related_prompts(first_length,second_length)
      verify_same_cache(first_ids,second_ids,batch,draft: '/fixture/dflash.gguf')
    end
  end

  def with_schedule_cache(batch, ram_mib: 8192, sessions: 4)
    old = ENV.to_h.select { |k,_| %w[CITRON_PREFILL_REUSABLE_TAILS CITRON_PREFILL_SHORT_TAILS CITRON_PREFILL_CHECKPOINT_TOKENS].include?(k) }
    keys = %w[CITRON_PREFILL_REUSABLE_TAILS CITRON_PREFILL_SHORT_TAILS CITRON_PREFILL_CHECKPOINT_TOKENS]
    keys.each { |k| ENV.delete(k) }
    cache = Citron::PromptCache.new(nil,nil,32768,tuning:Citron::Tuning.new(prefill_batch:batch,env:{}),
                                    sessions:sessions,ram_mib:ram_mib)
    opens, targets = [], []
    Citron::Qwen4Verifier.stub(:open,open_recorder(opens,targets)) do
      yield cache, -> { targets.last }
      assert_equal 1, opens.size
    end
  ensure
    cache&.close
    keys&.each { |k| ENV.delete(k) }
    ENV.update(old) if old
  end

  def widths(target)
    target.lineage.map(&:last)
  end

  def test_live_and_parked_counterexample_records_order_not_just_histogram
    [32,4096].each do |batch|
      with_schedule_cache(batch) do |cache,target|
        ids = (1..65).to_a
        assert_equal 0,warm(cache,ids,'cold',reuse:false)
        assert_equal [32,32],widths(target.call)
        assert_equal 0,warm(cache,ids.first(24),'live',reuse:false)
        assert_equal [1]*23,widths(target.call)
        assert_equal 23,warm(cache,ids,'live')
        assert_equal [1]*23+[32]+[1]*9,widths(target.call)
        assert_equal 0,warm(cache,ids.first(24),'parked',reuse:false)
        assert_equal 0,warm(cache,[91,92,93],'other',reuse:false)
        assert_equal 23,warm(cache,ids,'parked')
        assert_includes target.call.transfers,[:restore,23]
        assert_equal [1]*23+[32]+[1]*9,widths(target.call)
        assert_equal ids[0...-1],target.call.tokens
      end
    end
  end

  def test_boundary_extensions_cover_scalar_medium_and_physical_widths
    [32,4096].each do |batch|
      with_schedule_cache(batch) do |cache,target|
        [31,32,33,511,512,513,4095,4096,4097,8191,8192,8193].each do |n|
          ids = (1..n+65).to_a
          assert_equal 0,warm(cache,ids.first(n+1),'A',reuse:false)
          prefix = target.call.lineage.dup
          assert_equal n,warm(cache,ids,'A')
          assert_equal prefix,target.call.lineage.first(prefix.size)
          assert_equal ids[0...-1],target.call.tokens
          assert_equal (0...ids.size-1).to_a,target.call.lineage.flat_map { |at,w| (at...at+w).to_a }
          # A cached result must not be used by a forced-cold request.
          assert_equal 0,warm(cache,ids,'A',reuse:false)
          assert_equal ids.size-1,widths(target.call).sum
        end
      end
    end
  end

  def test_parked_checkpoint_lineage_and_abandoned_suffix
    with_schedule_cache(4096) do |cache,target|
      ids = (1..8240).to_a
      assert_equal 0,warm(cache,ids,'A',reuse:false)
      assert_equal [4096,4096],widths(target.call).first(2)
      assert_equal 0,warm(cache,[91,92,93],'B',reuse:false)
      edit = ids.dup
      edit[8193] = -1
      assert_equal 8192,warm(cache,edit,'A')
      assert_includes target.call.transfers,[:restore,8192]
      assert_includes target.call.rewinds,8192
      assert_equal [4096,4096],widths(target.call).first(2)
      assert_equal edit[0...-1],target.call.tokens
      # Reverting the edit cannot reuse the abandoned final checkpoint.
      assert_equal 8192,warm(cache,ids,'A')
      assert_equal ids[0...-1],target.call.tokens
      edit = ids.dup
      edit[8191] = -2
      assert_equal 0,warm(cache,edit,'A')
      assert_equal edit[0...-1],target.call.tokens
    end
  end

  def test_disabled_host_budget_cannot_restore_parked_lineage
    with_schedule_cache(4096,ram_mib:0) do |cache,target|
      ids = (1..65).to_a
      assert_equal 0,warm(cache,ids.first(24),'A')
      assert_equal 23,warm(cache,ids,'A')
      assert_equal 0,warm(cache,[90,91,92],'B')
      assert_equal 0,warm(cache,ids,'A')
      assert_empty target.call.transfers
      assert_equal [32,32],widths(target.call)
    end
  end

  def test_dflash_preencode_parked_boundary_lineage_with_mock_drafter
    [32,4096].each do |batch|
      draft = '/fixture/dflash.gguf'
      cache = Citron::PromptCache.new(nil,nil,32768,draft:draft,
        tuning:Citron::Tuning.new(draft:draft,prefill_batch:batch,env:{}))
      opens, targets = [], []
      Citron::DraftGraph.stub(:new, ->(*, **) { FakeDraftGraph.new }) do
        Citron::Qwen4Verifier.stub(:open,open_recorder(opens,targets)) do
          [31,32,33,4095,4096,4097].each do |n|
            ids = (1..n+65).to_a
            assert_equal 0,warm(cache,ids.first(n+1),'A',reuse:false)
            prefix = targets.last.lineage.dup
            assert_equal 0,warm(cache,[91,92,93],'B',reuse:false)
            assert_equal n,warm(cache,ids,'A')
            assert_equal prefix,targets.last.lineage.first(prefix.size)
            assert_equal ids[0...-1],targets.last.tokens
            assert_equal ids.size-1,widths(targets.last).sum
          end
          assert_equal 1,opens.size
          assert_equal false,opens.first[:ordinary]
        end
      end
    ensure
      cache&.close
    end
  end

  def test_hardware_matrix_exercises_real_cache_control_flow_with_fake_gpu
    traced_target = Class.new(Target) { prepend PrefixCacheParity::Trace }
    [32,4096].each do |batch|
      cache = Citron::PromptCache.new(nil,nil,32768,tuning:Citron::Tuning.new(prefill_batch:batch),sessions:2,ram_mib:4096)
      open = ->(*, **options, &ready) { ready.call(traced_target.new(batch:options.fetch(:batch))) }
      records = []
      runner = lambda do |prompt,key,reuse,limit|
        tokens,trace = PrefixCacheParity::Trace.capture do
          generate(cache,prompt,limit,greedy,reuse:reuse,key:key)
        end
        {tokens:tokens,trace:trace,cached:cache.cached_tokens,finish:limit.zero? ? 'prefill' : 'length'}
      end
      Citron::Qwen4Verifier.stub(:open,open) do
        Citron::Vocab.stub(:eog?, ->(*_) { false }) do
          assert_equal 0,PrefixCacheParity.matrix([1,2,3,4,5],runner,->(**row) { records << row })
        end
      end
      comparisons = records.select { |r| r[:event]=='comparison' }
      assert_equal 33,comparisons.size
      assert comparisons.all? { |r| r[:parity] }
      records.clear
      smoke = PrefixCacheParity.plan(['--confirm-exclusive-gpu','--smoke'])
      Citron::Qwen4Verifier.stub(:open,open) do
        Citron::Vocab.stub(:eog?, ->(*_) { false }) do
          assert_equal 0,PrefixCacheParity.matrix([1,2,3,4,5],runner,->(**row) { records << row },
            extensions:smoke[:extensions],edits:smoke[:edits])
        end
      end
      comparisons = records.select { |r| r[:event]=='comparison' }
      assert_equal smoke[:expected_comparisons],comparisons.size
      assert comparisons.all? { |r| r[:parity] }
      assert_equal %w[extend-23-live extend-23-parked extend-4095-live extend-4095-parked
         extend-4097-live extend-4097-parked edit-8191-live edit-8191-parked
         edit-8193-live edit-8193-parked generated-extension],comparisons.map { |r| r[:case] }
    ensure
      cache&.close
    end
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
          ready.call(Target.new(batch: batch,prompt_tokens: options[:prompt_tokens]))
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

  def test_failed_dispatch_releases_graph_and_the_same_cache_rebuilds
    cache = Citron::PromptCache.new(nil,nil,32768,sessions:4,ram_mib:8192)
    opens = 0
    open = ->(*, **, &ready) do
      opens += 1
      ready.call(opens == 1 ? FailingTarget.new : Target.new)
    end
    Citron::Qwen4Verifier.stub(:open, open) do
      assert_equal 0,warm(cache,[1,2,3],'A')
      error = assert_raises(RuntimeError) { warm(cache,[1,2,3,4],'A') }
      assert_equal 'simulated allocation failure',error.message
      refute cache.graph_ready?
      assert_equal 0,cache.cached_tokens
      assert_nil cache.instance_variable_get(:@target)
      assert_nil cache.instance_variable_get(:@lifetime)
      assert_equal 0,warm(cache,[1,2,3,4],'A')
      assert_equal 2,opens
    end
  ensure
    cache&.close
  end

  def test_cleanup_failure_does_not_mask_the_original_error_or_leave_stale_state
    cache = Citron::PromptCache.new(nil,nil,32768,sessions:4,ram_mib:8192)
    open = ->(*, **options, &ready) do
      options.fetch(:lifetime).defer { raise 'cleanup failed' }
      ready.call(FailingTarget.new)
    end
    Citron::Qwen4Verifier.stub(:open, open) do
      assert_equal 0,warm(cache,[1,2,3],'A')
      error = assert_raises(RuntimeError) { warm(cache,[1,2,3,4],'A') }
      assert_equal 'simulated allocation failure',error.message
      refute cache.graph_ready?
      assert_equal 0,cache.cached_tokens
      assert_nil cache.instance_variable_get(:@target)
      assert_nil cache.instance_variable_get(:@lifetime)
      assert_equal 0,warm(cache,[1,2,3,4],'A')
      error = assert_raises(RuntimeError) { cache.close }
      assert_equal 'cleanup failed',error.message
      refute cache.graph_ready?
      assert_equal 0,cache.cached_tokens
    end
  ensure
    begin
      cache&.close
    rescue StandardError
      nil
    end
  end
end

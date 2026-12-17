require_relative 'generation'
require_relative 'prefill_policy'

module Citron
  # One resident sequence. The token history describes the KV actually written on
  # device, including any accepted draft tokens. Checkpoints only belong to this history.
  class PromptCache
    MAX_CHECKPOINTS = 32
    Parked = Struct.new(:key, :tokens, :kv, :target, :draft, :checkpoints, :bytes)
    attr_reader :cached_tokens

    # Observation only; never allocate or synchronize a GPU for a health poll.
    def graph_ready? = !@configuration.nil?

    def initialize(model, vocab, capacity, draft: nil, looped: nil, langfix: false, gpu_index: nil, sessions: 4, ram_mib: 8192, tuning: nil)
      @tuning = tuning || Tuning.new(draft: draft)
      @looped = Weights.loop_adapter(looped) if looped
      @langfix = langfix
      @session_limit, @budget = sessions, ram_mib*1024**2
      @parked = []
      @checkpoints = {}
      @model, @vocab, @capacity, @draft, @gpu_index = model, vocab, capacity, draft, gpu_index
    end

    def close
      @parked.clear
      release_graph
    end

    private def release_graph
      @configuration = nil
      @lifetime&.close
    ensure
      # A cleanup failure must not leave stale GPU handles, checkpoints or
      # session identity behind: the next request has to rebuild from scratch.
      @lifetime = @target = @drafter = nil
      @checkpoints = {}
      @cached_tokens = 0
      @key = nil
    end

    def generate(ids, limit, sampling:, seed:, reuse:, key: nil, timings: nil, &emit)
      stage = :bind
      sampling = sampling.for_generation(@vocab, ids)
      adaptive_enabled = @tuning.adaptive_for(sampling.greedy_throughout?)
      bind(sampling)
      stage = :select_session
      boundary = ids.size - 1
      position = select_session(key,ids,boundary,reuse)
      unless position == @target.position
        target_state, draft_state = @checkpoints[position]
        @target.rewind(position,target_state)
        @drafter&.rewind(draft_state)
        @checkpoints.delete_if { |n,_| n > position }
      end
      trim_parked(@session_limit-1, @checkpoints.size*state_bytes)
      @key = key
      @cached_tokens = @target.position
      fresh = ids.size - @cached_tokens - (limit.zero? ? 1 : 0)
      timings&.start_prompt(fresh, @cached_tokens)
      phases = ENV['CITRON_PROFILE_PREFILL_PHASES']=='1'
      clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC,:float_millisecond) }
      phase_ms = Hash.new(0.0)
      measure = lambda do |name,&work|
        unless phases
          next work.call
        end
        start = clock.call
        result = work.call
        phase_ms[name] += clock.call-start
        result
      end
      phase_start = clock.call if phases
      draft_rows = draft_dispatches = checkpoint_count = 0
      widths = Hash.new(0)
      stage = :prefill
      measure.call(:draft) { @drafter&.flush_injection }
      profile = Hash.new(0.0) if ENV['CITRON_PROFILE_PROMPT'] == 'full'
      profiled_tokens = 0
      # A disabled/insufficient checkpoint budget must not cause extra drafter work.
      span = state_bytes > @budget ? 0 : @checkpoint_span
      while @target.position < boundary
        pos = @target.position
        stop = PrefillPolicy.next_boundary(pos,boundary,span)
        if @drafter && stop-pos > PrefillPolicy::DRAFT_WINDOW
          measure.call(:draft) { @drafter.rewind(nil) }
        end
        measure.call(:target_including_callbacks) do
          @target.prefill(ids.slice(pos,stop-pos)) do |first,n|
            widths[n] += 1 if phases
            if profile && n == @batch
              measure.call(:gpu_profile) { @target.accumulate_prefill_times(profile) }
              profiled_tokens += n
            end
            next unless @drafter
            measure.call(:draft_callback) do
              PrefillPolicy.draft_chunks(first,n,stop).each do |at,count,source|
                @drafter.inject(at,count,source_row:source)
                draft_rows += count
                draft_dispatches += 1
              end
            end
          end
        end
        stage = :checkpoint
        saved = measure.call(:checkpoint) { checkpoint(stop,span) }
        stage = :prefill
        checkpoint_count += 1 if saved
      end
      if profile
        profile.sort_by { |_,ms| -ms }.each { |name,ms| warn "prefill GPU #{profiled_tokens} tokens #{name} #{ms.round(3)} ms" }
      end
      report = lambda do
        if phases
          elapsed = clock.call-phase_start
          target = phase_ms[:target_including_callbacks]-phase_ms[:draft_callback]-phase_ms[:gpu_profile]
          draft = phase_ms[:draft]+phase_ms[:draft_callback]
          warn "citron prefill phases: fresh=#{fresh} cached=#{@cached_tokens} checkpoint_span=#{span} batches=#{widths.sort.to_h} target_ms=#{target.round(3)} draft_ms=#{draft.round(3)} draft_rows=#{draft_rows} draft_dispatches=#{draft_dispatches} checkpoint_ms=#{phase_ms[:checkpoint].round(3)} checkpoints=#{checkpoint_count} gpu_profile_ms=#{phase_ms[:gpu_profile].round(3)} head_ms=#{phase_ms[:head].round(3)} wall_ms=#{elapsed.round(3)}"
        end
      end
      if limit.zero?
        timings&.finish_prompt
        report.call
        return
      end

      stage = :head
      rng = Random.new(seed)
      @target.langfix_phase = LangFixPhase.new(@vocab,ids) if @langfix
      row = measure.call(:head) { @target.step(ids.last) }
      token = sampling.sample(row,rng)
      timings&.finish_prompt
      report.call
      stage = :decode
      if @drafter
        @drafter.inject(boundary,1,defer:true)
        adaptive = DFlash2::AdaptiveWindow.new if adaptive_enabled
        result = DFlash2.decode(@target,@drafter,@vocab,token,limit,@capacity,@tuning.width,sampling,rng,
                               Random.new(seed ^ 0x85ebca6b),@tuning.confidence,adaptive,&emit)
        timings&.record_speculation(result)
      else
        limit.times do |i|
          break if Vocab.eog?(@vocab,token)
          yield token
          sampling = sampling.after_token(token)
          token = sampling.sample(@target.step(token),rng) if i+1 < limit
        end
      end
    rescue StandardError => error
      # A failed dispatch may already have changed part of the device state.
      warn "citron inference stage=#{stage} error=#{error.class}"
      begin
        release_graph
      rescue StandardError => cleanup_error
        warn "citron graph cleanup failed: #{cleanup_error.full_message(highlight:false)}"
      end
      raise error
    end

    private

    def bind(sampling)
      # Record the long-prompt schedules once; the same graphs accept short tails.
      batch = @tuning.prefill_batch || Qwen4.prefill_batch(@capacity, model: @model, capacity: @capacity, verifier: !!@draft, looped: @looped)
      candidates = sampling.greedy_throughout? ? 1 : sampling.top_k
      key = [batch,candidates,sampling.presence_penalty,sampling.repetition_penalty]
      return if key == @configuration
      requested = @tuning.requested_prefill_batch || batch
      span = PrefillPolicy.checkpoint_span(requested)
      park(@session_limit) if @target
      release_graph
      @lifetime = Compute::Lifetime.new
      draft = DraftGraph.new(@draft,@tuning.width,target:@model) if @draft
      @checkpoint_span = span
      reusable_tails = batch >= 16384 || (batch >= 4096 && (ENV['CITRON_PREFILL_REUSABLE_TAILS']=='1' || ENV['CITRON_PREFILL_SHORT_TAILS']=='1'))
      warn "citron server graph: context=#{@capacity} batch=#{batch} requested_batch=#{requested} draft_width=#{draft ? @tuning.width : 0} confidence=#{@tuning.confidence} checkpoint_span=#{span} reusable_tails=#{reusable_tails}"
      Qwen4Verifier.open(@model,@capacity,gpu_index:@gpu_index,langfix:@langfix,candidates:candidates,sampling:sampling,
                         taps:draft ? draft.taps : [],batch:batch,ordinary:!draft,looped:@looped,device_features:true,
                         lifetime:@lifetime,prompt_tokens:nil,draft_arena_bytes:draft ? draft.device_arena_bytes : 0,
                         draft_host_bytes:draft ? draft.host_selector_bytes : 0) do |target|
        @target = target
        draft&.run(buffers:target.draft_buffers,lifetime:@lifetime) { |handle| @drafter = handle }
      end
      @batch = batch
      @configuration = key
    end

    def reusable(tokens, checkpoints, ids, boundary)
      n = 0
      max = [tokens.size,boundary].min
      n += 1 while n < max && ids[n] == tokens[n]
      return n if n == tokens.size
      checkpoints.keys.select { |pos| pos <= n }.max || 0
    end

    def select_session(key, ids, boundary, reuse)
      live = @target.tokens
      active = reuse && key == @key ? reusable(live,@checkpoints,ids,boundary) : 0
      best = nil
      position = active
      if reuse
        @parked.each do |entry|
          next unless entry.key == key
          n = reusable(entry.tokens,entry.checkpoints,ids,boundary)
          next if key.nil? && n*4 < entry.tokens.size
          best, position = entry, n if n > position
        end
      end
      if best
        @parked.delete_if { |entry| entry.equal?(best) }
        park unless key && key == @key
        @target.transfer_kv(position,best.kv)
        @target.tokens.replace(best.tokens.first(position))
        target_state,draft_state = if position == best.tokens.size
                                     [best.target,best.draft]
                                   else
                                     best.checkpoints.fetch(position)
                                   end
        @target.rewind(position,target_state)
        @drafter&.rewind(draft_state)
        @checkpoints = best.checkpoints.select { |n,_| n <= position }
      elsif !live.empty? && (key != @key || (reuse && !key && active*2 < live.size))
        park
      end
      if !best && key != @key
        # Different explicit identities have independent rollback histories.
        @checkpoints = {}
      end
      position
    end

    def state_bytes = @target.state_bytes + (@drafter&.state_bytes || 0)
    def parked_bytes = @parked.sum(&:bytes)

    def trim_parked(count, reserved_bytes)
      @parked.shift while !@parked.empty? && (@parked.size > count || parked_bytes+reserved_bytes > @budget)
    end

    def park(max_entries = @session_limit-1)
      tokens = @target.tokens
      return if tokens.empty? || max_entries.zero?
      bytes = @target.kv_bytes(tokens.size) + state_bytes + tokens.size*8
      return if bytes > @budget
      @parked.delete_if { |entry| entry.key == @key } if @key
      points = @checkpoints.dup
      points.shift until points.empty? || bytes + points.size*state_bytes <= @budget
      bytes += points.size*state_bytes
      trim_parked(max_entries-1, bytes)
      @parked << Parked.new(@key,tokens.dup,@target.transfer_kv(tokens.size),@target.snapshot,
                            @drafter&.snapshot,points,bytes)
    end

    def checkpoint(position,span)
      @checkpoints.delete_if { |n,_| span.zero? || n % span != 0 }
      bytes = state_bytes
      return if bytes > @budget
      @checkpoints.shift while !@checkpoints.empty? &&
        (@checkpoints.size >= MAX_CHECKPOINTS || (@checkpoints.size+1)*bytes + parked_bytes > @budget)
      trim_parked(@session_limit-1, (@checkpoints.size+1)*bytes)
      @checkpoints[position] = [@target.snapshot,@drafter&.snapshot]
    end
  end
end

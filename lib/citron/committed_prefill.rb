require_relative 'prefill_policy'

module Citron
  # Record an all-accepted eight-row target block without a head or a second
  # queue submission. Use the same state-copy/DeltaNet commit as verification.
  module CommittedPrefill
    private

    def record_committed_tail(ctx, previous, compute: Compute)
      width, mode = PrefillPolicy::SHORT_TAILS.first
      return unless @tail_modes.include?([width,mode])
      raise 'invalid committed prefill graph' unless @delta_parity && !@split_ffn && !@raw_logits
      dispatches = @verify.fetch(width).last
      compute.check(compute.begin_extra(ctx,mode-2),"record committed prefill width=#{width} mode=#{mode}")
      record_prompt_rows(ctx,previous,width,dispatches)
      record_aux_outputs(ctx,width)
      record_state_mode(ctx,self.class::COMMIT_MODES.fetch(width),width,compute:compute)
      compute.check(compute.finish(ctx))
    end

    def record_state_mode(ctx, mode, rows, compute: Compute)
      regions = @copies.filter_map do |live,saved,words|
        if mode == self.class::SAVE
          [live,saved,words]
        elsif mode == self.class::RESTORE
          [saved,live,words]
        elsif (snapshots = @prefix_states[live])
          [snapshots+(rows-1)*words,live,words]
        end
      end
      compute.local_copies(ctx,regions.flatten.map { |v| v*4 }.pack('Q*'),regions.size) unless regions.empty?
      if rows
        # The layer-local recurrent state updates are independent; the last
        # dispatch's barrier covers them all. Do not recompute any feature tap.
        @recurrent_commits.each_with_index do |(inputs,coefficients,state,kh,vh),i|
          params = [inputs,coefficients,state,0,kh,vh,rows,0]
          params << @eps if @delta_parity
          params = params.fill(0,params.size...16).pack('L16')
          record_grid(ctx,@commit_kernel,params,128*vh/(@delta_parity ? 16 : 2),1,i+1 < @recurrent_commits.size)
        end
      end
      # Only the explicit logits audit submits SAVE on the output head.
      compute.output(ctx,@raw_logits*4,@vocab_size*4) if @raw_logits && mode == self.class::SAVE
    end
  end
end

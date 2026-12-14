module Citron
  # Shared CLI and HTTP-engine policy; no native library required.
  class Tuning
    BATCHES = ((1..32).to_a + [64,128,256,512,768,1024,2048,4096,8192,16384]).freeze
    attr_reader :prefill_batch, :requested_prefill_batch, :width, :confidence

    def initialize(draft: nil, prefill_batch: nil, dflash2_width: nil, dflash2_confidence: nil, dflash2_adaptive: nil, env: ENV)
      if !draft && [dflash2_width,dflash2_confidence,dflash2_adaptive].any? { |v| !v.nil? }
        raise ArgumentError, 'DFlash2 options require --draft'
      end
      if prefill_batch && (!prefill_batch.is_a?(Integer) || !BATCHES.include?(prefill_batch))
        raise ArgumentError, 'unsupported prefill batch'
      end
      @requested_prefill_batch = prefill_batch
      if (micro = env['CITRON_PREFILL_MICROBATCH'])
        unless prefill_batch && /\A[0-9]+\z/.match?(micro.to_s)
          raise ArgumentError, 'CITRON_PREFILL_MICROBATCH requires an explicit --prefill-batch and integer width'
        end
        micro = Integer(micro,10)
        unless BATCHES.include?(micro) && micro <= prefill_batch && (prefill_batch % micro).zero?
          raise ArgumentError, 'CITRON_PREFILL_MICROBATCH must be a supported divisor of --prefill-batch'
        end
        prefill_batch = micro
      end
      raise ArgumentError, 'DFlash2 needs a prefill batch of at least 8' if draft && prefill_batch && prefill_batch < 8
      @prefill_batch = prefill_batch
      @width = dflash2_width || 8
      @confidence = dflash2_confidence || 0.35
      @adaptive = dflash2_adaptive
      raise ArgumentError, '--dflash2-width must be 2, 4 or 8' unless [2,4,8].include?(@width)
      raise ArgumentError, '--dflash2-confidence must be between 0 and 1' unless @confidence.is_a?(Numeric) && @confidence.between?(0,1)
      raise ArgumentError, 'adaptive must be boolean or nil' unless [true,false,nil].include?(@adaptive)
    end

    def adaptive_for(greedy)
      enabled = @adaptive.nil? ? greedy : @adaptive
      raise ArgumentError, 'adaptive verification requires greedy generation' if enabled && !greedy
      enabled
    end
  end
end

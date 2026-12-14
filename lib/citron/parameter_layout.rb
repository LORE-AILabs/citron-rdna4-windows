module Citron
  # Large physical batches can exhaust the symbolic 32-bit address namespace
  # even when liveness packing fits the real Vulkan storage buffer. Keep the
  # planning representation separate from the 16-word native push ABI.
  class ParameterLayout
    UINT32_MAX = (1 << 32)-1
    attr_reader :temporary_base, :word_bytes

    def initialize(wide)
      @wide = wide
      @temporary_base = wide ? 1 << 32 : 1 << 31
      @word_bytes = wide ? 8 : 4
      @format = wide ? 'Q*' : 'L*'
    end

    def wide? = @wide

    def encode(words)
      if @wide && words.any? { |w| !w.is_a?(Integer) || !w.between?(0,(1<<64)-1) }
        raise RangeError, 'invalid wide planning operand'
      end
      words.pack(@format)
    end

    def dispatch(words)
      raise ArgumentError, 'dispatch exceeds 16 words' if words.size > 16
      encode(words + [0]*(16-words.size))
    end

    def decode(blob)
      raise ArgumentError, 'unaligned planning parameters' unless (blob.bytesize % word_bytes).zero?
      blob.unpack(@format)
    end

    def word_count(blob)
      raise ArgumentError, 'unaligned planning parameters' unless (blob.bytesize % word_bytes).zero?
      blob.bytesize/word_bytes
    end

    def native_words(words)
      if @wide && words.any? { |w| !w.is_a?(Integer) || !w.between?(0,UINT32_MAX) }
        raise RangeError, 'unresolved or out-of-range native operand'
      end
      words
    end

    def relocate(blob, resolve)
      native_words(decode(blob).map(&resolve)).pack('L*')
    end
  end
end

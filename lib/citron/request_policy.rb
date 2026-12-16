module Citron
  # Optional OpenAI-compatible fields may be null in SDK-generated JSON.
  # Do not treat false, zero, or malformed non-null values as absent.
  module RequestPolicy
    NULLABLE_DEFAULTS = %w[temperature reasoning_temperature top_k top_p min_p
      presence_penalty repetition_penalty repeat_penalty frequency_penalty
      max_completion_tokens max_tokens n_predict seed reasoning_effort
      tools tool_choice stream_options chat_template_kwargs].freeze

    def self.normalize(data)
      data.reject { |key,value| value.nil? && NULLABLE_DEFAULTS.include?(key) }
    end

    class ContextLimitError < ArgumentError
      attr_reader :prompt_tokens, :context_size
      def initialize(prompt_tokens, context_size)
        @prompt_tokens, @context_size = prompt_tokens, context_size
        super("Prompt has #{prompt_tokens} tokens including chat template and tools; context is #{context_size}. Compact history and leave room for output tokens.")
      end
    end

    def self.output_room!(prompt_tokens, context_size)
      room = context_size - prompt_tokens
      raise ContextLimitError.new(prompt_tokens,context_size) unless room.positive?
      room
    end
  end
end

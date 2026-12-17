require_relative 'prefill_policy'

module Citron
  # Keep request diagnostics useful without exposing arbitrary exception text
  # or local file paths in network-facing error responses.
  module InferenceDiagnostics
    class VulkanError < RuntimeError
      attr_reader :status, :operation

      def initialize(status, operation = nil, message = nil)
        @status, @operation = status, operation
        super(message || "Vulkan returned #{status}#{operation ? " during #{operation}" : ''}")
      end
    end

    # The Citron memory guard rejected an allocation before the driver was asked;
    # distinct from a genuine driver out-of-memory (a plain VulkanError).
    class MemoryGuardError < VulkanError
      def initialize(status, operation = nil)
        super(status, operation, "memory guard rejected allocation#{operation ? " during #{operation}" : ''}")
      end
    end

    def self.details(error, request_id)
      result = {type: 'server_error', message: 'Inference failed', code: 'inference_error', request_id: request_id}
      if error.is_a?(PrefillPolicy::LayoutError)
        result.merge!(message: error.message, code: 'prefill_layout_error')
      elsif error.is_a?(MemoryGuardError)
        result.merge!(message: 'memory guard rejected allocation; inspect server log', code: 'memory_guard_error', internal_status: error.status)
      elsif error.is_a?(VulkanError)
        result.merge!(message: 'Vulkan operation failed; inspect server log', code: 'vulkan_error', vulkan_status: error.status)
      end
      result
    end

    def self.report(error, request_id, io: $stderr)
      io.puts "citron #{request_id}: #{error.full_message(highlight:false, order: :top)}"
      details(error,request_id)
    end
  end
end

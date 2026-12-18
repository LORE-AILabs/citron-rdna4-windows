# Explicit test-only substitute for the native loader. PromptCache tests use
# the real Ruby scheduling/cache classes, stub Qwen4Verifier.open and never
# dispatch native work. Native-backed rake test does NOT load this file.
raise 'native loader already initialized' if defined?(Citron::Vocab)
$LOADED_FEATURES << File.expand_path('../../lib/citron/native.rb', __dir__)
module Citron
  module Vocab
    def self.eog?(*)
      raise 'native vocabulary must be stubbed in portable cache tests'
    end
  end
end

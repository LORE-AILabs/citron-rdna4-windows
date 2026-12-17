#!/usr/bin/env ruby
# Generate short public synthetic token streams without overwriting files.
require 'digest'
require_relative '../lib/citron/native'
abort "usage: #{$0} MODEL.gguf EMPTY_OUTPUT_DIRECTORY" unless ARGV.size == 2
model, dir = ARGV
abort 'output must be an existing empty directory' unless File.directory?(dir) && Dir.empty?(dir)
prompts = {
  'code' => "def add_two_numbers(a, b):\n    return a + b\n\n# Example: add_two_numbers(2, 3) returns",
  'utf8' => "A traveler wrote a postcard: Café, mañana, and 東京 are words from different places. The postcard says",
  'json' => "A compact JSON record has a name and a count. The next record begins: {\"name\":\"harbor\",\"count\":"
}
vocab = Citron::Vocab.open(model)
begin
  prompts.each do |name, text|
    ids = Citron::Vocab.tokens(vocab, text)
    abort "empty token stream: #{name}" if ids.empty?
    abort "EOG in token stream: #{name}" if ids.any? { |id| Citron::Vocab.eog?(vocab, id) }
    data = ids.pack('l<*')
    File.open(File.join(dir, "#{name}.bin"), File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(data) }
    puts "#{name} tokens=#{ids.size} sha256=#{Digest::SHA256.hexdigest(data)}"
  end
ensure
  Citron::Vocab.close(vocab)
end

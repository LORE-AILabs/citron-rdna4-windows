#!/usr/bin/env ruby
# Generate a public synthetic 4097-token fixture; never overwrite a file.
require 'digest'
require_relative '../lib/citron/native'
abort "usage: #{$0} MODEL.gguf OUTPUT.bin" unless ARGV.size == 2
model, output = ARGV
text = (1..400).map do |i|
  "Synthetic record #{i}: request #{i * 7}, timestamp #{i * 13}, result #{i % 17}. Verify ordering and boundaries.\n"
end.join
vocab = Citron::Vocab.open(model)
begin
  ids = Citron::Vocab.tokens(vocab, text)
ensure
  Citron::Vocab.close(vocab)
end
abort 'tokenizer produced fewer than 4097 tokens' if ids.size < 4097
data = ids.first(4097).pack('l<*')
File.open(output, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.write(data) }
puts "tokens=4097 sha256=#{Digest::SHA256.hexdigest(data)}"

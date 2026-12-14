#!/usr/bin/env ruby
# Regenerate the deterministic 23-token CPU-reference fixture.
# Usage: ruby diagnostics/make-fixed-23-tokens.rb MODEL.gguf [OUT.bin]
require_relative '../lib/citron/native'

model = ARGV.fetch(0)
out = ARGV.fetch(1, 'diagnostics/fixtures/fixed-23-tokens.bin')
text = 'The harbor morning was quiet. Gulls wheeled over the water and the fishing boats ' \
       'knocked gently against their moorings. A woman swept the doorway of the small cafe, ' \
       'and the smell of coffee drifted out into the street.'
vocab = Citron::Vocab.open(model)
ids = Citron::Vocab.tokens(vocab, text).first(23)
Citron::Vocab.close(vocab)
abort 'fixture is not 23 tokens' unless ids.size == 23
File.binwrite(out, ids.pack('l<*'))
puts "wrote #{out}: #{ids.size} tokens, sha256 #{require('digest').SHA256.file(out).hexdigest}"

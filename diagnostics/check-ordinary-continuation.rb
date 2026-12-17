#!/usr/bin/env ruby
# Compare a fixed CPU reference continuation to ordinary production greedy heads.
require 'json'
require_relative '../lib/citron/generation'
require_relative '../lib/citron/sampling'
require_relative '../lib/citron/release_policy'

abort "usage: #{$0} MODEL TOKENS EXPECTED_IDS GPU" unless ARGV.size == 4
model = Citron::GGUF.new(ARGV[0])
bytes = File.binread(ARGV[1])
abort 'invalid token stream' if bytes.empty? || bytes.bytesize % 4 != 0
ids = bytes.unpack('l<*')
expected = File.readlines(ARGV[2], chomp: true).map { |line| Integer(line, 10) }
abort 'empty expected continuation' if expected.empty?
gpu = Integer(ARGV[3], 10)
capacity = 32768
Citron::ReleasePolicy.configure!(context: capacity, batch: nil, draft: nil, looped: nil,
  langfix: false, experimental: false, host: nil, allow_remote: false)
Citron::Generation.validate_model(model, capacity)
vocab_size = model.tensors.fetch('output.weight').dims.last
abort 'invalid expected token ID' unless expected.all? { |id| id.between?(0, vocab_size - 1) }
vocab = Citron::Vocab.open(ARGV[0])
sampling = Citron::Sampling.new(reasoning: 'off', temperature: 0, presence_penalty: 0, repetition_penalty: 1)
failed = false
begin
  [1, 32, 4096].each do |batch|
    lifetime = Citron::Compute::Lifetime.new
    begin
      Citron::Qwen4Verifier.open(model, capacity, gpu_index: gpu, batch: batch,
        prompt_tokens: ids.size - 1, candidates: 1, sampling: sampling, ordinary: true,
        device_features: true, split_ffn: false, lifetime: lifetime) do |target|
        widths = Hash.new(0)
        target.prefill(ids[0...-1]) { |_, width| widths[width] += 1 }
        token = ids.last
        actual = []
        expected.size.times do
          token, logit = target.step(token).unpack('L<e')
          abort 'invalid production candidate' unless token && token < vocab_size && logit&.finite?
          break if Citron::Vocab.eog?(vocab, token)
          actual << token
        end
        match = actual == expected
        failed ||= !match
        puts JSON.generate(batch: batch, dispatch_widths: widths, expected: expected, actual: actual, match: match)
      end
    ensure
      lifetime.close
    end
  end
ensure
  Citron::Vocab.close(vocab)
end
abort 'CPU reference and production greedy continuation differ' if failed

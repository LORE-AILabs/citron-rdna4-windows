#!/usr/bin/env ruby
# Replay layer 7 against a layer-by-layer fixed-logits trace. Output contains
# token-derived activations; keep it private and redact before sharing.
require 'json'
require 'digest'
require_relative '../lib/citron/qwen4'

abort "usage: #{$0} MODEL TOKENS TRACE" unless ARGV.size == 3
model = Citron::GGUF.new(ARGV[0])
bytes = File.binread(ARGV[1])
abort 'invalid token stream' if bytes.empty? || bytes.bytesize % 4 != 0
ids = bytes.unpack('l<*')
trace = File.binread(ARGV[2])
row_bytes = 8192 * 4
abort 'unsupported model geometry' unless model.metadata['qwen4exp.embedding_length'] == 2048 &&
  model.metadata['qwen4exp.hyper_connection.count'] == 4 &&
  model.metadata['qwen4exp.block_count'] - model.metadata['qwen4exp.nextn_predict_layers'] == 40
abort 'invalid trace size' unless trace.bytesize == 40 * ids.size * row_bytes
embedding = Citron::Qwen4Embedding.new(model)
begin
  ple = ids.map { |id| embedding.next_token(id).last }
ensure
  embedding.close
end
graph = Citron::Qwen4.new(model, 7...8, 32768)
graph.run(gpu_index: 1) do |ctx, arena, name|
  warn name
  logits_at, ids_at, weights_at, quantized_at = graph.instance_variable_get(:@ffn_scratch)
  abort 'missing fused router scratch' unless logits_at && ids_at && weights_at && quantized_at
  ids.each_index do |pos|
    input = trace.byteslice((6 * ids.size + pos) * row_bytes, row_bytes)
    expected = trace.byteslice((7 * ids.size + pos) * row_bytes, row_bytes)
    arena[graph.position * 4, 4] = [pos].pack('L<')
    arena[graph.input * 4, row_bytes] = input
    arena[graph.ple_input * 4, ple[pos].bytesize] = ple[pos] if graph.ple_input
    Citron::Compute.check(Citron::Compute.run(ctx))
    abort "layer replay differs at #{pos}" unless arena[graph.output * 4, row_bytes] == expected
    logits = arena[logits_at * 4, 256 * 4].unpack('e*')
    experts = arena[ids_at * 4, 8 * 4].unpack('L<*')
    weights = arena[weights_at * 4, 8 * 4].unpack('e*')
    sorted = logits.each_index.sort_by { |i| [-logits[i], i] }
    quantized = arena[quantized_at * 4, (10 * 2048 / 32) * 4]
    codes = 64.times.map { |block| quantized.byteslice(block * 40 + 4, 32) }.join
    puts JSON.generate(position: pos, experts: experts, weights: weights, quantized_sha256: Digest::SHA256.hexdigest(quantized),
      quantized_codes_sha256: Digest::SHA256.hexdigest(codes), quantized_codes: codes.unpack('c*'),
      cutoff_margin: logits[sorted[7]] - logits[sorted[8]], logits: logits)
  end
end

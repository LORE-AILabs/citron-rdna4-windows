#!/usr/bin/env ruby
# Compare both production merge operations with a scalar softmax merge.
# Microprobe for Qwen4-35B-A3B attention merge geometry (dim=256, tiles=128), not a model validator.
require_relative '../lib/citron/compute'

dim = 256
tiles = 128
stride = dim + 2
partial = 0
gate = tiles * stride
position = gate + 2 * dim
short = position + 1
long = short + dim
gpu = Integer(ARGV.fetch(0, '1'))
rng = Random.new(20261217)
rows = Array.new(tiles) do
  Array.new(dim) { rng.rand * 2 - 1 } + [rng.rand * 8 - 4, rng.rand * 15 + 1]
end
gates = Array.new(dim * 2) { rng.rand * 2 - 1 }
gates = gates.pack('e*').unpack('e*')
Citron::Compute.open((long + dim) * 4, File.expand_path('../build/decode_qwen4.spv', __dir__), gpu_index: gpu) do |ctx, arena|
  puts Citron::Compute.device_name(ctx)
  arena[partial * 4, tiles * stride * 4] = rows.flatten.pack('e*')
  arena[gate * 4, gates.size * 4] = gates.pack('e*')
  [[7, short, 1], [13, long, dim / 16]].each do |op, output, groups|
    args = [op, partial, gate, output, dim, position, tiles].pack('L<*').ljust(64, "\0")
    Citron::Compute.record(ctx, 0, args, groups)
  end
  Citron::Compute.check(Citron::Compute.finish(ctx))
  [0, 15, 16, 17, 31, 32, 1023, 2047].each do |pos|
    arena[position * 4, 4] = [pos].pack('L<')
    Citron::Compute.check(Citron::Compute.run(ctx))
    count = pos / 16 + 1
    input = rows.first(count).map { |r| r.pack('e*').unpack('e*') }
    mx = input.map { |r| r[dim] }.max
    factors = input.map { |r| Math.exp(r[dim] - mx) }
    denominator = input.zip(factors).sum { |r, f| r[dim + 1] * f }
    expected = dim.times.map do |j|
      value = input.zip(factors).sum { |r, f| r[j] * f } / denominator
      value / (1.0 + Math.exp(-gates[dim + j]))
    end
    results = [short, long].map { |at| arena[at * 4, dim * 4].unpack('e*') }
    errors = results.map { |result| result.zip(expected).map { |a, b| (a - b).abs }.max }
    puts "position=#{pos} max_error_short=#{errors[0]} max_error_long=#{errors[1]}"
    abort "attention merge mismatch at position #{pos}" unless errors.all? { |e| e.finite? && e < 1e-5 }
  end
end

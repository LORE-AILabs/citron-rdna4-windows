#!/usr/bin/env ruby
# Compare the optimized sparse decode kernel with direct CPU attention.
# Microprobe for Qwen4-35B-A3B sparse decode geometry (dim=256, heads=8, split=32), not a model validator.
require_relative '../lib/citron/compute'

dim, heads, positions, split = 256, 8, 96, 32
splits = (positions + split - 1) / split
q = 0
k = q + heads * dim
v = k + positions * 68
selection = v + positions * 68
last = selection + (positions + 3) / 4
partial = last + 1
gate = partial + heads * splits * (dim + 2)
output = gate + heads * 2 * dim
rng = Random.new(20261217)
queries = Array.new(heads * dim) { (rng.rand - 0.5) * 2 }
gates = Array.new(heads * 2 * dim) { (rng.rand - 0.5) * 2 }
queries = queries.pack('e*').unpack('e*')
gates = gates.pack('e*').unpack('e*')
keys, values = 2.times.map do
  Array.new(positions) { Array.new(dim) { rng.rand(-127..127) } }
end
selected_pools = (0...positions / 4).to_a.shuffle(random: rng)
selected_positions = selected_pools.flat_map { |pool| (pool * 4...pool * 4 + 4).to_a }
scale = 0.0078125 # exactly representable in FP16
pack_cache = lambda do |rows|
  rows.map do |row|
    row.map { |x| x & 255 }.pack('C*') + [0x20002000].pack('L<') * 4
  end.join
end
Citron::Compute.open((output + heads * dim) * 4, File.expand_path('../build/decode_qwen4.spv', __dir__), gpu_index: Integer(ARGV.fetch(0, '1'))) do |ctx, arena|
  puts Citron::Compute.device_name(ctx)
  code = File.binread(File.expand_path('../build/qwen4_sparse_tiles.spv', __dir__))
  Citron::Compute.check(Citron::Compute.add_kernel(ctx, code, code.bytesize))
  arena[q * 4, queries.size * 4] = queries.pack('e*')
  arena[k * 4, positions * 68 * 4] = pack_cache.call(keys)
  arena[v * 4, positions * 68 * 4] = pack_cache.call(values)
  arena[selection * 4, positions] = selected_pools.pack('L<*')
  arena[gate * 4, gates.size * 4] = gates.pack('e*')
  params = [q, k, v, partial, last, dim, 1, heads, splits, selection, 0, 0, 0, split].pack('L<*').ljust(64, "\0")
  Citron::Compute.record_grid(ctx, 1, params, splits, 1, 1)
  merge = [13, partial, gate, output, dim, last, splits, split].pack('L<*').ljust(64, "\0")
  Citron::Compute.record(ctx, 0, merge, heads * dim / 16)
  Citron::Compute.check(Citron::Compute.finish(ctx))
  [0, 15, 16, 17, 31, 32, 63, 95].each do |pos|
    arena[last * 4, 4] = [pos].pack('L<')
    Citron::Compute.check(Citron::Compute.run(ctx))
    actual = arena[output * 4, heads * dim * 4].unpack('e*')
    error = 0.0
    heads.times do |h|
      logits = (0..pos).map { |i| dim.times.sum { |j| queries[h * dim + j] * keys[selected_positions[i]][j] * scale } / Math.sqrt(dim) }
      maximum = logits.max
      weights = logits.map { |x| Math.exp(x - maximum) }
      total = weights.sum
      dim.times do |j|
        expected = (0..pos).sum { |i| weights[i] * values[selected_positions[i]][j] * scale } / total
        expected /= 1 + Math.exp(-gates[(h * 2 + 1) * dim + j])
        error = [error, (actual[h * dim + j] - expected).abs].max
      end
    end
    puts "position=#{pos} max_error=#{error}"
    abort "sparse attention mismatch at #{pos}" unless error.finite? && error < 1e-5
  end
end

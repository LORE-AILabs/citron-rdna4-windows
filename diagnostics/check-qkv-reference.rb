#!/usr/bin/env ruby
# Compare CPU and GPU Q4_K projections using identical captured activations,
# then compare sampled rows to dequantized weights and FP64 dot products.
# Captures contain token-derived data; keep them private.
# Fixture-specific Qwen4-35B-A3B projection diagnostic (Q4_K [2048,12288], positions 0/2/14/19).
require 'json'
require_relative '../lib/citron/qwen4'
require_relative '../lib/citron/weights'

def f32(value) = [value].pack('e').unpack1('e')

def half_round(value)
  half = "\0" * 2
  value32 = [value].pack('e')
  Citron::Weights.ggml_fp32_to_fp16_row(value32, half, 1)
  float = "\0" * 4
  Citron::Weights.dequantize(1, half, float, 1)
  float.unpack1('e')
end

def gpu_activation(values)
  values.each_slice(32).flat_map do |block|
    scale = f32(block.map(&:abs).max / 127.0)
    block.map { |value| scale.zero? ? 0.0 : f32(value / scale).round(half: :even) * scale }
  end
end

def cpu_activation(values)
  values.each_slice(256).flat_map do |block|
    extreme = block.max_by(&:abs)
    if extreme.zero?
      Array.new(block.size, 0.0)
    else
      inverse = f32(-127.0 / extreme)
      scale = f32(1.0 / inverse)
      block.map { |value| [127, f32(inverse * value).round(half: :even)].min * scale }
    end
  end
end

def gpu_q4_weights(packed)
  packed.bytes.each_slice(144).flat_map do |block|
    # Ruby's e format is FP32; use the native FP16 decoder instead.
    half = block[0, 4].pack('C*')
    decoded = "\0" * 8
    Citron::Weights.dequantize(1, half, decoded, 2)
    d, dmin = decoded.unpack('e2')
    scales = block[4, 12]
    codes = block[16, 128]
    8.times.flat_map do |group|
      if group < 4
        scale, minimum = scales[group] & 63, scales[group + 4] & 63
      else
        scale = (scales[group + 4] & 15) | ((scales[group - 4] >> 6) << 4)
        minimum = (scales[group + 4] >> 4) | ((scales[group] >> 6) << 4)
      end
      ds, dm = half_round(d * scale), half_round(dmin * minimum)
      32.times.map do |i|
        byte = codes[(group / 2) * 32 + i]
        code = group.even? ? byte & 15 : byte >> 4
        ds * code - dm
      end
    end
  end
end

abort "usage: #{$0} MODEL CPU_FIRST_MIX_DIR CPU_DETAIL_DIR GPU" unless ARGV.size == 4
model_path, mix_dir, cpu_dir, gpu_arg = ARGV
begin
  gpu = Integer(gpu_arg,10)
rescue ArgumentError
  abort 'GPU index must be a nonnegative integer'
end
abort 'GPU index must be a nonnegative integer' if gpu.negative?
model = Citron::GGUF.new(model_path)
tensor = model.tensors.fetch('blk.0.attn_qkv_gate.weight')
abort 'unexpected projection' unless tensor.type == 'Q4_K' && tensor.dims == [2048, 12288]
graph = Citron::Qwen4.new(model, 0...1, 32768)
dispatches = graph.instance_variable_get(:@dispatches)
kernel = graph.instance_variable_get(:@variants).fetch([Citron::Qwen4::TILES.fetch(tensor.type).first, 0])
weights = graph.instance_variable_get(:@weights).fetch(tensor.name)
index = dispatches.each_index.find { |i| dispatches[i][0] == kernel && dispatches[i][2][4] == weights.first }
abort 'projection dispatch not found' unless index
projection = dispatches[index].dup
projection[3] = nil # this isolated replay must join before readback
src, quantized, dst = projection.fetch(2).first(3)
prepare = [2, 64, [src, 0, 0, 0, 0, quantized, 0].fill(0, 7...16)]
graph.instance_variable_set(:@dispatches, [prepare, projection])
stride = Citron::Weights.row_size(tensor)
decoder = Citron::Weights.decoder(tensor)
graph.run(gpu_index: gpu) do |ctx, arena, name|
  warn JSON.generate(event: 'qkv_reference_device', gpu_index: gpu, device: name,
                     fixture: 'Q4_K [2048,12288] positions 0/2/14/19')
  File.open(model_path, 'rb') do |io|
    [0, 2, 14, 19].each do |pos|
      activation = File.binread(File.join(mix_dir, "#{pos}-hc_mixed-0.bin"))
      cpu = File.binread(File.join(cpu_dir, "#{pos}-linear_attn_qkvz-0.bin")).unpack('e*')
      abort 'invalid capture shape' unless activation.bytesize == 2048 * 4 && cpu.size == 12288
      x = activation.unpack('e*')
      abort 'nonfinite CPU capture' unless (x + cpu).all?(&:finite?)
      gpu_x, cpu_x = gpu_activation(x), cpu_activation(x)
      arena[src * 4, activation.bytesize] = activation
      Citron::Compute.check(Citron::Compute.run(ctx))
      actual = arena[dst * 4, 12288 * 4].unpack('e*')
      abort 'nonfinite GPU output' unless actual.all?(&:finite?)
      sums = [0.0, 0.0, 0.0, 0.0, 0.0]
      maxima = [0.0, 0.0, 0.0, 0.0]
      512.times do |i|
        row = (i * 23 + 17) % 12288
        io.seek(tensor.offset + row * stride)
        packed = Citron::Weights.read_exact(io, stride)
        floats = "\0" * (2048 * 4)
        decoder.call(packed, floats, 2048)
        weights = floats.unpack('e*')
        expected = 2048.times.sum { |j| weights[j] * x[j] }
        cpu_expected = 2048.times.sum { |j| weights[j] * cpu_x[j] }
        gpu_weights = gpu_q4_weights(packed)
        gpu_expected = 2048.times.sum { |j| gpu_weights[j] * gpu_x[j] }
        errors = [cpu[row] - expected, actual[row] - expected,
                  cpu[row] - cpu_expected, actual[row] - gpu_expected]
        sums[0] += expected * expected
        errors.each_with_index do |error, k|
          sums[k + 1] += error * error
          maxima[k] = [maxima[k], error.abs].max
        end
      end
      abort 'degenerate oracle' unless sums[0].positive? && sums.all?(&:finite?)
      results = sums.drop(1).map { |sum| Math.sqrt(sum / sums[0]) }
      abort 'backend arithmetic does not match reconstructed oracle' unless results.last(2).all? { |value| value < 1e-5 }
      puts JSON.generate(gpu_index: gpu, device: name, position: pos, rows: 512, cpu_vs_float_rel_l2: results[0],
        gpu_vs_float_rel_l2: results[1], cpu_vs_backend_oracle_rel_l2: results[2],
        gpu_vs_backend_oracle_rel_l2: results[3], max_abs: maxima)
    end
  end
end

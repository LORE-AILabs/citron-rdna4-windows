#!/usr/bin/env ruby
# Validate actual backend allocation, not just n_gpu_layers.
require 'json'
require 'open3'
abort "usage: #{$0} REFERENCE_GREEDY MODEL TOKENS" unless ARGV.size == 3
exe, model, tokens = ARGV
stdout, stderr, status = Open3.capture3({'CITRON_REFERENCE_VULKAN'=>nil}, exe, model, tokens, '32768', '1', 'natural')
abort 'reference failed' unless status.success? && stdout.match?(/\A\d+\n\z/)
line = stderr.lines.reverse.find { |entry| entry.start_with?('reference-greedy summary: ') }
abort 'reference structured summary missing' unless line
summary = JSON.parse(line.delete_prefix('reference-greedy summary: '))
unless summary == {'requested'=>1,'emitted'=>1,'termination'=>'count','mode'=>'natural'}
  abort "reference structured summary mismatch: #{summary.inspect}"
end
abort 'reference exposed a non-CPU backend to the scheduler' unless stderr.match?(/backend_ptrs\.size\(\) = 1\b/)
abort 'reference allocated a Vulkan compute buffer' if stderr.match?(/Vulkan\S* compute buffer size\s*=/)
puts "CPU-only reference passed; first greedy token #{stdout.strip}"

#!/usr/bin/env ruby
# Server graph construction without Vulkan allocation or inference.
require 'optparse'
require 'json'
require_relative '../lib/citron/gguf'
require_relative '../lib/citron/tuning'
require_relative '../lib/citron/qwen4_verifier'
require_relative '../lib/citron/draft_graph'
opts = {context:131072,batch:4096,width:8,candidates:1}
parser = OptionParser.new do |o|
  o.banner = 'Usage: ruby diagnostics/ex06-plan.rb --model FILE [--draft FILE] [options]'
  o.on('--model FILE') { |v| opts[:model] = v }
  o.on('--draft FILE') { |v| opts[:draft] = v }
  o.on('--context-size N',Integer) { |v| opts[:context] = v }
  o.on('--prefill-batch N',Integer) { |v| opts[:batch] = v }
  o.on('--dflash2-width N',Integer) { |v| opts[:width] = v }
  o.on('--prompt-tokens N',Integer) { |v| opts[:prompt_tokens] = v }
  o.on('--candidates N',Integer) { |v| opts[:candidates] = v }
end
begin
  parser.parse!
  raise ArgumentError, parser.to_s unless opts[:model] && ARGV.empty?
  model = Citron::GGUF.new(opts[:model])
  capacity = opts[:context]
  prompt = opts.fetch(:prompt_tokens,capacity-257)
  raise ArgumentError, 'invalid prompt length (excluding anchor)' unless prompt.between?(0,capacity-1)
  tuning = Citron::Tuning.new(draft:opts[:draft],prefill_batch:opts[:batch],dflash2_width:opts[:draft] ? opts[:width] : nil)
  batch = tuning.prefill_batch
  draft = Citron::DraftGraph.new(opts[:draft],tuning.width,target:model) if opts[:draft]
  reusable = batch >= 16384 || (batch >= 4096 && (ENV['CITRON_PREFILL_REUSABLE_TAILS']=='1' || ENV['CITRON_PREFILL_SHORT_TAILS']=='1'))
  sampling = Citron::Sampling.new(temperature:opts[:candidates]==1 ? 0 : 1,top_k:opts[:candidates],presence_penalty:0.0)
  groups = Citron::Qwen4Verifier.build_groups(model,capacity,batch:batch,candidates:opts[:candidates],sampling:sampling,
      taps:draft ? draft.taps : [],ordinary:!draft,device_features:true,prompt_tokens:reusable ? nil : prompt)
  plan = Citron::MemoryPlan.new(groups,draft:draft ? draft.device_arena_bytes : 0,host_selector:draft ? draft.host_selector_bytes : 0)
  puts JSON.pretty_generate(context:capacity,requested_batch:opts[:batch],physical_batch:batch,prompt_tokens_excluding_anchor:prompt,reusable_tails:reusable,
    groups:groups.map { |g| {arena_bytes:g.arena_bytes,resident_arena_bytes:g.resident_arena_bytes,kv_bytes:g.allocated_kv_bytes,host_kv_bytes:g.host_kv_bytes,workspace_bytes:g.workspace_bytes.to_i} },
    target_bytes:plan.target,weights_bytes:plan.weights,workspace_bytes:plan.workspace,draft_bytes:plan.draft,
    host_kv_bytes:plan.host_kv,host_selector_bytes:plan.host_selector,resident_bytes:plan.resident_bytes,
    planning_overhead_bytes:plan.planning_overhead,
    payload_ceiling_bytes:Citron::MemoryPlan.payload_ceiling(ENV))
  warn plan.report
  plan.check!
rescue StandardError => e
  warn "EX06 preflight rejected: #{e.class}: #{e.message}"
  exit 1
end

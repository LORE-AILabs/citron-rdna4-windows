#!/usr/bin/env ruby
# Diagnostic-only: reproduce one position's production logits through the
# ordinary Qwen4Verifier + PromptCache path by truncating the prefix and taking
# a scalar step (head=true) at that position. Prefill is head=false (hidden
# states only); logits come from step. Writes full-vocab logits and candidate
# row. --instrument logs the actual dispatch without changing results.
require 'optparse'
require 'json'
require_relative '../../lib/citron/release_policy'

options = {capacity:32768, batch:4096, split:32, position:22, candidates:1, instrument:false, experimental:false}
parser = OptionParser.new do |o|
  o.banner = 'Usage: ruby truncated_prefix.rb --gpu N MODEL TOKENS POSITION OUT_PREFIX'
  o.on('--gpu N', Integer) { |v| options[:gpu]=v }
  o.on('--capacity N', Integer) { |v| options[:capacity]=v }
  o.on('--batch N', Integer) { |v| options[:batch]=v }
  o.on('--split N', Integer) { |v| options[:split]=v }
  o.on('--position N', Integer) { |v| options[:position]=v }
  o.on('--candidates N', Integer) { |v| options[:candidates]=v }
  o.on('--instrument') { options[:instrument]=true }
  o.on('--experimental') { options[:experimental]=true }
end
parser.parse!
abort parser.to_s unless ARGV.size==4 && options[:gpu]>=0 &&
  [1,32,4096].include?(options[:batch]) && options[:position]>=0
%w[CITRON_VRAM_GUARD_MIB CITRON_VRAM_RESERVE_MIB].each do |key|
  value = ENV.fetch(key,'512')
  abort "invalid #{key}" unless /\A[0-9]+\z/.match?(value) && value.to_i>=512
  ENV[key]=value
end
abort 'host staging required' if ENV.fetch('CITRON_HOST_STAGING','1')!='1'
ENV['CITRON_HOST_STAGING']='1'
ENV['CITRON_ATTN_SPLIT']=options[:split].to_s if options[:experimental] && options[:split]>0
Citron::ReleasePolicy.configure!(context:options[:capacity], batch:options[:batch],
  draft:nil, looped:nil, langfix:false, experimental:options[:experimental], host:nil, allow_remote:false)
require_relative '../../lib/citron/generation'
require_relative '../../lib/citron/sampling'

model = Citron::GGUF.new(ARGV[0])
bytes = File.binread(ARGV[1])
ids = bytes.unpack('l<*')
p = options[:position]
vocab_size = model.tensors.fetch('output.weight').dims.last
abort 'position out of range' unless p < ids.size
sampling = Citron::Sampling.new(reasoning:'off',temperature:0,presence_penalty:0,repetition_penalty:1)

if options[:instrument]
  module TruncatedDispatch
    def each_batch(*args, &block)
      warn JSON.generate(event:'schedule_begin', args:args.map { |a| a.is_a?(Array) ? a : a.to_s })
      super(*args) do |offset,width,mode|
        warn JSON.generate(event:'prefill_chunk', offset:offset, width:width, mode:mode)
        block.call(offset,width,mode) if block
      end
    end
    def run_target(*args)
      warn JSON.generate(event:'run_target', args:args.map { |a| a.is_a?(Array) ? "array#{a.size}" : a.to_s })
      super
    end
  end
  Citron::PrefillPolicy.prepend(TruncatedDispatch)
  Citron::Compute.prepend(TruncatedDispatch) unless Citron::Compute.ancestors.include?(TruncatedDispatch)
end

lifetime = Citron::Compute::Lifetime.new
begin
  Citron::Qwen4Verifier.open(model,options[:capacity],gpu_index:options[:gpu],
    batch:options[:batch],prompt_tokens:nil,candidates:options[:candidates],
    sampling:sampling,ordinary:true,device_features:true,split_ffn:false,
    lifetime:lifetime) do |v|
    warn JSON.generate(event:'open', device:v.device, position:v.position,
      batch:options[:batch], split:options[:split])
    v.prefill(ids[0...p])                      # head=false: hidden states only
    row = v.step(ids[p])                       # head=true: logits at position p
    abort 'candidate byte count' unless row.bytesize == 8*options[:candidates]
    File.binwrite("#{ARGV[3]}.row", row)
    warn JSON.generate(event:'done', position:p, token:ids[p],
      row_bytes:row.bytesize, position_after:v.position)
  end
ensure
  lifetime.close
end
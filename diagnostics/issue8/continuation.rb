#!/usr/bin/env ruby
# Exercise the real CLI greedy head and actual server PromptCache separately.
require 'json'
require_relative '../../lib/citron/release_policy'
abort "usage: #{$0} MODEL TOKEN_IDS AUDITED_CPU_IDS GPU CONTEXT BATCH COUNT" unless ARGV.size==7
model_path,token_path,reference_path,gpu_arg,context_arg,batch_arg,count_arg=ARGV
gpu,capacity,batch,count=[gpu_arg,context_arg,batch_arg,count_arg].map { |s| Integer(s,10) }
abort 'invalid GPU or count' unless gpu>=0 && count.between?(1,256)
Citron::ReleasePolicy.configure!(context:capacity,batch:batch,draft:nil,looped:nil,
  langfix:false,experimental:false,host:nil,allow_remote:false)
require_relative '../../lib/citron/generation'
require_relative '../../lib/citron/prompt_cache'
model=Citron::GGUF.new(model_path)
Citron::Generation.validate_model(model,capacity)
data=File.binread(token_path)
abort 'invalid token stream' if data.empty? || data.bytesize%4!=0
ids=data.unpack('l<*')
vocab_size=model.tensors.fetch('output.weight').dims.last
reference=File.readlines(reference_path,chomp:true).map do |line|
  abort 'invalid audited reference row' unless /\A[0-9]+\z/.match?(line)
  Integer(line,10)
end
abort 'invalid geometry' unless ids.size+count<=capacity && reference.size==count &&
  (ids+reference).all? { |id| id.between?(0,vocab_size-1) }
vocab=Citron::Vocab.open(model_path)
sampling=Citron::Sampling.new(reasoning:'off',temperature:0,presence_penalty:0,repetition_penalty:1)
results={}
begin
  results[:cli]=[]
  Citron::Generation.generate(model,vocab,ids,count,sampling:sampling,capacity:capacity,
    prefill_batch:batch,seed:42,gpu_index:gpu) { |id| results[:cli] << id }
  cache=Citron::PromptCache.new(model,vocab,capacity,gpu_index:gpu,sessions:1,ram_mib:4096,
    tuning:Citron::Tuning.new(prefill_batch:batch))
  begin
    [[:server_cold,false],[:server_warm,true]].each do |name,reuse|
      results[name]=[]
      cache.generate(ids,count,sampling:sampling,seed:42,reuse:reuse,key:'issue8') { |id| results[name] << id }
      expected=reuse ? ids.size-1 : 0
      abort "cache boundary mismatch: #{name}" unless cache.cached_tokens==expected
    end
  ensure
    cache.close
  end
ensure
  Citron::Vocab.close(vocab)
end
comparison=results.transform_values do |actual|
  {emitted:actual.size,termination:actual.size==count ? 'count' : 'eog_or_short',
   parity:actual==reference,first_mismatch:(0...[actual.size,reference.size].max).find { |i| actual[i]!=reference[i] },
   ids:actual}
end
puts JSON.generate(event:'ordinary-continuation',context:capacity,batch:batch,
  reference_ids:reference,results:comparison)
exit(comparison.values.all? { |r| r[:parity] } ? 0 : 2)

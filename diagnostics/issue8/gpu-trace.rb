#!/usr/bin/env ruby
# Diagnostic-only: binary stdout; all status on stderr. Uses fixed teacher-forced IDs.
require 'optparse'
require 'json'
require 'digest'
require_relative '../../lib/citron/release_policy'

options = {capacity:32768, batch:4096, mode:'production', group:4, candidates:20}
parser = OptionParser.new do |o|
  o.banner = 'Usage: ruby diagnostics/issue8/gpu-trace.rb --gpu INDEX [options] MODEL TOKENS'
  o.on('--gpu N', Integer) { |v| options[:gpu]=v }
  o.on('--capacity N', Integer) { |v| options[:capacity]=v }
  o.on('--batch N', Integer) { |v| options[:batch]=v }
  o.on('--mode MODE', %w[production grouped prefill]) { |v| options[:mode]=v }
  o.on('--group N', Integer) { |v| options[:group]=v }
  o.on('--batchrows N', Integer) { |v| options[:batchrows]=v }
  o.on('--trace FILE') { |v| options[:trace]=v }
end
parser.parse!
options[:batchrows] ||= 1
abort parser.to_s unless ARGV.size==2 && options[:gpu] && options[:gpu]>=-1 &&
  options[:capacity].between?(1,65536) && [1,32,4096].include?(options[:batch]) &&
  [1,4,8].include?(options[:group])
abort 'layer trace requires grouped mode and --group 1' if options[:trace] &&
  (options[:mode]!='grouped' || options[:group]!=1)
# Grouped graphs are diagnostic, not a supported public profile. Retain the
# beta memory guard and host staging even in these opt-in probes.
%w[CITRON_VRAM_GUARD_MIB CITRON_VRAM_RESERVE_MIB].each do |key|
  value = ENV.fetch(key,'512')
  abort "invalid #{key}" unless /\A[0-9]+\z/.match?(value) && value.to_i>=512
  ENV[key]=value
end
abort 'host staging required' if ENV.fetch('CITRON_HOST_STAGING','1')!='1'
ENV['CITRON_HOST_STAGING']='1'
Citron::ReleasePolicy.configure!(context:options[:capacity],
  batch:options[:batch],draft:nil,looped:nil,
  langfix:false,experimental:options[:mode]=='grouped',host:nil,allow_remote:false)
require_relative '../../lib/citron/generation'
require_relative '../../lib/citron/sampling'
model = Citron::GGUF.new(ARGV[0])
bytes = File.binread(ARGV[1])
abort 'invalid int32 token stream' if bytes.empty? || bytes.bytesize%4!=0
ids = bytes.unpack('l<*')
cap = options[:capacity]
gpu = options[:gpu]
Citron::Generation.validate_model(model,cap)
vocab_size = model.tensors.fetch('output.weight').dims.last
abort 'invalid tokens or capacity' unless ids.size<=cap && ids.all? { |id| id.between?(0,vocab_size-1) }
warn JSON.generate(event:'configuration', **options.reject { |k,_| k==:trace },
  vocab_size:vocab_size, positions:ids.size, fixture_sha256:Digest::SHA256.hexdigest(bytes),
  attention_split:ENV.fetch('CITRON_ATTN_SPLIT','32'))
STDOUT.binmode

if options[:mode]=='production'
  # Actual ordinary graph & candidate head (not Qwen4Verifier#audit_logits, which
  # only supports the speculative graph head). All steps scalar: no prefill.
  sampling = Citron::Sampling.new(reasoning:'off',temperature:0,presence_penalty:0,repetition_penalty:1)
  lifetime = Citron::Compute::Lifetime.new
  begin
    Citron::Qwen4Verifier.open(model,cap,gpu_index:gpu,batch:options[:batch],prompt_tokens:nil,
      candidates:options[:candidates],sampling:sampling,ordinary:true,device_features:true,
      split_ffn:false,lifetime:lifetime) do |target|
      warn JSON.generate(event:'device', device:target.device)
      ids.each_with_index do |id,pos|
        row = target.step(id)
        abort 'unexpected candidate byte count' unless row.bytesize==8*options[:candidates]
        abort 'position mismatch' unless target.position==pos+1
        STDOUT.write(row)
      end
      abort 'token lineage mismatch' unless target.tokens==ids
    end
  ensure
    lifetime.close
  end
elsif options[:mode]=='prefill'
  # Production ordinary prefill: the same graph/width/split the server uses for a
  # 23-token prompt, written as one logits matrix. Compare against the same
  # prefill on CPU, not against a scalar per-token run.
  sampling = Citron::Sampling.new(reasoning:'off',temperature:0,presence_penalty:0,repetition_penalty:1)
  lifetime = Citron::Compute::Lifetime.new
  widths = []
  begin
    Citron::Qwen4Verifier.open(model,cap,gpu_index:gpu,batch:options[:batch],prompt_tokens:ids.size-1,
      candidates:1,sampling:sampling,ordinary:true,device_features:true,
      split_ffn:false,lifetime:lifetime) do |target|
      target.prefill(ids) { |pos,width| widths << width }
      active = target.instance_variable_get(:@active)
      active.each_with_index do |(g,_,_),i|
        warn JSON.generate(event:'active',i:i,class:g.class,
          output:g.instance_variable_get(:@output),
          output_size:g.instance_variable_get(:@output_size),
          raw_logits:(g.respond_to?(:raw_logits) ? g.raw_logits : nil),
          vocab:(g.respond_to?(:vocab_size) ? g.vocab_size : nil))
      end
      active = target.instance_variable_get(:@active)
      last_g,_,last_arena = active.last
      warn "last_graph class=#{last_g.class} output=#{last_g.instance_variable_get(:@output)} output_size=#{last_g.instance_variable_get(:@output_size)} ivars=#{last_g.instance_variables.map(&:to_s).join(',')} arena=#{last_arena.bytesize}"
      width = widths.last
      abort 'prefill did not produce a batch' if width.nil?
      # The last graph is the candidate head (output_size = candidates*2), which
      # discards the full logits. Re-run the logits head on the final hidden
      # states retained by the last main graph to get the same 23 x vocab matrix.
      main_entry = active.reverse.find { |(g,_,_)| g.instance_variable_get(:@output_size) == 8192 }
      abort 'no final hidden graph' unless main_entry
      mg,ctx,marena = main_entry
      hidden = marena[mg.output*4,width*8192]
      head = Citron::Qwen4.new(model,[],cap,logits:true,batch:width)
      head.run(gpu_index:gpu) do |ctx2,arena2,name|
        arena2[head.input*4,width*8192]=hidden
        Citron::Compute.check(Citron::Compute.run(ctx2))
        data = arena2[head.output*4,width*vocab*4]
        abort 'unexpected prefill logit byte count' unless data.bytesize==width*vocab*4
        STDOUT.write(data)
        warn JSON.generate(event:'prefill_logits',width:width,positions:width,bytes:data.bytesize)
      end
    end
  ensure
    lifetime.close
  end
else
  # Separate grouped diagnostic matched by capacity, split, device and token IDs.
  # Every run keeps state over the ENTIRE fixture, never just the divergent token.
  embedding = Citron::Qwen4Embedding.new(model)
  begin
    hidden, ple = ids.map { |id| embedding.next_token(id) }.transpose
  ensure
    embedding.close
  end
  layers = model.metadata.fetch('qwen4exp.block_count')-model.metadata.fetch('qwen4exp.nextn_predict_layers')
  trace = File.open(options[:trace],File::WRONLY|File::CREAT|File::EXCL,0o600) if options[:trace]
  begin
    (0...layers).step(options[:group]) do |first|
      last = [first+options[:group],layers].min
      group = Citron::Qwen4.new(model,first...last,cap,batch:options[:batch])
      group.run(gpu_index:gpu) do |ctx,arena,name|
        warn JSON.generate(event:'group',first:first,last:last,device:name)
        if options[:batchrows] > 1
          n = [options[:batchrows],hidden.size].min
          arena[group.input*4,n*8192]=hidden[0...n].join
          arena[group.ple_input*4,n*8192]=ple[0...n].join if group.ple_input
          Citron::Compute.check(Citron::Compute.run(ctx))
          n.times do |i|
            hidden[i]=arena[group.output*4+i*8192,8192]
            trace&.write(hidden[i])
          end
        else
          hidden.each_with_index do |x,pos|
            arena[group.position*4,4]=[pos].pack('L<')
            arena[group.input*4,x.bytesize]=x
            arena[group.ple_input*4,ple[pos].bytesize]=ple[pos] if group.ple_input
            Citron::Compute.check(Citron::Compute.run(ctx))
            hidden[pos]=arena[group.output*4,x.bytesize]
            trace&.write(hidden[pos])
          end
        end
      end
    end
    head = Citron::Qwen4.new(model,[],cap,logits:true,batch:options[:batch])
    head.run(gpu_index:gpu) do |ctx,arena,name|
      warn JSON.generate(event:'head',device:name)
      if options[:batchrows] > 1
        n = [options[:batchrows],hidden.size].min
        arena[head.input*4,n*8192]=hidden[0...n].join
        Citron::Compute.check(Citron::Compute.run(ctx))
        n.times { |i| STDOUT.write(arena[head.output*4+i*vocab_size*4,vocab_size*4]) }
      else
        hidden.each do |x|
          arena[head.input*4,x.bytesize]=x
          Citron::Compute.check(Citron::Compute.run(ctx))
          STDOUT.write(arena[head.output*4,vocab_size*4])
        end
      end
    end
  ensure
    trace&.close
  end
end

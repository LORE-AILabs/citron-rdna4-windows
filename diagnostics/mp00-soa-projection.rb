#!/usr/bin/env ruby
# Explicit standalone gfx1201 diagnostic; never changes graph weights.
require 'optparse'
require 'tmpdir'
require 'json'
require_relative '../lib/citron/qwen4'
require_relative '../lib/citron/iq3_soa'
opts={rows:512,repeats:7}
parser=OptionParser.new do |o|
  o.banner='Usage: ruby diagnostics/mp00-soa-projection.rb --gpu INDEX --model FILE [--rows N --repeats N]'
  o.on('--gpu N',Integer) { |v| opts[:gpu]=v }
  o.on('--model FILE') { |v| opts[:model]=v }
  o.on('--rows N',Integer) { |v| opts[:rows]=v }
  o.on('--repeats N',Integer) { |v| opts[:repeats]=v }
end
parser.parse!
abort parser.to_s unless ARGV.empty? && opts[:gpu] && opts[:gpu]>=0 && opts[:model] && opts[:rows].between?(16,4096) && opts[:rows]%32==0 && opts[:repeats].between?(5,100)
model_path=File.expand_path(opts[:model])
Dir.chdir(File.expand_path('..',__dir__))
model=Citron::GGUF.new(model_path)
vk=Citron::Compute
weights=Citron::Weights
tables=File.binread('build/iq-tables.bin')
rng=Random.new(42)
tensors=model.tensors.values.select { |t| t.type=='IQ3_XXS' && t.dims.size==3 && t.dims[0]%256==0 && t.dims[1]>=32 }
abort 'no eligible IQ3_XXS expert tensors' if tensors.empty?
Dir.mktmpdir do |dir|
  shaders={}
  [128,256].each do |threads|
    [false,true].each do |soa|
      file=File.join(dir,"projection-#{threads}-#{soa}.spv")
      flags=["-DCITRON_MP00_THREADS=#{threads}"]
      flags << '-DCITRON_MP00_SOA' if soa
      system('glslc','--target-env=vulkan1.3','-O',*flags,'shaders/tile_matvec.comp','-o',file,exception:true)
      system('spirv-val','--target-env','vulkan1.3',file,exception:true)
      shaders[[threads,soa]]=File.binread(file)
    end
  end
  cases=0
  tensors.uniq { |t| t.dims.first(2) }.each do |t|
    k=t.dims[0]; n=[opts[:rows],t.dims[1]/32*32].min
    next unless Citron::IQ3SoA.aligned?(k,n,1)
    bytes=n*weights.row_size(t)
    raw=File.open(model.path,'rb') { |io| io.pread(bytes,t.offset) }
    abort 'short tensor read' unless raw.bytesize==bytes
    packed=Citron::IQ3SoA.pack(raw,k,n)
    abort 'inverse mismatch' unless Citron::IQ3SoA.unpack(packed,k,n)==raw
    # Same exact Q8 activations for every layout and geometry.
    q8=Array.new(k/32) do
      codes=rng.bytes(32)
      [0.01].pack('e')+codes+[codes.unpack('c*').sum].pack('l<')
    end.join
    qx=tables.bytesize/4
    weight=((qx+q8.bytesize/4+31)/32)*32
    out=weight+bytes/4
    refs={}
    [32,16,8].each do |width|
      [128,256].each do |threads|
        next unless n%(threads/width)==0
        [false,true].each do |soa|
          code=shaders.fetch([threads,soa])
          vk.open((out+n)*4,'build/prepare.spv',gpu_index:opts[:gpu],profile_decode:true) do |ctx,mem|
            device=vk.device_name(ctx)
            abort 'expected gfx1201/RX 9070' unless device.match?(/gfx1201|RX 9070/i)
            format=32+18+({8=>1024,16=>512,32=>0}.fetch(width))
            vk.check(vk.add_wave32_variant(ctx,code,code.bytesize,2,[format,0].pack('L2')))
            mem[0,tables.bytesize]=tables
            mem[qx*4,q8.bytesize]=q8
            if soa
              mem[weight*4,bytes]=packed
            else
              abort 'compact packing failed' unless weights.compact_tiles(18,raw,mem+weight*4,k,n).zero?
            end
            vk.check(vk.upload(ctx))
            params=[0,qx,out,k,weight,0,0,0,0,n]+[0]*6
            vk.record(ctx,1,params.pack('L16'),n/(threads/width))
            vk.output(ctx,out*4,n*4)
            vk.check(vk.finish(ctx))
            samples=[]
            (opts[:repeats]+2).times do |i|
              vk.check(vk.run(ctx))
              buf="\0"*8
              abort 'missing GPU timestamp' unless vk.last_times(ctx,buf,1)==1
              ms=buf.unpack1('d')
              abort 'invalid GPU timestamp' unless ms.finite? && ms.positive?
              actual=mem[out*4,n*4]
              abort 'nonfinite projection' unless actual.unpack('e*').all?(&:finite?)
              key=[width,threads]
              refs[key] ||= actual unless soa
              abort 'layout-only projection mismatch' unless actual==refs.fetch(key)
              samples << ms if i>=2
            end
            cases+=1
            puts JSON.generate(layout:soa ? 'L2' : 'L0',k:k,n:n,width:width,threads:threads,median_ms:samples.sort[samples.size/2],samples_ms:samples,parity:'exact_same_geometry',cache:'warm_repeated_projection')
          end
        end
      end
    end
  end
  abort 'no aligned projection cases executed' if cases.zero?
end

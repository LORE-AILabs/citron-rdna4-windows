#!/usr/bin/env ruby
# Explicit standalone gfx1201 diagnostic; never changes graph weights.
require 'optparse'
require 'tmpdir'
require 'json'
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
abort parser.to_s unless ARGV.empty? && opts[:gpu] && opts[:gpu]>=0 && opts[:model] && opts[:rows].between?(32,4096) && opts[:rows]%32==0 && opts[:repeats].between?(5,100)
# Do not inherit alternate graph profiling modes. Keep the memory guard.
%w[CITRON_PROFILE_PROMPT CITRON_PROFILE_VERIFY_WIDTH].each { |name| ENV.delete(name) }
ENV['CITRON_VRAM_GUARD_MIB']='512'
require_relative '../lib/citron/qwen4'
model_path=File.expand_path(opts[:model])
Dir.chdir(File.expand_path('..',__dir__))
model=Citron::GGUF.new(model_path)
vk=Citron::Compute
weights=Citron::Weights
tables=File.binread('build/iq-tables.bin')
rng=Random.new(42)
tensors=model.tensors.values.select { |t| t.type=='IQ3_XXS' && t.dims.size==3 && t.dims[0].positive? && t.dims[0]%256==0 && t.dims[1]>=32 && t.dims[2].positive? }
abort 'no eligible IQ3_XXS expert tensors' if tensors.empty?
Dir.mktmpdir do |dir|
  shaders={}
  [128,256].each do |threads|
    [false,true].each do |soa|
      file=File.join(dir,"projection-#{threads}-#{soa}.spv")
      flags=["-DCITRON_MP00_THREADS=#{threads}",'-DCITRON_MP00_DIAGNOSTIC']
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
      codes=Array.new(32) { rng.rand(-127..127) }.pack('c*')
      [0.01].pack('e')+codes+[codes.unpack('c*').sum].pack('l<')
    end.join
    # Independent GGML float dequantization oracle. Compare to the exact
    # quantized activation supplied to GPU, not the original float input.
    x=q8.bytes.each_slice(40).flat_map do |block|
      scale=block.first(4).pack('C*').unpack1('e')
      block[4,32].pack('C*').unpack('c*').map { |v| v*scale }
    end
    floats="\0".b*(k*4)
    decode=weights.decoder(t)
    stride=weights.row_size(t)
    expected=n.times.map do |row|
      decode.call(raw.byteslice(row*stride,stride),floats,k)
      floats.unpack('e*').zip(x).sum { |a,b| a*b }
    end
    norm=expected.sum { |v| v*v }
    abort 'invalid or degenerate reference' unless expected.all?(&:finite?) && norm.finite? && norm.positive?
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
            mem[out*4,n*4]=[0x7fc00000].pack('L<')*n
            vk.check(vk.upload(ctx))
            params=[0,qx,out,k,weight,0,0,0,0,n]+[0]*6
            vk.record(ctx,1,params.pack('L16'),n/(threads/width))
            vk.output(ctx,out*4,n*4)
            vk.check(vk.finish(ctx))
            samples=[]
            max_error=0.0
            (opts[:repeats]+2).times do |i|
              vk.check(vk.run(ctx))
              buf="\0"*8
              abort 'missing GPU timestamp' unless vk.last_times(ctx,buf,1)==1
              ms=buf.unpack1('d')
              abort 'invalid GPU timestamp' unless ms.finite? && ms.positive?
              actual=mem[out*4,n*4]
              values=actual.unpack('e*')
              abort 'nonfinite or unwritten projection' unless values.all?(&:finite?)
              error=Math.sqrt(values.zip(expected).sum { |a,b| (a-b)**2 }/norm)
              abort "GGML projection mismatch: relative L2 #{error}" unless error<0.002
              max_error=[max_error,error].max
              key=[width,threads]
              refs[key] ||= actual unless soa
              abort 'layout-only projection mismatch' unless actual==refs.fetch(key)
              samples << ms if i>=2
            end
            cases+=1
            puts JSON.generate(layout:soa ? 'L2' : 'L0',k:k,n:n,width:width,threads:threads,median_ms:samples.sort[samples.size/2],samples_ms:samples,relative_l2:max_error,parity:'exact_same_geometry',cache:'warm_repeated_projection')
          end
        end
      end
    end
  end
  abort 'no aligned projection cases executed' if cases.zero?
end

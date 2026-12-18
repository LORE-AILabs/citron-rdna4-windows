#!/usr/bin/env ruby
# Sequential, reproducible local sweep. No GPU required for --dry-run.
require 'optparse'
require 'json'
require 'open3'
require 'fileutils'
require 'digest'
require 'time'
require_relative '../lib/citron/tuning'
require_relative '../lib/citron/release_policy'

root = File.expand_path('..',__dir__)
opts = {contexts:[32768,65536,131072],batches:['auto','512','4096'],widths:[2,4,8],
        modes:%w[ordinary dflash],repeats:3,warmups:1,limit:512,seed:42,temperature:0.0,confidence:0.35}
parser = OptionParser.new do |o|
  o.banner = 'Usage: ruby diagnostics/rx9070-matrix.rb --model FILE --draft FILE --prompt FILE --gpu INDEX [options]'
  %i[model draft prompt drm_card output].each { |k| o.on("--#{k.to_s.tr('_','-')} PATH") { |v| opts[k] = File.expand_path(v) } }
  %i[gpu repeats warmups limit seed].each { |k| o.on("--#{k} N",Integer) { |v| opts[k] = v } }
  %i[temperature confidence].each { |k| o.on("--#{k} N",Float) { |v| opts[k] = v } }
  %i[contexts widths].each { |k| o.on("--#{k} LIST") { |v| opts[k] = v.split(',').map { |x| Integer(x,10) } } }
  %i[batches modes].each { |k| o.on("--#{k} LIST") { |v| opts[k] = v.split(',') } }
  o.on('--[no-]adaptive') { |v| opts[:adaptive] = v }
  o.on('--experimental') { opts[:experimental] = true }
  o.on('--dry-run') { opts[:dry_run] = true }
  o.on('--hash-models') { opts[:hash_models] = true }
  o.on('--memory-attribution') { opts[:memory_attribution] = true }
  o.on('--profile MODE',%w[full]) { |v| opts[:profile] = v }
end
begin
  parser.parse!
  raise ArgumentError, parser.to_s unless ARGV.empty? && opts[:model] && opts[:prompt] && opts[:gpu] && opts[:gpu]>=0
  raise ArgumentError, 'invalid contexts/repeats/warmups/limit' unless opts[:contexts].all?(&:positive?) && opts[:repeats]>0 && opts[:warmups]>=0 && opts[:limit]>0
  raise ArgumentError, 'invalid temperature' unless opts[:temperature].finite? && opts[:temperature]>=0
  raise ArgumentError, 'invalid modes' unless (opts[:modes]-%w[ordinary dflash]).empty? && !opts[:modes].empty?
  raise ArgumentError, '--draft required for dflash' if opts[:modes].include?('dflash') && !opts[:draft]
  if opts[:memory_attribution] && (opts[:modes].uniq != ['ordinary'] || opts[:experimental] || !opts[:drm_card])
    raise ArgumentError, '--memory-attribution requires ordinary non-experimental mode and --drm-card'
  end
  raise ArgumentError, 'empty sweep' if [:contexts,:batches,:widths].any? { |k| opts[k].empty? }
  batches = opts[:batches].map { |b| b=='auto' ? nil : Integer(b,10) }
  cases = opts[:contexts].uniq.product(batches.uniq,opts[:modes].uniq).flat_map do |ctx,batch,mode|
    (mode=='dflash' ? opts[:widths].uniq : [nil]).map do |width|
      effective = Citron::ReleasePolicy.configure!(context:ctx,batch:batch,draft:width ? opts[:draft] : nil,looped:nil,
        langfix:false,experimental:!!opts[:experimental],host:nil,allow_remote:false,env:ENV.to_h)
      tuning = Citron::Tuning.new(draft:width ? opts[:draft] : nil,prefill_batch:effective,
                        dflash2_width:width,dflash2_confidence:width ? opts[:confidence] : nil,
                        dflash2_adaptive:width ? opts[:adaptive] : nil)
      tuning.adaptive_for(opts[:temperature].zero?) if width
      args = ['bin/citron-bench',mode,'--model',opts[:model],'--prompt',opts[:prompt],'--gpu',opts[:gpu].to_s,
              '--context-size',ctx.to_s,'--limit',opts[:limit].to_s,'--seed',opts[:seed].to_s,'--temperature',opts[:temperature].to_s,'--vram']
      args << '--experimental' if opts[:experimental]
      args += ['--drm-card',opts[:drm_card]] if opts[:drm_card]
      args << '--memory-attribution' if opts[:memory_attribution]
      args += ['--prefill-batch',batch.to_s] if batch
      args += ['--draft',opts[:draft],'--dflash2-width',width.to_s,'--dflash2-confidence',opts[:confidence].to_s] if width
      args << (opts[:adaptive] ? '--dflash2-adaptive' : '--no-dflash2-adaptive') if width && opts.key?(:adaptive)
      args += ['--profile',opts[:profile]] if opts[:profile]
      {context:ctx,batch:batch||'auto',physical_batch:tuning.prefill_batch||'auto',mode:mode,width:width,args:args}
    end
  end
rescue OptionParser::ParseError, ArgumentError => e
  abort e.message
end

if opts[:dry_run]
  puts JSON.pretty_generate(cases)
  exit
end

# Verify prompt length before starting the matrix. This initializes the CPU tokenizer only.
require_relative '../lib/citron/native'
vocab = Citron::Vocab.open(opts[:model])
begin
  prompt_tokens = Citron::Vocab.tokens(vocab,File.binread(opts[:prompt])).size
ensure
  Citron::Vocab.close(vocab)
end
abort 'Prompt is empty' if prompt_tokens.zero?
cases.select! { |c| c[:context] >= prompt_tokens+opts[:limit] }
abort "No case fits #{prompt_tokens} prompt + #{opts[:limit]} output tokens" if cases.empty?

id = "#{Time.now.utc.strftime('%Y%m%dT%H%M%S')}-#{Process.pid}"
dir = opts[:output] || File.join(root,'build/rx9070-matrix',id)
abort "Output directory already exists: #{dir}" if File.exist?(dir)
FileUtils.mkdir_p(dir)
metadata = {options:opts,prompt_tokens:prompt_tokens,prompt_sha256:Digest::SHA256.file(opts[:prompt]).hexdigest,
            git:Open3.capture2('git','rev-parse','HEAD',chdir:root).first.strip,
            submodules:Open3.capture2('git','submodule','status',chdir:root).first,
            memory_env:ENV.to_h.slice('CITRON_MEMORY_TRACE','CITRON_KV_HOST_BACKING','CITRON_KV_HOST_POLICY','CITRON_KV_HOST_BUDGET_MIB','CITRON_HOST_STAGING','CITRON_VRAM_BUDGET_MIB','CITRON_VRAM_RESERVE_MIB','CITRON_VRAM_GUARD_MIB','CITRON_PROFILE_PROMPT','CITRON_PREFILL_MICROBATCH','CITRON_PREFILL_CHECKPOINT_TOKENS','CITRON_PREFILL_REUSABLE_TAILS','CITRON_RDNA4_DELTA_PARITY','CITRON_DFLASH_VERIFY','CITRON_RDNA4_PREFILL_DELTA','CITRON_RDNA4_PREFILL_BACKBONE','CITRON_RDNA4_PREFILL_ROUTED','CITRON_RDNA4_PREFILL_OPERANDS','CITRON_RDNA4_PREFILL_GRID','CITRON_PREFILL_SHORT_TAILS')}
shard2 = opts[:model].sub(/-00001-of-00002\.gguf\z/,'-00002-of-00002.gguf')
metadata[:files] = [opts[:model],shard2,opts[:draft]].compact.uniq.map do |path|
  entry = {path:File.realpath(path),size:File.size(path),mtime:File.mtime(path).utc.iso8601}
  entry[:sha256] = Digest::SHA256.file(path).hexdigest if opts[:hash_models]
  entry
end
File.write(File.join(dir,'metadata.json'),JSON.pretty_generate(metadata))
failures = 0
rows = []
File.open(File.join(dir,'runs.jsonl'),'w') do |jsonl|
  cases.each_with_index do |c,index|
    (opts[:warmups]+opts[:repeats]).times do |trial|
      label = "rx9070-#{id}-#{index}-#{trial}"
      args = c[:args]+['--label',label]
      out,err,status = Open3.capture3(*args,chdir:root)
      log = out+"\n"+err
      File.write(File.join(dir,label+'.log'),log)
      prefill = log[/prompt eval \d+ tokens in [\d.]+ s \(([\d.]+) tokens\/s\)/,1]
      decode = log[/decode ([\d.]+) emitted tokens\/s after first token/,1] ||
               log[/\d+ emitted, ([\d.]+) emitted tokens\/s/,1]
      emitted = log[/generated (\d+) tokens/,1] || log[/(\d+) emitted, [\d.]+ emitted tokens\/s/,1]
      acceptance = log.match(/(\d+) rounds, (\d+)\/(\d+) accepted/)
      memory_line = log.lines.find { |line| line.start_with?('citron board memory: ') }
      memory = JSON.parse(memory_line.delete_prefix('citron board memory: ')) if memory_line
      row = c.reject { |k,_| k==:args }.merge(command:args,trial:trial,warmup:trial<opts[:warmups],exit:status.exitstatus,emitted_tokens:emitted&.to_i,
        prefill_tps:prefill&.to_f,decode_tps:decode&.to_f,rounds:acceptance&.[](1)&.to_i,
        accepted:acceptance&.[](2)&.to_i,proposed:acceptance&.[](3)&.to_i,memory:memory,
        output:File.join(root,'build/iterate',label+'.txt'),engine_log:File.join(root,'build/iterate',label+'.log'))
      memory = nil
      row[:valid] = status.success? && !prefill.nil? && !decode.nil? && memory_line && row[:memory]['error'].nil?
      if opts[:memory_attribution]
        line = log.lines.find { |l| l.start_with?('citron r3 memory: ') }
        row[:r3] = line && JSON.parse(line.delete_prefix('citron r3 memory: '))
        row[:r3_evidence] = File.join(root,'build/iterate',label+'.r3')
        row[:valid] = row[:valid] && row.dig(:r3,'status') == 'REVIEW_REQUIRED'
      end
      failures += 1 unless row[:valid]
      rows << row
      jsonl.puts JSON.generate(row)
      jsonl.flush
      warn "#{label}: #{row[:valid] ? 'measured' : 'failed/incomplete'}"
    end
  end
end
median = ->(values) { a=values.sort; n=a.size; n.zero? ? nil : (a[(n-1)/2]+a[n/2])/2.0 }
summary = rows.reject { |r| r[:warmup] || !r[:valid] }.group_by { |r| r.values_at(:context,:batch,:mode,:width) }.map do |key,group|
  {context:key[0],batch:key[1],physical_batch:group.first[:physical_batch],mode:key[2],width:key[3],samples:group.size,
   prefill_median:median.call(group.map { |r| r[:prefill_tps] }),
   decode_median:median.call(group.map { |r| r[:decode_tps] }),
   prefill_range:group.map { |r| r[:prefill_tps] }.minmax,
   decode_range:group.map { |r| r[:decode_tps] }.minmax,
   emitted_tokens:group.map { |r| r[:emitted_tokens] },
   peak_vram_bytes:group.map { |r| r.dig(:memory,'peak_bytes','vram') }.compact.max,
   peak_gtt_bytes:group.map { |r| r.dig(:memory,'peak_bytes','gtt') }.compact.max}
end
File.write(File.join(dir,'summary.json'),JSON.pretty_generate(summary))
puts dir
exit(failures.zero? ? 0 : 1)

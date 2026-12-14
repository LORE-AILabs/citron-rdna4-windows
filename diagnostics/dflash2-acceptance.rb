#!/usr/bin/env ruby
# Physical acceptance of the frozen DFlash2 candidate. Only hashes and numeric
# measurements are exported. Do not run concurrently with another GPU engine.
require 'optparse'
require 'json'
require 'digest'
require 'open3'
require 'fileutils'
require 'tmpdir'
require 'time'
require 'net/http'
require 'rbconfig'
require_relative '../lib/citron/dflash_candidate'
P=Citron::DFlashCandidate
ROOT=File.expand_path('..',__dir__)
TEMPS=[0.7,1.0].freeze
PREFIXES=[41,8190].freeze
PHASES=%w[benchmark http sample profile all].freeze
opts={model:ENV['CITRON_MODEL'],draft:ENV['CITRON_DRAFT'],gpu:nil,context:65536,port:18083,
      repeats:5,samples:4096,limit:4096,phase:'benchmark',dry:false,
      output:File.expand_path("citron-dflash2-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}.out")}
parser=OptionParser.new do |o|
  o.banner='Usage: ruby diagnostics/dflash2-acceptance.rb --model FILE --draft FILE --long-prompt FILE --high-prompt FILE [options]'
  %i[model draft long_prompt high_prompt output drm_card].each { |k| o.on("--#{k.to_s.tr('_','-')} PATH") { |v| opts[k]=File.expand_path(v) } }
  %i[gpu context port repeats samples limit].each { |k| o.on("--#{k} N",Integer) { |v| opts[k]=v } }
  o.on('--phase PHASE',PHASES) { |v| opts[:phase]=v }
  o.on('--dry-run') { opts[:dry]=true }
end
begin
  parser.parse!
  raise ArgumentError,parser.to_s unless ARGV.empty? && opts.values_at(:model,:draft,:long_prompt).all?
  raise ArgumentError,'--high-prompt required for benchmark/http/all (freeze fixture before tests)' if %w[benchmark http all].include?(opts[:phase]) && !opts[:high_prompt]
  P.validate_context(opts[:context])
  raise ArgumentError,'invalid numeric options' unless opts[:repeats].between?(1,30) && opts[:samples].between?(1,100000) && opts[:limit].between?(2,8192) && opts[:port].between?(1024,65535) && (!opts[:gpu] || opts[:gpu]>=0)
rescue OptionParser::ParseError,ArgumentError=>e
  abort e.message
end
if opts[:dry]
  puts JSON.pretty_generate(phase:opts[:phase],modes:P::MODES,context:opts[:context],logical_batch:16384,physical_batch:4096,
    warmups:1,repeats:opts[:repeats],output_limit:opts[:limit],sample_draws_per_checkpoint_temperature:opts[:samples],
    sample_prefixes:PREFIXES,temperatures:TEMPS,gpu:opts[:gpu]||'auto',high_acceptance_gate:{min_repeats:5,min_emitted:4096,min_acceptance:0.8,median_tps:440},
    note:'No model, native library or GPU opened; high fixture must be frozen in advance.')
  exit
end
File.umask(0o077)
FileUtils.mkdir_p(File.dirname(opts[:output]))
report=File.open(opts[:output],File::WRONLY|File::CREAT|File::EXCL,0o600)
report.sync=true
private_dir=Dir.mktmpdir('citron-dflash2-private-')
# Native library diagnostics may contain model paths. Keep both native stdout
# and stderr private; explicit JSON report is the only uploadable output.
console=STDERR.dup
STDOUT.reopen(File.join(private_dir,'native.log'),'w')
STDERR.reopen(STDOUT)
STDOUT.sync=STDERR.sync=true
record=lambda { |kind, data={} | report.puts(JSON.generate({utc:Time.now.utc.iso8601,kind:kind}.merge(data))) }
progress=lambda { |message| console.puts(message) }
status='review_required'; stage='preflight'; issues=[]; results={}
%w[INT TERM].each { |s| Signal.trap(s) { raise Interrupt } }

def command(*args)
  out,_err,status=Open3.capture3(*args,chdir:ROOT)
  raise "command failed: #{args.first}" unless status.success?
  out
end

def board_card(path)
  cards=Dir.glob('/sys/class/drm/card*/device').select do |p|
    File.file?(File.join(p,'mem_info_vram_total')) && File.read(File.join(p,'vendor')).strip=='0x1002' &&
      Integer(File.read(File.join(p,'mem_info_vram_total')))>8*1024**3
  end
  if path
    dir=File.directory?(File.join(path,'device')) ? File.join(path,'device') : path
    matches=cards.select { |p| File.realpath(p)==File.realpath(dir) }
    raise 'selected DRM card not an eligible AMD discrete board' unless matches.size==1
    return matches.first
  end
  raise 'cannot uniquely select discrete AMD DRM card; pass --drm-card' unless cards.size==1
  cards.first
end

def memory(card)
  %w[vram_total vram_used gtt_used].to_h { |key| [key.to_sym,Integer(File.read(File.join(card,"mem_info_#{key}")))] }
end

def memory_monitor(card)
  m=memory(card)
  peak=m.dup; stop=false; error=nil
  t=Thread.new do
    until stop
      begin
        x=memory(card)
        x.each { |k,v| peak[k]=[peak[k],v].max }
      rescue StandardError=>e
        error=e.class.name; break
      end
      sleep 0.1
    end
  end
  value=yield
  stop=true
  t.join
  memory(card).each { |k,v| peak[k]=[peak[k],v].max }
  [value,peak.merge(min_free_bytes:m.fetch(:vram_total)-peak.fetch(:vram_used),error:error)]
ensure
  stop=true
  t&.join
end

def sampler(temp)
  Citron::Sampling.new(temperature:temp,top_k:20,top_p:0.95,min_p:0.0,presence_penalty:0.0,repetition_penalty:1.0)
end

def run_cache(cache, ids, limit, seed)
  stats=Citron::Server::Timings.new
  emitted=[]
  cache.generate(ids,limit,sampling:sampler(0),seed:seed,reuse:false,key:'frozen',timings:stats) do |id|
    stats.record_token; emitted<<id
  end
  [emitted,stats.to_h]
end

def raw_request(port,path,data=nil)
  http=Net::HTTP.new('127.0.0.1',port,nil)
  http.open_timeout=3; http.read_timeout=900
  response=data ? http.post(path,JSON.generate(data),{'Content-Type'=>'application/json'}) : http.get(path)
  raise "HTTP #{response.code}" unless response.code=='200'
  JSON.parse(response.body)
end

def with_server(mode,opts,log)
  # Refuse to connect to a different existing listener. Binding still must
  # succeed in the child; status checks and PID lifetime are verified.
  require 'socket'
  begin
    Socket.tcp('127.0.0.1',opts[:port],connect_timeout:1) { raise 'benchmark port already in use' }
  rescue Errno::ECONNREFUSED
  end
  argv=P.cli(mode,model:opts[:model],draft:opts[:draft],gpu:opts[:gpu],context:opts[:context],port:opts[:port])
  pid=Process.spawn(P.environment(mode),File.join(ROOT,'bin/citron'),*argv,chdir:ROOT,out:log,err:[:child,:out],pgroup:true)
  child=Process.detach(pid)
  deadline=Process.clock_gettime(Process::CLOCK_MONOTONIC)+120
  loop do
    raise 'server exited during startup' unless child.alive?
    begin
      models=raw_request(opts[:port],'/v1/models')
      break if models.fetch('data').any? { |x| x['id']=='qwen4-35b-a3b-rdna4' }
    rescue Errno::ECONNREFUSED,Errno::ECONNRESET,Net::OpenTimeout
    end
    raise 'server startup deadline exceeded' if Process.clock_gettime(Process::CLOCK_MONOTONIC)>deadline
    sleep 0.25
  end
  yield
ensure
  if child&.alive?
    begin
      Process.kill('TERM',-pid)
      unless child.join(15)
        Process.kill('KILL',-pid); child.join
      end
    rescue Errno::ESRCH
      child.join
    end
  end
end

begin
  Dir.chdir(ROOT)
  record.call('configuration',phase:opts[:phase],context:opts[:context],repeats:opts[:repeats],samples:opts[:samples],limit:opts[:limit],
    profile:P::BASE,temperature:0,seed:42,top_k:20,top_p:0.95,min_p:0,presence_penalty:0,repetition_penalty:1)
  raise 'tracked source must be clean' unless command('git','status','--porcelain','--untracked-files=no').empty?
  record.call('source',commit:command('git','rev-parse','HEAD').strip,
    submodules:command('git','submodule','status','--recursive').lines.map { |l| l.split.first },ruby:RUBY_VERSION,kernel:command('uname','-r').strip)
  command('ruby','diagnostics/check-public-history.rb')
  stage='gpu_selection'
  ds=P.devices(command('vulkaninfo','--summary'))
  opts[:gpu]=P.select_gpu(ds,opts[:gpu])
  card=board_card(opts[:drm_card]); idle=memory(card)
  record.call('gpu',index:opts[:gpu],device:ds.fetch(opts[:gpu]),idle_memory:idle)
  raise 'board is not idle; stop other GPU engines' if idle[:vram_used]>1024**3
  stage='weight_identity'
  raise 'first shard filename must end in -00001-of-00002.gguf' unless opts[:model].end_with?('-00001-of-00002.gguf')
  ple=opts[:model].sub(/-00001-of-00002\.gguf\z/,'-00002-of-00002.gguf')
  {target:opts[:model],ple:ple,draft:opts[:draft]}.each do |name,path|
    progress.call("Hashing #{name}...")
    hash=Digest::SHA256.file(path).hexdigest
    record.call('weight',name:name,sha256:hash,matched:hash==P::WEIGHTS[name])
    raise 'pinned weight mismatch' unless hash==P::WEIGHTS.fetch(name)
  end
  stage='native_load'
  P.apply!('ordinary')
  require_relative '../lib/citron/server'
  require_relative '../lib/citron/prompt_cache'
  model=Citron::GGUF.new(opts[:model]); vocab=Citron::Vocab.open(opts[:model])
  fixtures={}
  {long:opts[:long_prompt],high:opts[:high_prompt]}.each do |name,path|
    next unless path
    text=File.read(path,encoding:'UTF-8')
    raise 'invalid prompt encoding' unless text.valid_encoding?
    ids=Citron::Vocab.tokens(vocab,text)
    raise 'empty prompt' if ids.empty?
    raise 'fixture and output do not fit context' if %w[benchmark http all].include?(opts[:phase]) && ids.size+opts[:limit]>opts[:context]
    fixtures[name]={text:text,ids:ids}
    record.call('fixture',name:name,tokens:ids.size,bytes_sha256:Digest::SHA256.hexdigest(text),ids_sha256:P.hash_ids(ids),
      near_capacity:ids.size+opts[:limit]>=opts[:context]-2048)
  end
  if opts[:phase]=='all' || opts[:phase]=='benchmark'
    stage='token_id_benchmark'
    references={}; summaries={}
    # Match the EX05 ordinary experimental-prefill control, not ordinary beta defaults.
    P::MODES.each do |mode|
      P.apply!(mode)
      progress.call("Direct token benchmark: #{mode}")
      draft=mode=='ordinary' ? nil : opts[:draft]
      tuning=Citron::Tuning.new(draft:draft,prefill_batch:16384,**(draft ? {dflash2_width:8,dflash2_confidence:0.35,dflash2_adaptive:false} : {}))
      cache=Citron::PromptCache.new(model,vocab,opts[:context],draft:draft,gpu_index:opts[:gpu],sessions:1,ram_mib:4096,tuning:tuning)
      begin
        fixtures.each do |name,f|
          rows=[]
          (opts[:repeats]+1).times do |trial|
            ((ids,t),mem)=memory_monitor(card) { run_cache(cache,f[:ids],opts[:limit],42) }
            reference=references[name]
            references[name]=ids.dup if mode=='ordinary' && !reference
            parity=P.token_parity(references.fetch(name),ids)
            row={mode:mode,fixture:name,trial:trial,warmup:trial.zero?,output_tokens:ids.size,
              input_tokens:f[:ids].size,cached_tokens:t.fetch(:cache_n),prefill_tps:t.fetch(:prompt_per_second),
              decode_tps:t.fetch(:predicted_per_second),parity:parity,ids_sha256:P.hash_ids(ids),
              acceptance:t.dig(:speculation,:acceptance),speculation:t[:speculation],memory:mem}
            record.call('direct_trial',row)
            raise 'greedy token ID divergence' unless parity
            raise 'incorrect cache state' unless row[:cached_tokens]==0 && t.fetch(:prompt_n)==f[:ids].size
            raise 'memory guard evidence failed' if mem[:error] || mem.fetch(:min_free_bytes)<512*1024**2
            raise 'speculation not exercised' if draft && t.dig(:speculation,:proposed).to_i.zero?
            if ids.size<2 || !row[:decode_tps].finite? || row[:decode_tps]<=0
              raise 'insufficient emitted tokens for decode timing'
            end
            rows<<row unless trial.zero?
            progress.call("#{mode}/#{name} #{trial}: #{ids.size} tokens, #{row[:decode_tps].round(2)} tok/s")
          end
          result=P.benchmark_summary(rows,limit:opts[:limit],repeats:opts[:repeats],high:name==:high && mode=='pf08')
          result[:median_prefill_tps]=P.median(rows.map { |r| r[:prefill_tps] })
          record.call('direct_summary',result.merge(mode:mode,fixture:name))
          summaries[[mode,name]]=result
          issues<<'fixture ended before generation cap; sustained benchmark incomplete' unless result[:full_length]
        end
      ensure
        cache.close
      end
    end
    results[:direct_440]=summaries.fetch(['pf08',:high])[:sustained_440]
    issues<<'direct sustained 440 gate not met' unless results[:direct_440]
  end
  if opts[:phase]=='all' || opts[:phase]=='http'
    stage='http_benchmark'
    # Validate the actual HTTP timing boundary of the historical 440 tok/s segment.
    references={}; summaries={}
    %w[ordinary pf08].each do |mode|
      progress.call("HTTP benchmark: #{mode}")
      with_server(mode,opts,File.join(private_dir,"#{mode}-http.log")) do
        fixtures.each do |name,f|
          rows=[]
          (opts[:repeats]+1).times do |trial|
            request={model:'qwen4-35b-a3b-rdna4',prompt:f[:text],temperature:0,seed:42,max_tokens:opts[:limit],
              top_k:20,top_p:0.95,min_p:0,presence_penalty:0,repetition_penalty:1,cache_prompt:false,stream:false}
            response,mem=memory_monitor(card) { raw_request(opts[:port],'/v1/completions',request) }
            choice=response.fetch('choices').first; usage=response.fetch('usage'); t=response.fetch('timings')
            identity=[Digest::SHA256.hexdigest(choice.fetch('text')),usage.fetch('completion_tokens'),choice.fetch('finish_reason')]
            references[name] ||= identity if mode=='ordinary'
            parity=references.fetch(name)==identity
            row={mode:mode,fixture:name,trial:trial,warmup:trial.zero?,output_tokens:usage.fetch('completion_tokens'),
              cached_tokens:t.fetch('cache_n'),input_tokens:usage.fetch('prompt_tokens'),prefill_tps:t.fetch('prompt_per_second'),
              decode_tps:t.fetch('predicted_per_second'),parity:parity,text_sha256:identity.first,finish:identity.last,
              acceptance:t.dig('speculation','acceptance'),speculation:t['speculation'],memory:mem}
            record.call('http_trial',row)
            raise 'HTTP rendered-output mismatch' unless parity
            raise 'HTTP finish reason mismatch' if row[:output_tokens]==opts[:limit] && row[:finish]!='length'
            raise 'HTTP cache or token count mismatch' unless row[:cached_tokens]==0 && row[:input_tokens]==f[:ids].size && t.fetch('prompt_n')==f[:ids].size
            raise 'HTTP memory guard evidence failed' if mem[:error] || mem.fetch(:min_free_bytes)<512*1024**2
            raise 'HTTP speculation not exercised' if mode=='pf08' && t.dig('speculation','proposed').to_i.zero?
            raise 'insufficient HTTP timing' unless row[:output_tokens]>=2 && row[:decode_tps].finite? && row[:decode_tps]>0
            state=raw_request(opts[:port],'/api/status')
            raise 'HTTP graph not ready or server busy' unless state['graph_ready']==true && state['busy']==false && state['draft_enabled']==(mode=='pf08') && state['last_outcome']=='completed'
            rows<<row unless trial.zero?
            progress.call("HTTP #{mode}/#{name} #{trial}: #{row[:output_tokens]} tokens, #{row[:decode_tps].round(2)} tok/s")
          end
          result=P.benchmark_summary(rows,limit:opts[:limit],repeats:opts[:repeats],high:name==:high && mode=='pf08')
          # HTTP uses text hash, not token IDs. Keep the label explicit.
          result[:rendered_parity]=result.delete(:token_parity)
          result[:median_prefill_tps]=P.median(rows.map { |r| r[:prefill_tps] })
          record.call('http_summary',result.merge(mode:mode,fixture:name))
          summaries[[mode,name]]=result
          issues<<'HTTP fixture ended before generation cap' unless result[:full_length]
        end
        stage='http_api_smoke'
        smoke_out,smoke_err,smoke_status=Open3.capture3(RbConfig.ruby,File.join(ROOT,'diagnostics/rx9070-api-smoke.rb'),
          "http://127.0.0.1:#{opts[:port]}")
        File.write(File.join(private_dir,"#{mode}-api-smoke.log"),smoke_out+smoke_err)
        record.call('http_api_smoke',mode:mode,passed:smoke_status.success?)
        raise 'API cache/stream/edit/rewind smoke failed' unless smoke_status.success?
        stage='http_benchmark'
      end
    end
    results[:http_440]=summaries.fetch(['pf08',:high])[:sustained_440]
    issues<<'HTTP sustained 440 gate not met' unless results[:http_440]
  end
  if opts[:phase]=='all' || opts[:phase]=='sample'
    stage='sampled_device_distribution'
    P.apply!('pf08')
    ids=fixtures.fetch(:long).fetch(:ids)
    raise 'sample fixture too short for fixed checkpoints' unless ids.size>PREFIXES.max && opts[:context]>PREFIXES.max+8
    draft=Citron::DraftGraph.new(opts[:draft],8,target:model)
    lifetime=Citron::Compute::Lifetime.new
    verdicts=[]
    begin
      Citron::Qwen4Verifier.open(model,opts[:context],gpu_index:opts[:gpu],batch:4096,prompt_tokens:nil,split_ffn:false,
        candidates:20,sampling:sampler(0.7),taps:draft.taps,device_features:true,lifetime:lifetime,
        draft_arena_bytes:draft.device_arena_bytes,draft_host_bytes:draft.host_selector_bytes) do |target|
        draft.run(buffers:target.draft_buffers,lifetime:lifetime) do |d|
          PREFIXES.each do |prefix|
            anchor=ids.fetch(prefix)
            raise 'fixed anchor is EOG; supply another predeclared long fixture' if Citron::Vocab.eog?(vocab,anchor)
            target.rewind(0,nil); d.rewind(nil)
            target.prefill(ids.first(prefix)) do |pos,n|
              Citron::PrefillPolicy.draft_chunks(pos,n,prefix).each { |at,count,source| d.inject(at,count,source_row:source) }
            end
            target_state=target.snapshot; draft_state=d.snapshot
            # Conditional reference: real scalar target row AFTER the fixed anchor.
            scalar=target.step(anchor)
            target.rewind(prefix,target_state)
            TEMPS.each_with_index do |temp,ti|
              sampling=sampler(temp)
              map_id=lambda { |id| Citron::Vocab.eog?(vocab,id) ? -1 : id }
              expected=Hash.new(0.0)
              sampling.after_token(anchor).target(scalar).each { |id,p| expected[map_id.call(id)]+=p }
              counts=Hash.new(0); proposed=accepted=0
              _,mem=memory_monitor(card) do
                opts[:samples].times do |trial|
                  target.rewind(prefix,target_state); d.rewind(draft_state)
                  # An explicit independent seed for each checkpoint/temperature/trial.
                  seed=1000003+prefix*100003+ti*200003+trial
                  emitted=[]
                  round=Citron::DFlash2.decode(target,d,vocab,anchor,2,opts[:context],8,sampling,Random.new(seed),
                    Random.new(seed ^ 0x85ebca6b),0.35,nil) { |id| emitted<<id }
                  raise 'invalid sampled anchor/length' unless emitted.first==anchor && emitted.size.between?(1,2)
                  counts[emitted.size==2 ? map_id.call(emitted.last) : -1]+=1
                  proposed+=round[2]; accepted+=round[3]
                  progress.call("sample prefix=#{prefix} temp=#{temp} #{trial+1}/#{opts[:samples]}") if (trial+1)%256==0
                end
              end
              raise 'sample memory guard evidence failed' if mem[:error] || mem.fetch(:min_free_bytes)<512*1024**2
              stats=P.distribution(counts,expected)
              if proposed.zero? || accepted.zero?
                stats[:status]='inconclusive' unless stats[:status]=='fail'
                stats[:reason]='draft acceptance not exercised'
              end
              record.call('sample_distribution',stats.merge(prefix:prefix,temperature:temp,proposed:proposed,accepted:accepted,memory:mem))
              raise 'sampled device distribution mismatch' if stats[:status]=='fail'
              verdicts<<stats[:status]
            end
          end
        end
      end
    ensure
      lifetime.close
    end
    results[:sampled_device]=verdicts.all? { |v| v=='pass' }
    issues<<'sampled device equivalence inconclusive' unless results[:sampled_device]
  end
  if opts[:phase]=='profile'
    stage='target_verifier_profile'
    # Isolate timestamp instrumentation from measured throughput; PF08 is off
    # because the verifier's scalar reference uses split FFN.
    profile_env=P.environment('fixed').merge('CITRON_PROFILE_VERIFY_WIDTH'=>'8')
    out,err,ps=Open3.capture3(profile_env,RbConfig.ruby,File.join(ROOT,'diagnostics/bench-qwen4-verifier'),
      '--gpu',opts[:gpu].to_s,'--context-size',opts[:context].to_s,'--prefill-batch','4096','--audit-all',opts[:model],opts[:long_prompt])
    File.write(File.join(private_dir,'verifier-profile.log'),out+err)
    lines=(out+err).lines.map(&:strip).select do |l|
      l.match?(/\A(?:width [1-8] [A-Za-z0-9_.:+ -]{1,70} [0-9.]+ ms|width [1-8] checkpoint \+ verification [0-9.]+ ms, restore [0-9.]+ ms, all-accepted ceiling [0-9.]+ tokens\/s|[0-9]+ accepted-prefix cases matched sequential candidate rows and full next-token logits|partial accepted-prefix restore median [0-9.]+ ms)\z/)
    end
    record.call('verifier_profile',passed:ps.success?,evidence:lines)
    raise 'target verifier profile parity failed' unless ps.success?
    results[:profile]=true
  end
  # This runner verifies selected gates only; promotion still requires near-limit
  # profiles and integration/lifecycle evidence reviewed on the candidate.
  status='review_required'
  record.call('summary',status:status,results:results,issues:issues.uniq,scope:'selected candidate gates; no automatic beta promotion')
  progress.call('REVIEW_REQUIRED: upload the report; inspect results and remaining gates.')
rescue Interrupt
  status='interrupted'; record.call('summary',status:status,stage:stage,results:results)
  progress.call('Interrupted; partial report retained.')
rescue StandardError=>e
  status='blocked'; STDERR.puts(e.full_message(highlight:false))
  # Never copy untrusted paths/prompts/error strings into the report.
  safe=e.message.match?(/\A(?:HTTP [0-9]{3}|[a-zA-Z0-9 -]{1,100}(?:mismatch|divergence|failed|not exercised|not idle|too short|in use|not ready or server busy|exceeded|dirty|must be clean|do not fit context|timing|draws))\z/) ? e.message : nil
  record.call('summary',status:status,stage:stage,error_class:e.class.name,reason:safe,results:results)
  progress.call("BLOCKED at #{stage}: inspect private diagnostics (#{e.class}).")
ensure
  Citron::Vocab.close(vocab) if defined?(vocab) && vocab
  report.close
  progress.call("Report: #{opts[:output]}")
  progress.call("Private logs: #{private_dir}")
end
exit(status=='blocked' ? 1 : status=='interrupted' ? 130 : 2)

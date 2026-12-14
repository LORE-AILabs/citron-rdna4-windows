#!/usr/bin/env ruby
# EX06 local validation. Standard library only until a model worker starts.
require 'json'
require 'optparse'
require 'open3'
require 'fileutils'
require 'digest'
require 'rbconfig'
require 'time'

module EX06
  ROOT = File.expand_path(ENV.fetch('CITRON_ROOT', File.expand_path('..', __dir__)))
  MIB = 1024**2
  module_function

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def hash_ids(ids) = Digest::SHA256.hexdigest(ids.pack('L<*'))
  def fixture(vocab, length)
    seed = Citron::Vocab.tokens(vocab, "The following is a deterministic technical document. A request has a unique identifier, a timestamp, an input, and a result. Preserve the order of records and check the boundary conditions.\n")
    raise 'empty tokenizer fixture' if seed.empty? || length <= 0
    seed.cycle.take(length)
  end

  def worker(o)
    require File.join(ROOT,'lib/citron/generation')
    require File.join(ROOT,'lib/citron/prompt_cache')
    model = Citron::GGUF.new(o.fetch('model'))
    ctx, batch, width, count = o.values_at('context','batch','width','count')
    Citron::Generation.validate_model(model,ctx)
    vocab = Citron::Vocab.open(o.fetch('model'))
    draft_path = o['mode']=='dflash' ? o.fetch('draft') : nil
    sampling = Citron::Sampling.new(temperature:o.fetch('temperature'),top_k:20,presence_penalty:0.0,repetition_penalty:1.0)
    tuning = Citron::Tuning.new(draft:draft_path,prefill_batch:batch,dflash2_width:draft_path ? width : nil,
      dflash2_confidence:draft_path ? 0.0 : nil,dflash2_adaptive:draft_path ? false : nil)
    raise 'physical batch substitution' unless tuning.prefill_batch==batch
    if o['kind']=='generate'
      ids = fixture(vocab,count)
      limit = o.fetch('limit')
      cache = Citron::PromptCache.new(model,vocab,ctx,draft:draft_path,gpu_index:o.fetch('gpu'),sessions:1,ram_mib:0,tuning:tuning)
      generated=[]; started=clock; first=nil
      cache.generate(ids,limit,sampling:sampling,seed:42,reuse:false) do |id|
        first ||= clock
        generated << id
      end
      finished=clock
      return {kind:'generate',prompt_tokens:ids.size,output_tokens:generated.size,requested_output:limit,
        fixture_sha256:hash_ids(ids),token_sha256:hash_ids(generated),first_token_seconds:first && first-started,
        decode_tps:generated.size>1 && finished>first ? (generated.size-1)/(finished-first) : nil,
        wall_seconds:finished-started,full_output:generated.size==limit}
    end
    ids = fixture(vocab,count+16)
    draft = Citron::DraftGraph.new(draft_path,width,target:model) if draft_path
    life = Citron::Compute::Lifetime.new
    hist=Hash.new(0); result=nil; started=clock
    reusable = batch>=16384 || (batch>=4096 && ENV['CITRON_PREFILL_REUSABLE_TAILS']=='1')
    Citron::Qwen4Verifier.open(model,ctx,gpu_index:o.fetch('gpu'),batch:batch,candidates:20,sampling:sampling,
      ordinary:!draft,device_features:true,taps:draft ? draft.taps : [],prompt_tokens:reusable ? nil : count,
      lifetime:life,draft_arena_bytes:draft ? draft.device_arena_bytes : 0,draft_host_bytes:draft ? draft.host_selector_bytes : 0) do |v|
      prefill_start=clock
      v.prefill(ids.first(count)) { |_,n| hist[n]+=1 }
      prefill_seconds=clock-prefill_start
      raise 'prefill count/dispatch mismatch' unless v.position==count && v.tokens==ids.first(count) && hist.sum { |n,k| n*k }==count && hist[batch]>0
      snap=v.snapshot
      wanted=ids.slice(count,16)
      if draft
        # Use a rejected suffix with different tokens. Compare accepted rows,
        # subsequent full logits and state with sequential replay.
        vocab_size=model.tensors.fetch('output.weight').dims.last
        alternative=wanted.first(3)+wanted.last(5).map { |id| (id+1)%vocab_size }
        block=v.verify(alternative)
        v.commit(3,defer:true)
        correction=v.step(wanted[3]); raw=v.audit_logits
        v.rewind(count,snap)
        sequential=wanted.first(4).map { |id| v.step(id) }
        raise 'speculative accepted-prefix candidate mismatch' unless block.first(3)==sequential.first(3) && correction==sequential.last
        raise 'speculative rollback raw-logit mismatch' unless raw==v.audit_logits
        # Check rejection of the entire block and state restoration too.
        v.rewind(count,snap)
        v.verify(alternative); v.commit(0)
        replay=wanted.first(4).map { |id| v.step(id) }
        raise 'zero-accept rollback mismatch' unless replay==sequential && raw==v.audit_logits
        rows=replay+wanted.drop(4).map { |id| v.step(id) }
        last_raw=Digest::SHA256.hexdigest(v.audit_logits)
      else
        sequential=wanted.first(8).map { |id| v.step(id) }
        v.rewind(count,snap)
        replay=wanted.first(8).map { |id| v.step(id) }
        raise 'ordinary rewind mismatch' unless sequential==replay
        rows=replay+wanted.drop(8).map { |id| v.step(id) }
      end
      raise 'committed history mismatch' unless v.position==count+16 && v.tokens==ids
      boundary=v.position==ctx
      if boundary
        begin
          v.step(wanted.last)
          raise 'context overflow was accepted'
        rescue RangeError
          raise 'overflow changed committed history' unless v.position==ctx && v.tokens==ids
        end
      end
      result={kind:'probe',prompt_tokens:count,final_position:v.position,context_boundary:boundary,
        physical_batch:batch,dispatch_widths:hist,fixture_sha256:hash_ids(ids),candidate_sha256:Digest::SHA256.hexdigest(rows.join),
        raw_logits_sha256:last_raw,top1_ids:rows.map { |row| row.unpack1('L<') },prefill_tps:count/prefill_seconds,
        wall_seconds:clock-started,rollback:'passed'}
    end
    result
  ensure
    cache&.close
    life&.close
    Citron::Vocab.close(vocab) if vocab
  end

  def cases(o)
    o[:contexts].product(o[:batches],o[:modes],o[:placements]).map do |ctx,batch,mode,placement|
      {context:ctx,batch:batch,mode:mode,placement:placement,
       count:o[:stage]!='smoke' ? ctx-16 : [ctx-16,batch*2+3].min}
    end
  end

  def env_for(o, placement)
    # Clear all inherited Citron tuning to ensure reproducible comparisons.
    env=ENV.keys.grep(/\ACITRON_/).to_h { |k| [k,nil] }
    env.merge!('CITRON_ROOT'=>ROOT,'CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>o[:vram].to_s,
      'CITRON_VRAM_GUARD_MIB'=>o[:reserve].to_s,'CITRON_VRAM_RESERVE_MIB'=>o[:reserve].to_s,
      'CITRON_KV_HOST_BACKING'=>placement=='resident' ? '0' : '1',
      'CITRON_KV_HOST_POLICY'=>placement=='minimum' ? 'minimum' : 'all',
      'CITRON_KV_HOST_BUDGET_MIB'=>o[:host].to_s,'CITRON_MEMORY_TRACE'=>'1',
      'CITRON_RDNA4_DELTA_PARITY'=>'1','CITRON_RDNA4_PREFILL_DELTA'=>'wave2',
      'CITRON_PREFILL_REUSABLE_TAILS'=>'1','CITRON_PREFILL_CHECKPOINT_TOKENS'=>'0',
      'CITRON_PROFILE_PREFILL_PHASES'=>'1')
    env
  end

  def gpu_device_lost?(stderr)
    /VK_ERROR_DEVICE_LOST|Vulkan returned -4\b|context is lost|guilty of a hard recovery/i.match?(stderr.to_s)
  end

  def execute(o, env, cmd, label, gpu: false)
    started=clock; peak={}; baseline={}; sample_error=nil; sampler=nil
    if gpu
      counters=%w[vram gtt].to_h { |k| [k,File.join(o[:card],'device',"mem_info_#{k}_used")] }
      counters.select! { |_,p| File.readable?(p) }
      raise 'VRAM counter unavailable' unless counters.key?('vram')
      baseline=counters.transform_values { |p| Integer(File.read(p)) }; peak=baseline.dup
      sampler=Thread.new do
        loop do
          counters.each { |k,p| peak[k]=[peak[k],Integer(File.read(p))].max }
          sleep 0.05
        end
      rescue StandardError => e
        sample_error=e.class.to_s
      end
    end
    out,err,status=Open3.capture3(env,'timeout','--signal=TERM','--kill-after=15s',o[:timeout].to_s,*cmd,chdir:ROOT)
    File.write(File.join(o[:output],label+'.stdout'),out)
    File.write(File.join(o[:output],label+'.log'),err)
    sampler&.kill&.join
    sampler=nil
    data=JSON.parse(out) rescue nil
    if data.is_a?(Hash) && data['kind']=='generate'
      line=err.lines.reverse.find { |l| l.start_with?('citron prefill phases:') }
      data['dispatch_widths']=line && line[/batches=\{([^}]+)\}/,1].to_s.scan(/(\d+)=>(\d+)/).to_h.transform_values(&:to_i)
    end
    {exit:status.exitstatus,success:status.success?,wall_seconds:clock-started,data:data,
     baseline_bytes:baseline,peak_bytes:peak,memory_sample_error:sample_error,
     fatal_gpu:gpu && gpu_device_lost?(err),
     log:label+'.log',error_tail:status.success? ? nil : err.lines.last(12).join}
  ensure
    sampler&.kill&.join
  end

  # The sampler uses string keys from %w[vram gtt]. Keep the check
  # consistent with the sampler and JSON reports. Fail closed on missing data.
  def vram_reserve_error(peak_bytes, board_total, reserve_mib)
    peak = peak_bytes['vram']
    unless peak.is_a?(Integer) && peak >= 0 && board_total.is_a?(Integer) && board_total > 0 && reserve_mib.is_a?(Integer) && reserve_mib >= 512
      return 'missing or invalid sampled board VRAM evidence'
    end
    ceiling = board_total - reserve_mib*MIB
    return 'invalid board VRAM reserve' if ceiling < 0
    if peak > ceiling
      return "sampled board VRAM exceeded the required reserve: peak=#{peak} ceiling=#{ceiling} bytes"
    end
    nil
  end

  def options(argv, env: ENV)
    o={stage:'full',model:env['MODEL'],draft:env['DRAFT'],gpu:env['GPU'] && Integer(env['GPU'],10),card:env['CARD'],
       modes:%w[ordinary dflash],placements:%w[resident minimum],vram:16304,reserve:768,host:4096,
       width:8,temperature:0.0,timeout:7200,outputs:[256],repeats:1}
    parser=OptionParser.new do |p|
      p.banner='Usage: ruby diagnostics/ex06-validate.rb --model FILE --draft FILE --gpu INDEX --drm-card /sys/class/drm/cardN [options]'
      p.on('--stage STAGE',%w[plan smoke full]) { |v| o[:stage]=v }
      %i[model draft output].each { |k| p.on("--#{k} PATH") { |v| o[k]=File.expand_path(v) } }
      p.on('--drm-card PATH') { |v| o[:card]=File.expand_path(v) }
      %i[gpu width timeout repeats].each { |k| p.on("--#{k} N",Integer) { |v| o[k]=v } }
      %i[vram reserve host].each { |k| p.on("--#{k}-mib N",Integer) { |v| o[k]=v } }
      %i[contexts batches outputs].each { |k| p.on("--#{k} LIST") { |v| o[k]=v.split(',').map { |x| Integer(x,10) }.uniq } }
      %i[modes placements].each { |k| p.on("--#{k} LIST") { |v| o[k]=v.split(',').uniq } }
      p.on('--temperature N',Float) { |v| o[:temperature]=v }
      p.on('--build') { o[:build]=true }
      p.on('--generation-only', 'Skip the already validated boundary probe and its plan') { o[:generation_only]=true }
      p.on('--hash-models') { o[:hash_models]=true }
      p.on('--dry-run') { o[:dry]=true }
    end
    parser.parse!(argv)
    raise ArgumentError,'--generation-only requires --stage full' if o[:generation_only] && o[:stage]!='full'
    o[:contexts] ||= o[:stage]=='smoke' ? [65536] : [65536,131072,262144]
    o[:batches] ||= o[:stage]=='plan' ? [512,1024,4096,8192,16384] : o[:stage]=='smoke' ? [4096] : [4096,8192,16384]
    o[:outputs]=[32] if o[:stage]=='smoke' && o[:outputs]==[256]
    raise ArgumentError,parser.to_s unless argv.empty? && o[:model] && (!o[:modes].include?('dflash') || o[:draft])
    raise ArgumentError,'invalid cases or budgets' unless o[:modes].any? && (o[:modes]-%w[ordinary dflash]).empty? && o[:placements].any? && (o[:placements]-%w[resident minimum all]).empty? && o[:contexts].any? && (o[:contexts]-[65536,131072,262144]).empty? && o[:batches].any? && (o[:batches]-[512,1024,4096,8192,16384]).empty? && o[:outputs].any? && o[:outputs].all? { |n| n.between?(2,4096) } && o[:reserve]>=512 && o[:vram]>o[:reserve] && o[:host]>0 && o[:timeout]>0 && o[:repeats]>0 && [2,4,8].include?(o[:width]) && o[:temperature].finite? && o[:temperature]>=0
    raise ArgumentError,'explicit GPU index and DRM card required for hardware stages' unless o[:stage]=='plan' || (o[:gpu] && o[:gpu]>=0 && o[:card])
    o
  end

  def run(o)
    if o[:dry]
      puts JSON.pretty_generate(stage:o[:stage],cases:cases(o),outputs:o[:outputs],repeats:o[:repeats],generation_only:!!o[:generation_only],note:'No model, native code or GPU opened')
      return 0
    end
    raise 'run from Citron checkout (or set CITRON_ROOT)' unless File.file?(File.join(ROOT,'diagnostics/ex06-plan.rb'))
    o[:model]=File.expand_path(o[:model]); o[:draft]=File.expand_path(o[:draft]) if o[:draft]
    shard=o[:model].sub(/-00001-of-00002\.gguf\z/,'-00002-of-00002.gguf')
    raise 'expected first shard of a two-shard model' if shard==o[:model]
    files=[o[:model],shard,o[:draft]].compact
    files.each { |p| raise "missing model file: #{File.basename(p)}" unless File.file?(p) }
    if o[:stage]!='plan'
      dev=File.join(o[:card],'device')
      raise 'DRM card must be AMD' unless File.read(File.join(dev,'vendor')).strip=='0x1002'
      raise 'DRM card must expose GTT and VRAM counters' unless %w[vram gtt].all? { |k| File.readable?(File.join(dev,"mem_info_#{k}_used")) }
      o[:board_total]=Integer(File.read(File.join(dev,'mem_info_vram_total')))
      raise 'VRAM budget exceeds board total' if o[:vram]*MIB>o[:board_total]
      raise 'idle board usage already violates reserve' if Integer(File.read(File.join(dev,'mem_info_vram_used')))>o[:board_total]-o[:reserve]*MIB
    end
    o[:card]=File.expand_path(o[:card]) if o[:card]
    o[:output] ||= File.join(ROOT,'build',"ex06-validation-#{Time.now.utc.strftime('%Y%m%dT%H%M%S')}-#{Process.pid}")
    raise 'output directory already exists' if File.exist?(o[:output])
    FileUtils.mkdir_p(o[:output]); rows=[]; comparisons=[]; blocked=false; failed=false
    File.open(File.join(o[:output],'ex06-validation.out'),'w') do |report|
      report.sync=true
      emit=lambda do |row|
        report.puts(JSON.generate(row)); puts JSON.generate(row)
      end
      emit.call(event:'metadata',revision:Open3.capture2('git','rev-parse','HEAD',chdir:ROOT).first.strip,
        stage:o[:stage],budgets:o.values_at(:vram,:reserve,:host),width:o[:width],temperature:o[:temperature],
        validator_version:5,generation_only:!!o[:generation_only],source_sha256:%w[lib/citron/memory_plan.rb lib/citron/long_context_prefill.rb lib/citron/qwen4_verifier.rb].to_h { |path|
          full=File.join(ROOT,path); [path,File.file?(full) ? Digest::SHA256.file(full).hexdigest : nil] },
        validator_sha256:Digest::SHA256.file(__FILE__).hexdigest,gpu:o[:gpu],drm_card:o[:card],board_vram_total_bytes:o[:board_total],
        board_vram_ceiling_bytes:o[:board_total] && o[:board_total]-o[:reserve]*MIB,
        files:files.map { |p| {name:File.basename(p),bytes:File.size(p),sha256:o[:hash_models] ? Digest::SHA256.file(p).hexdigest : nil} })
      if o[:build]
        build=execute(o,env_for(o,'resident').transform_values { |_| nil },['rake','release_check'],'build')
        emit.call(event:'build',**build.reject { |k,_| k==:data })
        unless build[:success]
          emit.call(event:'summary',status:'FAIL',stage:o[:stage],release_certified:false,reason:'build failed')
          return 1
        end
      end
      gpu_fault=catch(:gpu_fault) do
        cases(o).each do |c|
          label=c.values_at(:mode,:context,:batch,:placement).join('-'); env=env_for(o,c[:placement]); draft=c[:mode]=='dflash' ? ['--draft',o[:draft]] : []
          planner=[RbConfig.ruby,'diagnostics/ex06-plan.rb','--model',o[:model],*draft,'--context-size',c[:context].to_s,
            '--prefill-batch',c[:batch].to_s,'--dflash2-width',o[:width].to_s,'--candidates','20','--prompt-tokens',c[:count].to_s]
          unless o[:generation_only]
            plan=execute(o,env,planner,label+'-plan')
            good=plan[:success] && plan[:data].is_a?(Hash) && plan[:data]['physical_batch']==c[:batch]
            expected_rejection=!good && plan[:error_tail].to_s.match?(/exceeds budget|exceeds explicit host K\/V budget|insufficient eligible K\/V|arena limit|storage buffer limit|temporary layout/)
            status=good ? 'PASS' : expected_rejection ? 'BLOCKED' : 'FAIL'
            emit.call(event:'plan',**c,status:status,**plan)
            unless good
              blocked ||= expected_rejection; failed ||= !expected_rejection; next
            end
          end
          next if o[:stage]=='plan'
          tasks=o[:generation_only] ? [] : [{kind:'probe',count:c[:count]}]
          o[:outputs].each do |n|
            o[:repeats].times do |trial|
              tasks << {kind:'generate',count:o[:stage]=='full' ? c[:context]-n : c[:count],limit:n,trial:trial}
            end
          end
          tasks.each do |task|
            work=c.merge(task).merge(model:o[:model],draft:o[:draft],gpu:o[:gpu],width:o[:width],temperature:o[:temperature])
            suffix=[task[:kind],task[:limit],task[:trial]].compact.join('-')
            if task[:kind]=='generate'
              exact=planner.dup
              exact[exact.index('--prompt-tokens')+1]=(task[:count]-1).to_s
              exact[exact.index('--candidates')+1]=o[:temperature].zero? ? '1' : '20'
              gen_plan=execute(o,env,exact,label+'-'+suffix+'-plan')
              unless gen_plan[:success] && gen_plan[:data].is_a?(Hash) && gen_plan[:data]['physical_batch']==c[:batch]
                known=gen_plan[:error_tail].to_s.match?(/exceeds budget|exceeds explicit host K\/V budget|insufficient eligible K\/V|arena limit|storage buffer limit|temporary layout/)
                blocked ||= known; failed ||= !known
                emit.call(event:'generation_plan',**c,**task,status:known ? 'BLOCKED' : 'FAIL',**gen_plan)
                next
              end
              emit.call(event:'generation_plan',**c,**task,status:'PASS',**gen_plan)
            end
            res=execute(o,env,[RbConfig.ruby,File.expand_path(__FILE__),'--worker-json',JSON.generate(work)],label+'-'+suffix,gpu:true)
            data=res[:data]; okay=res[:success] && data.is_a?(Hash) && !res[:memory_sample_error] && !res[:fatal_gpu]
            if okay && (memory_error=vram_reserve_error(res[:peak_bytes],o[:board_total],o[:reserve]))
              okay=false
              res[:error_tail]=memory_error
            end
            if okay && task[:kind]=='generate'
              widths=data['dispatch_widths'] || {}
              okay=widths.fetch(c[:batch].to_s,0)>0 && widths.sum { |n,k| n.to_i*k }==task[:count]-1
            end
            incomplete=okay && task[:kind]=='generate' && !data['full_output']
            status=okay ? incomplete ? 'BLOCKED' : 'PASS' : 'FAIL'
            failed ||= !okay; blocked ||= incomplete
            row={event:task[:kind],**c,**task,status:status,**res}; rows << row; emit.call(row)
            throw :gpu_fault, row[:log] if res[:fatal_gpu]
          end
        end
        nil
      end
      if gpu_fault
        failed=true
        emit.call(event:'abort',status:'FAIL',reason:'GPU device lost; no further GPU submissions; collect kernel diagnostics and verify recovery before retry',log:gpu_fault)
      end
      if o[:stage]!='plan'
        rows.select { |r| r[:status]=='PASS' }.group_by { |r| r.values_at(:event,:context,:batch,:mode,:limit,:trial) }.each do |key,group|
          ref=group.find { |r| r[:placement]=='resident' }
          group.reject { |r| r[:placement]=='resident' }.each do |r|
            if ref
              fields=r[:event]=='probe' ? %w[fixture_sha256 candidate_sha256 raw_logits_sha256] : %w[fixture_sha256 token_sha256]
              equal=fields.all? { |k| r[:data][k]==ref[:data][k] }
              failed ||= !equal
              cmp={event:'placement_parity',case:key,placement:r[:placement],status:equal ? 'PASS' : 'FAIL'}
            else
              blocked=true
              cmp={event:'placement_parity',case:key,placement:r[:placement],status:'BLOCKED',reason:'no fully resident reference; independent reference required'}
            end
            comparisons << cmp; emit.call(cmp)
          end
        end
      end
      if o[:stage]!='plan' && o[:temperature].zero?
        rows.select { |r| r[:status]=='PASS' && r[:event]=='generate' }.group_by { |r| r.values_at(:context,:batch,:placement,:limit,:trial) }.each do |key,group|
          ordinary=group.find { |r| r[:mode]=='ordinary' }; dflash=group.find { |r| r[:mode]=='dflash' }
          next unless ordinary && dflash
          equal=%w[fixture_sha256 token_sha256].all? { |k| ordinary[:data][k]==dflash[:data][k] }
          failed ||= !equal
          emit.call(event:'greedy_dflash_parity',case:key,status:equal ? 'PASS' : 'FAIL')
        end
      end
      if o[:stage]=='full'
        rows.select { |r| r[:status]=='PASS' && r[:event]=='probe' }.group_by { |r| r.values_at(:context,:mode,:placement) }.each do |key,group|
          ref=group.find { |r| r[:batch]==4096 }
          next unless ref
          group.reject { |r| r[:batch]==4096 }.each do |r|
            equal=r[:data]['fixture_sha256']==ref[:data]['fixture_sha256'] && r[:data]['top1_ids']==ref[:data]['top1_ids']
            failed ||= !equal
            emit.call(event:'physical_batch_top1_parity',case:key,batch:r[:batch],status:equal ? 'PASS' : 'FAIL',
              exact_candidates:r[:data]['candidate_sha256']==ref[:data]['candidate_sha256'],
              exact_raw_logits:r[:data]['raw_logits_sha256']==ref[:data]['raw_logits_sha256'])
          end
        end
      end
      # This runner deliberately cannot certify the complete EX06 release gates.
      emit.call(event:'summary',status:failed ? 'FAIL' : blocked ? 'BLOCKED' : 'PASS',stage:o[:stage],
        release_certified:false,remaining:'independent long-context reference where resident does not fit; sampled/HTTP park-restore/cancel and dynamic streaming are separate gates')
    end
    failed ? 1 : blocked ? 2 : 0
  end
end

if $PROGRAM_NAME==__FILE__
  begin
    if ARGV.first=='--worker-json'
      raise ArgumentError,'invalid worker arguments' unless ARGV.size==2
      puts JSON.generate(EX06.worker(JSON.parse(ARGV[1])))
    else
      exit EX06.run(EX06.options(ARGV))
    end
  rescue StandardError => e
    warn "EX06: #{e.class}: #{e.message}"
    exit 1
  end
end

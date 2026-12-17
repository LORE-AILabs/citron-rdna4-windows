#!/usr/bin/env ruby
# Issue #7: exact-token parity on the server's actual PromptCache, without
# HTTP text detokenization hiding token differences. Exclusive GPU only.
require_relative 'check-prefill-history'
require_relative '../lib/citron/release_policy'

module PrefixCacheParity
  H = PrefillHistory
  CONFIGS = [[16384,32],[32768,4096],[65536,4096]].freeze
  EXTENSIONS = [23,31,32,33,511,512,513,4095,4096,4097,8191,8192,8193].freeze
  EDITS = [8191,8192,8193].freeze
  SMOKE_CONFIGS = [[32768,4096]].freeze
  SMOKE_EXTENSIONS = [23,4095,4097].freeze
  SMOKE_EDITS = [8191,8193].freeze
  LIMIT = 4
  SEED = 1
  FIXTURES = {
    prose: 'The harbor morning was quiet. Gulls wheeled over the water. A traveler wrote a postcard about the boats and the cafe. ',
    structured: '{"city":"東京","cafe":"Café","items":[3,4,5],"valid":true}' + "\n"
  }.freeze
  module_function

  # Instrument only this diagnostic process, using the verifier's public
  # methods and the same prefill callback used by PromptCache. No production
  # scheduler, model state, flags or log format is changed.
  module Trace
    def self.capture
      raise 'nested diagnostic trace' if @events
      @events = []
      begin
        result = yield
        [result,@events]
      ensure
        @events = nil
      end
    end

    def self.record(*event) = @events&.push(event)

    def prefill(ids)
      super(ids) do |first,width|
        Trace.record(:prefill,first,width)
        yield first,width if block_given?
      end
    end

    def step(id)
      first = position
      row = super
      Trace.record(:head,first,Digest::SHA256.hexdigest(row))
      row
    end

    def snapshot
      state = super
      Trace.record(:checkpoint,position)
      state
    end

    def rewind(position,state)
      super
      Trace.record(:rewind,position,!state.nil?)
    end

    def transfer_kv(position,data=nil)
      result = super
      Trace.record(data.nil? ? :park : :restore,position)
      result
    end
  end

  # A prefill boundary excludes the final prompt token (the scalar head).
  def final_boundary(prefix)
    return 64 if prefix <= 33
    return 1024 if prefix <= 513
    return 8192 if prefix <= 4097
    8256
  end

  def ids(base,boundary)
    H.verify(!base.empty? && boundary.positive?, 'invalid synthetic fixture')
    base.cycle.take(boundary+1)
  end

  def check_trace(result,boundary,expected_cached,limit:,restored:false,rewound:false)
    if (sample = result[:memory])
      H.verify(sample.fetch(:vram_total)-sample.fetch(:vram_used) >= 512*1024**2,
               'sampled VRAM headroom below reserve')
    end
    H.verify(result.fetch(:cached).eql?(expected_cached),
             "cache mismatch: expected #{expected_cached}, got #{result[:cached]}")
    events = result.fetch(:trace)
    pos = expected_cached
    events.each do |event,first,width|
      next unless event == :prefill
      H.verify(first == pos && width.is_a?(Integer) && width.positive?,
               "invalid dispatch at #{first}, expected #{pos}")
      pos += width
    end
    H.verify(pos == boundary, "incomplete prefill, expected #{boundary}, got #{pos}")
    heads = events.select { |event,*| event == :head }
    tokens = result.fetch(:tokens)
    if limit.zero?
      H.verify(heads.empty? && tokens.empty? && result[:finish] == 'prefill', 'unexpected pre-encode output')
    else
      # EOG may be produced on the last evaluated head but is not emitted.
      expected_heads = result[:finish] == 'stop' ? tokens.size+1 : tokens.size
      H.verify(tokens.size.between?(1,limit) &&
               result[:finish] == (tokens.size == limit ? 'length' : 'stop') &&
               heads.size == expected_heads &&
               heads.map { |_,at,_| at } == (boundary...boundary+expected_heads).to_a,
               'missing generation, invalid termination or head trace')
    end
    transfers = events.select { |event,*| event == :restore }
    H.verify(transfers == (restored ? [[:restore,expected_cached]] : []), 'unexpected parked restore path')
    if restored || rewound
      H.verify(expected_cached.positive? && events.include?([:rewind,expected_cached,true]), 'missing restored recurrent state')
    end
    result
  end

  def compare(baseline,actual)
    same = baseline.fetch(:tokens) == actual.fetch(:tokens) && baseline.fetch(:finish) == actual.fetch(:finish)
    head_hashes = ->(r) { r.fetch(:trace).filter_map { |event,_,hash| hash if event == :head } }
    {parity:same,head_bytes_equal:head_hashes.call(baseline) == head_hashes.call(actual)}
  end

  # The default remains the complete matrix. Smoke selects a subset only;
  # the same runner, comparison rules and guard apply to either mode.
  def plan(args)
    H.verify([['--confirm-exclusive-gpu'],['--confirm-exclusive-gpu','--smoke']].include?(args.sort),
      'usage: set CITRON_MODEL, CITRON_GPU, CITRON_DRM_CARD; pass --confirm-exclusive-gpu [--smoke]')
    smoke = args.include?('--smoke')
    configs = smoke ? SMOKE_CONFIGS : CONFIGS
    extensions = smoke ? SMOKE_EXTENSIONS : EXTENSIONS
    edits = smoke ? SMOKE_EDITS : EDITS
    fixtures = smoke ? FIXTURES.slice(:structured) : FIXTURES
    {mode:smoke ? 'smoke' : 'full',configs:configs,extensions:extensions,edits:edits,fixtures:fixtures,
     expected_comparisons:configs.size*fixtures.size*(2*(extensions.size+edits.size)+1)}
  end

  # The runner accepts exact token IDs and a named session. Every comparison
  # begins from a known cold baseline, explicitly verifies reuse and records
  # the raw ordered dispatch events, including the primer's history.
  def matrix(base,run,record,extensions:EXTENSIONS,edits:EDITS)
    failures = 0
    evaluate = lambda do |label,prompt,key,reuse,cached,limit,restored=false,rewound=false|
      result = run.call(prompt,key,reuse,limit)
      begin
        check_trace(result,prompt.size-1,cached,limit:limit,restored:restored,rewound:rewound)
      rescue ArgumentError => error
        record.call(event:'invalid_path',case:label,error:error.message,result:result)
        raise
      end
      record.call(event:'request',case:label,prompt_sha256:Digest::SHA256.hexdigest(prompt.pack('l<*')),
                  boundary:prompt.size-1,expected_cached:cached,result:result)
      result
    end
    compare_case = lambda do |label,baseline,result|
      comparison = compare(baseline,result)
      failures += 1 unless comparison[:parity]
      record.call(event:'comparison',case:label,**comparison)
    end
    extensions.each do |prefix|
      label = "extend-#{prefix}"
      prompt = ids(base,final_boundary(prefix))
      primer = prompt.first(prefix+1)
      cold = evaluate.call("#{label}-cold",prompt,'A',false,0,LIMIT)
      evaluate.call("#{label}-prime-live",primer,'A',false,0,0)
      live = evaluate.call("#{label}-live",prompt,'A',true,prefix,LIMIT)
      compare_case.call("#{label}-live",cold,live)
      evaluate.call("#{label}-prime-parked",primer,'A',false,0,0)
      evaluate.call("#{label}-switch",ids(base.reverse,31),'B',false,0,0)
      parked = evaluate.call("#{label}-parked",prompt,'A',true,prefix,LIMIT,true)
      compare_case.call("#{label}-parked",cold,parked)
    end

    # Default checkpoint span is 8192, independent of physical dispatch width.
    # A final non-aligned checkpoint must not restore across an edit.
    original = ids(base,8256)
    edits.each do |at|
      label = "edit-#{at}"
      edited = original.dup
      edited[at] = base.find { |id| id != edited[at] } || raise('fixture needs diverse token IDs')
      cached = at < 8192 ? 0 : 8192
      cold = evaluate.call("#{label}-cold",edited,'A',false,0,LIMIT)
      evaluate.call("#{label}-prime-live",original,'A',false,0,0)
      live = evaluate.call("#{label}-live",edited,'A',true,cached,LIMIT,false,cached.positive?)
      compare_case.call("#{label}-live",cold,live)
      evaluate.call("#{label}-prime-parked",original,'A',false,0,0)
      evaluate.call("#{label}-switch",ids(base.reverse,31),'B',false,0,0)
      parked = evaluate.call("#{label}-parked",edited,'A',true,cached,LIMIT,cached.positive?)
      compare_case.call("#{label}-parked",cold,parked)
    end
    # The real generation path commits the last prompt token through the
    # scalar head. A one-token completion leaves that exact prompt resident.
    prompt = ids(base,64)
    cold = evaluate.call('generated-cold',prompt,'A',false,0,LIMIT)
    evaluate.call('generated-prime',prompt.first(23),'A',false,0,1)
    compare_case.call('generated-extension',cold,
                      evaluate.call('generated-extension',prompt,'A',true,23,LIMIT))
    failures
  end

  def memory(device)
    rss = File.read('/proc/self/status')[/^VmRSS:\s+(\d+)/,1]
    H.verify(rss, 'RSS unavailable')
    values = %i[vram_used vram_total gtt_used].to_h do |key|
      [key,Integer(File.read(File.join(device,"mem_info_#{key}")))]
    end
    values.merge(rss_kib:Integer(rss))
  end

  def clean_source
    H.verify(H.command('git','status','--porcelain','--ignore-submodules=none').empty?, 'require clean committed source')
    submodules = H.command('git','submodule','status','--recursive')
    H.verify(submodules.lines.none? { |line| line.match?(/^[+U-]/) }, 'submodule checkout not pinned')
    [H.command('git','rev-parse','HEAD'),submodules]
  end

  def main
    selected_plan = plan(ARGV)
    model_path = File.expand_path(ENV.fetch('CITRON_MODEL'))
    gpu = H.validate_gpu(ENV.fetch('CITRON_GPU'))
    device = File.realpath(File.join(ENV.fetch('CITRON_DRM_CARD'),'device'))
    H.verify(File.read(File.join(device,'vendor')).strip == '0x1002' &&
             File.read(File.join(device,'device')).strip == '0x7550', 'not the expected AMD RDNA4 DRM device')
    source = clean_source
    hashes = [model_path,H.second_shard(model_path)].map { |path| Digest::SHA256.file(path).hexdigest }
    H.verify(hashes == H::MODEL_HASHES, 'model hash mismatch')
    vulkan = H.command('vulkaninfo','--summary')
    selected = H.selected_device(vulkan,gpu)
    # Fail closed on inherited experimental/fault-injection settings. All
    # ordinary profile flags and the guard remain pinned for this process.
    H.verify(!ENV.key?('LD_PRELOAD'), 'unset LD_PRELOAD before validation')
    H.server_environment.each { |key,value| ENV[key] = value }
    require_relative '../lib/citron/prompt_cache'
    Citron::Qwen4Verifier.prepend(Trace)
    dir = File.join(H::ROOT,'build','issue7',Time.now.utc.strftime('%Y%m%dT%H%M%S')+"-#{Process.pid}")
    FileUtils.mkdir_p(dir,mode:0o700)
    warn "issue7 evidence: #{dir}"
    File.write(File.join(dir,'environment.json'),JSON.pretty_generate(
      source:source.first,submodules:source.last,model_hashes:hashes,ruby:RUBY_DESCRIPTION,
      vulkan:selected,gpu:gpu,drm_device:device,guard_mib:512,host_staging:1,cache_ram_mib:4096,
      mode:selected_plan[:mode],expected_comparisons:selected_plan[:expected_comparisons],
      profiles:selected_plan[:configs],extensions:selected_plan[:extensions],edits:selected_plan[:edits],
      memory_start:memory(device),fixture_text_sha256:selected_plan[:fixtures].transform_values { |text| Digest::SHA256.hexdigest(text) }))
    model = Citron::GGUF.new(model_path)
    vocab = Citron::Vocab.open(model_path)
    fixtures = selected_plan[:fixtures].transform_values { |text| Citron::Vocab.tokens(vocab,text) }
    H.verify(fixtures.values.all? { |base| base.uniq.size > 1 }, 'fixture lacks diverse tokens')
    sampling = Citron::Sampling.new(reasoning:'off',temperature:0,presence_penalty:0,repetition_penalty:1)
    failures = completed = 0
    File.open(File.join(dir,'comparisons.jsonl'),'w') do |evidence|
      selected_plan[:configs].each do |context,batch|
        Citron::Generation.validate_model(model,context)
        Citron::ReleasePolicy.configure!(context:context,batch:batch,draft:nil,looped:nil,langfix:false,
          experimental:false,host:nil,allow_remote:false)
        cache = Citron::PromptCache.new(model,vocab,context,gpu_index:Integer(gpu,10),sessions:2,ram_mib:4096,
                                      tuning:Citron::Tuning.new(prefill_batch:batch))
        record = lambda do |**event|
          completed += 1 if event[:event] == 'comparison'
          line = JSON.generate(mode:selected_plan[:mode],context:context,batch:batch,**event)
          evidence.puts(line)
          evidence.flush
          puts line
        end
        begin
          run = lambda do |prompt,key,reuse,limit|
            started = H.monotonic
            tokens,trace = Trace.capture do
              emitted = []
              cache.generate(prompt,limit,sampling:sampling,seed:SEED,reuse:reuse,key:key) { |id| emitted << id }
              emitted
            end
            {tokens:tokens,trace:trace,cached:cache.cached_tokens,
                      finish:limit.zero? ? 'prefill' : tokens.size == limit ? 'length' : 'stop',
                      elapsed_ms:((H.monotonic-started)*1000).round(3),memory:memory(device)}
          end
          fixtures.each do |name,base|
            fixture_record = ->(**event) { record.call(fixture:name,**event) }
            failures += matrix(base,run,fixture_record,extensions:selected_plan[:extensions],edits:selected_plan[:edits])
          end
        ensure
          cache.close
        end
        record.call(event:'profile_closed',memory:memory(device))
      end
    end
    H.verify(clean_source == source, 'source changed during validation')
    H.verify(completed == selected_plan[:expected_comparisons], 'incomplete comparison matrix')
    puts JSON.generate(status:failures.zero? ? 'passed' : 'failed',mode:selected_plan[:mode],
                       comparisons:completed,expected_comparisons:selected_plan[:expected_comparisons],mismatches:failures,
                       scope:'selected ordinary PromptCache exact token parity; smoke is not full coverage; not HTTP or R2 certification',evidence:dir)
    failures.zero? ? 0 : 1
  ensure
    Citron::Vocab.close(vocab) if vocab
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    exit PrefixCacheParity.main
  rescue ArgumentError,KeyError,SystemCallError => e
    abort e.message
  end
end

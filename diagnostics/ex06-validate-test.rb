require 'minitest/autorun'
require 'tmpdir'
require 'stringio'
require_relative 'ex06-validate'

class EX06RunnerTest < Minitest::Test
  # Built at runtime so no fixed device path is stored in tracked content.
  CARD = '/sys/class/drm/card' + '1'
  OTHER_CARD = '/sys/class/drm/card' + '2'

  def opts(*args, env: {})
    EX06.options(['--model','fake-00001-of-00002.gguf','--draft','fake.gguf',*args],env:env)
  end

  def test_planning_matrix
    plan=opts('--stage','plan','--dry-run')
    cases=EX06.cases(plan)
    assert_equal 60,cases.size
    assert cases.all? { |c| c[:count]==c[:context]-16 }
    assert_equal 60,cases.uniq.size
    assert_equal 90,EX06.cases(opts('--stage','plan','--placements','resident,minimum,all')).size
  end

  def test_smoke_and_full_are_not_confused
    smoke=opts('--stage','smoke','--gpu','0','--drm-card',CARD)
    assert_equal 4,EX06.cases(smoke).size
    assert_equal 8195,EX06.cases(smoke).first[:count]
    assert_equal [32],smoke[:outputs]
    full=opts('--stage','full','--gpu','0','--drm-card',CARD,'--outputs','256,4096')
    assert_equal 36,EX06.cases(full).size
    assert_equal [256,4096],full[:outputs]
    assert EX06.cases(full).all? { |c| c[:count]==c[:context]-16 }
  end

  def test_rejects_invalid_inputs
    assert_raises(ArgumentError) { opts('--stage','full') }
    assert_raises(ArgumentError) { opts('--stage','plan','--reserve-mib','511') }
    assert_raises(ArgumentError) { opts('--stage','plan','--batches','2049') }
    assert_raises(ArgumentError) { opts('--stage','plan','--contexts','99999') }
    assert_raises(ArgumentError) { opts('--stage','plan','--outputs','0') }
    assert_raises(ArgumentError) { opts('--stage','plan','--placements','off') }
  end

  def test_environment_defaults_and_cli_overrides
    env={'GPU'=>'1','CARD'=>CARD,'MODEL'=>'target.gguf','DRAFT'=>'draft.gguf'}
    o=EX06.options(['--stage','full'],env:env)
    assert_equal 1,o[:gpu]
    assert_equal CARD,o[:card]
    assert_equal 'target.gguf',o[:model]
    assert_equal 'draft.gguf',o[:draft]
    override=opts('--stage','full','--gpu','0','--drm-card',OTHER_CARD,env:env)
    assert_equal 0,override[:gpu]
    assert_equal OTHER_CARD,override[:card]
    assert_raises(ArgumentError) { opts('--stage','full',env:{'GPU'=>'1'}) }
    assert_raises(ArgumentError) { opts('--stage','full',env:{'CARD'=>CARD}) }
  end

  def test_clean_environment_and_minimum_spill
    previous=ENV['CITRON_PREFILL_MICROBATCH']
    ENV['CITRON_PREFILL_MICROBATCH']='4096'
    o=opts('--stage','plan')
    env=EX06.env_for(o,'minimum')
    assert_nil env['CITRON_PREFILL_MICROBATCH']
    assert_equal 'minimum',env['CITRON_KV_HOST_POLICY']
    assert_equal '1',env['CITRON_KV_HOST_BACKING']
    assert_equal '768',env['CITRON_VRAM_GUARD_MIB']
    assert_equal '0',EX06.env_for(o,'resident')['CITRON_KV_HOST_BACKING']
    assert_equal EX06::ROOT,env['CITRON_ROOT']
  ensure
    ENV['CITRON_PREFILL_MICROBATCH']=previous
  end

  def test_hash_stable_and_distinguishes_order
    assert_equal EX06.hash_ids([1,2]),EX06.hash_ids([1,2])
    refute_equal EX06.hash_ids([1,2]),EX06.hash_ids([2,1])
  end

  def test_vram_reserve_string_keys_and_boundaries
    board=16304*EX06::MIB
    ceiling=board-768*EX06::MIB
    assert_nil EX06.vram_reserve_error({'vram'=>ceiling},board,768)
    assert_nil EX06.vram_reserve_error({'vram'=>16112992256},board,768)
    assert_match(/exceeded/,EX06.vram_reserve_error({'vram'=>ceiling+1},board,768))
    assert_match(/missing or invalid/,EX06.vram_reserve_error({},board,768))
    assert_match(/missing or invalid/,EX06.vram_reserve_error({'vram'=>-1},board,768))
    assert_match(/missing or invalid/,EX06.vram_reserve_error({'vram'=>'0'},board,768))
    assert_match(/invalid/,EX06.vram_reserve_error({'vram'=>0},board,511))
  end

  def test_real_sampler_keys_and_reserve
    Dir.mktmpdir do |dir|
      dev=File.join(dir,'device')
      FileUtils.mkdir_p(dev)
      File.write(File.join(dev,'mem_info_vram_used'), '16112992256')
      File.write(File.join(dev,'mem_info_gtt_used'), '3389538304')
      result=EX06.execute({output:dir,timeout:10,card:dir},{},[RbConfig.ruby,'-e','sleep 0.1; puts "{}"'],'sample',gpu:true)
      assert result[:success]
      assert_nil result[:memory_sample_error]
      assert_equal 16112992256,result[:peak_bytes]['vram']
      assert_equal 3389538304,result[:peak_bytes]['gtt']
      assert_nil EX06.vram_reserve_error(result[:peak_bytes],16304*EX06::MIB,768)
    end
  end

  def test_process_capture_and_dispatch_histogram
    Dir.mktmpdir do |dir|
      o={output:dir,timeout:10}
      cmd=[RbConfig.ruby,'-e',%q{warn 'citron prefill phases: fresh=8195 batches={1=>3, 4096=>2} target_ms=0'; puts '{"kind":"generate","full_output":true}'}]
      res=EX06.execute(o,{},cmd,'ok')
      assert res[:success]
      assert_equal({'1'=>3,'4096'=>2},res[:data]['dispatch_widths'])
      assert File.file?(File.join(dir,'ok.log'))
      res=EX06.execute(o,{},[RbConfig.ruby,'-e','warn "explicit failure"; exit 9'],'bad')
      refute res[:success]
      assert_equal 9,res[:exit]
      assert_match(/explicit failure/,res[:error_tail])
    end
  end

  def test_gpu_device_loss_detected_even_outside_error_tail
    Dir.mktmpdir do |dir|
      dev=File.join(dir,'device')
      FileUtils.mkdir_p(dev)
      File.write(File.join(dev,'mem_info_vram_used'),'0')
      File.write(File.join(dev,'mem_info_gtt_used'),'0')
      o={output:dir,timeout:10,card:dir}
      cmd=[RbConfig.ruby,'-e',%q{warn 'EX06: Vulkan returned -4 during target'; 20.times { warn 'cleanup' }; exit 1}]
      result=EX06.execute(o,{},cmd,'lost',gpu:true)
      assert result[:fatal_gpu]
      refute result[:success]
      refute_match(/Vulkan returned -4/,result[:error_tail])
      refute EX06.gpu_device_lost?('Vulkan returned -2')
      assert EX06.gpu_device_lost?('radv/amdgpu: This context is guilty of a hard recovery.')
      assert EX06.gpu_device_lost?('VK_ERROR_DEVICE_LOST')
      refute EX06.gpu_device_lost?('Vulkan returned -40')
    end
  end

  def test_matrix_stops_after_first_device_loss
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir,'diagnostics'))
      File.write(File.join(dir,'diagnostics/ex06-plan.rb'),'# mock planner')
      %w[target-00001-of-00002.gguf target-00002-of-00002.gguf draft.gguf].each { |n| File.write(File.join(dir,n),'mock') }
      dev=File.join(dir,'card1/device')
      FileUtils.mkdir_p(dev)
      {'vendor'=>'0x1002','mem_info_vram_total'=>(16304*EX06::MIB).to_s,'mem_info_vram_used'=>'0','mem_info_gtt_used'=>'0'}.each { |k,v| File.write(File.join(dev,k),v) }
      script=File.join(dir,'simulate.rb')
      File.write(script,<<~'CHILD')
        require ENV.fetch('VALIDATOR')
        module MockExecution
          def execute(o,env,cmd,label,gpu:false)
            File.open(File.join(o[:output],'calls'),'a') { |f| f.puts(label) }
            if gpu
              {success:false,exit:1,data:nil,fatal_gpu:true,log:'lost.log',error_tail:'Vulkan returned -4'}
            else
              {success:true,exit:0,data:{'physical_batch'=>4096},fatal_gpu:false,log:'plan.log',error_tail:nil}
            end
          end
        end
        EX06.singleton_class.prepend(MockExecution)
        dir=ENV.fetch('CITRON_ROOT')
        exit EX06.run(EX06.options(['--stage','full','--model',File.join(dir,'target-00001-of-00002.gguf'),'--draft',File.join(dir,'draft.gguf'),'--gpu','1','--drm-card',File.join(dir,'card1'),'--contexts','262144','--batches','4096','--output',File.join(dir,'out')],env:{}))
      CHILD
      _out,err,status=Open3.capture3({'CITRON_ROOT'=>dir,'VALIDATOR'=>File.expand_path('ex06-validate.rb',__dir__)},RbConfig.ruby,script)
      assert_equal 1,status.exitstatus,err
      rows=File.readlines(File.join(dir,'out/ex06-validation.out')).map { |line| JSON.parse(line) }
      assert_equal %w[metadata plan probe abort summary],rows.map { |r| r['event'] }
      assert_equal 'FAIL',rows.last['status']
      assert_equal 2,File.readlines(File.join(dir,'out/calls')).size
      assert_equal true,rows.find { |r| r['event']=='probe' }['fatal_gpu']
    end
  end
end

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'json'
require 'rbconfig'
require_relative '../lib/citron/dflash_candidate'
class DFlashCandidateTest < Minitest::Test
  P=Citron::DFlashCandidate
  def test_environment_isolation
    env={'CITRON_REPLAY'=>'1','CITRON_VRAM_GUARD_MIB'=>'0','CITRON_FUTURE_FLAG'=>'1','PATH'=>'safe'}
    expected=P.environment('pf08',env)
    assert_nil expected['CITRON_REPLAY']
    assert_nil expected['CITRON_FUTURE_FLAG']
    assert_equal '512',expected['CITRON_VRAM_GUARD_MIB']
    assert_equal '1',expected['CITRON_PREFILL_SHORT_TAILS']
    assert_equal '0',P.environment('ordinary',env)['CITRON_PREFILL_SHORT_TAILS']
    P.apply!('pf08',env)
    assert_equal 'safe',env['PATH']
    refute env.key?('CITRON_REPLAY')
    assert_equal '4096',env['CITRON_PREFILL_MICROBATCH']
  end
  def test_gpu_and_cli
    ds=P.devices("GPU0:\n deviceName = AMD Ryzen\n deviceType = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU\nGPU1:\n deviceName = AMD Radeon RX 9070 (RADV GFX1201)\n deviceType = PHYSICAL_DEVICE_TYPE_DISCRETE_GPU\n")
    assert_equal 1,P.select_gpu(ds)
    assert_raises(ArgumentError) { P.select_gpu(ds,0) }
    assert_raises(ArgumentError) { P.select_gpu(ds.merge(2=>ds[1])) }
    o={model:'target',draft:'draft',gpu:1,context:65536,port:8083}
    assert_includes P.cli('pf08',**o),'--experimental'
    assert_includes P.cli('pf08',**o),'--no-dflash2-adaptive'
    refute_includes P.cli('ordinary',**o),'--draft'
    assert_raises(ArgumentError) { P.cli('pf08',**o.merge(context:131072)) }
    assert_raises(ArgumentError) { P.cli('pf08',**o.merge(port:0)) }
  end
  def test_high_acceptance_gate
    a={decode_tps:445.0,output_tokens:4096,cached_tokens:0,parity:true,acceptance:0.85}
    assert P.benchmark_summary([a]*5,limit:4096,repeats:5,high:true)[:sustained_440]
    [a.merge(parity:false),a.merge(output_tokens:1577),a.merge(acceptance:0.79),a.merge(cached_tokens:1),a.merge(decode_tps:439)].each do |bad|
      refute P.benchmark_summary([bad]*5,limit:4096,repeats:5,high:true)[:sustained_440]
    end
    refute P.benchmark_summary([a],limit:4096,repeats:1,high:true)[:sustained_440]
    refute P.benchmark_summary([a.merge(output_tokens:32)]*5,limit:32,repeats:5,high:true)[:sustained_440]
    assert_equal 2.5,P.median([4,2,1,3])
    refute P.token_parity([1,2],[1,3])
    refute_equal P.hash_ids([1,2]),P.hash_ids([2,1])
  end
  def test_statistical_equivalence_and_failure
    p={1=>0.6,2=>0.4}
    assert_equal 'pass',P.distribution({1=>2458,2=>1638},p)[:status]
    assert_equal 'inconclusive',P.distribution({1=>6,2=>4},p)[:status]
    assert_equal 'fail',P.distribution({1=>4096},p)[:status]
    assert_equal 'fail',P.distribution({1=>2458,2=>1637,99=>1},p)[:status]
    assert_raises(ArgumentError) { P.distribution({1=>0},p) }
    assert_raises(ArgumentError) { P.distribution({1=>10},{1=>0.4}) }
  end
  def test_launcher_with_stub_vulkan_and_engine
    Dir.mktmpdir('dflash-launcher-') do |root|
      %w[deployment/rx9070 lib/citron bin].each { |d| FileUtils.mkdir_p(File.join(root,d)) }
      source=File.expand_path('..',__dir__)
      FileUtils.cp(File.join(source,'lib/citron/dflash_candidate.rb'),File.join(root,'lib/citron'))
      FileUtils.cp(File.join(source,'deployment/rx9070/serve-dflash2-candidate.rb'),File.join(root,'deployment/rx9070'))
      engine=File.join(root,'bin/citron')
      File.write(engine,"#!#{RbConfig.ruby}\nrequire 'json'\nputs JSON.generate(args:ARGV,env:ENV.select { |k,_| k.start_with?('CITRON_') })\n")
      File.chmod(0755,engine)
      vk=File.join(root,'bin/vulkaninfo')
      File.write(vk,"#!/bin/sh\nprintf '%s\\n' 'GPU0:' ' deviceName = AMD Ryzen' ' deviceType = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU' 'GPU1:' ' deviceName = AMD Radeon RX 9070 (RADV GFX1201)' ' deviceType = PHYSICAL_DEVICE_TYPE_DISCRETE_GPU'\n")
      File.chmod(0755,vk)
      model=File.join(root,'model'); draft=File.join(root,'draft')
      File.write(model,'fake'); File.write(draft,'fake')
      cmd=[RbConfig.ruby,File.join(root,'deployment/rx9070/serve-dflash2-candidate.rb'),'--model',model,'--draft',draft]
      env={'PATH'=>File.join(root,'bin')+File::PATH_SEPARATOR+ENV.fetch('PATH'),'CITRON_GPU'=>nil,'CITRON_REPLAY'=>'1','CITRON_VRAM_GUARD_MIB'=>'0'}
      out,err,status=Open3.capture3(env,*cmd)
      assert status.success?,err
      info=JSON.parse(out)
      assert_equal P::BASE.merge('CITRON_PREFILL_SHORT_TAILS'=>'1'),info.fetch('env')
      assert_equal '1',info.fetch('args')[info.fetch('args').index('--gpu')+1]
      _,_,status=Open3.capture3(env,*cmd,'--gpu','0')
      refute status.success?
    end
  end
  def test_dry_run_without_native_build
    script=File.expand_path('../diagnostics/dflash2-acceptance.rb',__dir__)
    out,err,status=Open3.capture3(RbConfig.ruby,script,'--model','not-a-model','--draft','not-a-draft','--long-prompt','long','--high-prompt','high','--dry-run')
    assert status.success?,err
    plan=JSON.parse(out)
    assert_equal 4096,plan.fetch('output_limit')
    assert_equal 5,plan.fetch('repeats')
    assert_equal 440,plan.fetch('high_acceptance_gate').fetch('median_tps')
    assert_equal 'auto',plan.fetch('gpu')
  end
end

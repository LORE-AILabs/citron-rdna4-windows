require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'open3'
require 'json'
require 'rbconfig'

class OrdinaryLauncherTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)
  def setup
    @tmp = Dir.mktmpdir('citron-launcher-')
    dir = File.join(@tmp, 'deployment/rx9070')
    FileUtils.mkdir_p(dir)
    %w[serve-ordinary.sh ordinary-env.sh].each do |name|
      FileUtils.cp(File.join(ROOT,'deployment/rx9070',name),dir)
    end
    @launcher = File.join(dir,'serve-ordinary.sh')
    File.chmod(0755,@launcher)
    FileUtils.mkdir_p(File.join(@tmp,'bin'))
    stub = File.join(@tmp,'bin/citron')
    File.write(stub,"#!#{RbConfig.ruby}\nrequire 'json'\nputs JSON.generate(args: ARGV, env: ENV.select { |k,_| k.start_with?('CITRON_') })\n")
    File.chmod(0755,stub)
    model = File.join(@tmp,'model.gguf')
    File.write(model,'fixture')
    @env = {'CITRON_MODEL'=>model,'CITRON_GPU'=>'1','CITRON_PREFILL_SHORT_TAILS'=>'1',
            'CITRON_RDNA4_PREFILL_DELTA'=>'experimental','CITRON_PREFILL_CHECKPOINT_TOKENS'=>'32768',
            'CITRON_VRAM_BUDGET_MIB'=>'512','CITRON_VRAM_GUARD_MIB'=>'0','CITRON_FUTURE_FLAG'=>'1'}
  end
  def teardown
    FileUtils.remove_entry(@tmp)
  end
  def test_direct_execution_and_isolation
    assert File.binread(@launcher).start_with?('#!/usr/bin/env bash' + "\n")
    [[16384,32],[32768,4096],[65536,4096]].each do |ctx,batch|
      out,err,status=Open3.capture3(@env,@launcher,ctx.to_s,batch.to_s,'18083')
      assert status.success?,err
      result=JSON.parse(out.lines.last)
      assert_equal @env.slice('CITRON_MODEL','CITRON_GPU').merge('CITRON_HOST_STAGING'=>'1',
        'CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512'),result.fetch('env')
      args=result.fetch('args')
      assert_equal ctx.to_s,args[args.index('--context-size')+1]
      assert_equal batch.to_s,args[args.index('--prefill-batch')+1]
      assert_equal '127.0.0.1:18083',args[args.index('--listen')+1]
      refute_includes args,'--experimental'
      refute_includes args,'--draft'
    end
  end
  def test_unsupported_profiles_and_invalid_port
    [%w[16384 4096],%w[131072 4096],%w[32768 4096 65536]].each do |args|
      _,_,status=Open3.capture3(@env,@launcher,*args)
      assert_equal 2,status.exitstatus
    end
  end
  def test_acceptance_inputs_are_explicitly_preserved
    env=@env.merge('CITRON_PROMPT_16K'=>'fixture','CITRON_BETA_PORT'=>'8083')
    helper=File.join(@tmp,'deployment/rx9070/ordinary-env.sh')
    out,err,status=Open3.capture3(env,'bash','-c',
      'source "$1"; citron_ordinary_environment CITRON_MODEL CITRON_GPU CITRON_PROMPT_16K CITRON_BETA_PORT; env',
      'bash',helper)
    assert status.success?,err
    assert_includes out.lines,"CITRON_PROMPT_16K=fixture\n"
    assert_includes out.lines,"CITRON_BETA_PORT=8083\n"
    refute_includes out,'CITRON_PREFILL_SHORT_TAILS='
    refute_includes out,'CITRON_VRAM_BUDGET_MIB='
  end
end

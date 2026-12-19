require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../lib/citron/release_policy'

class ReleasePolicyTest < Minitest::Test
  P = Citron::ReleasePolicy
  def config(**opts)
    P.configure!(**{context:32768,batch:nil,draft:nil,looped:nil,langfix:false,experimental:false,
                    host:'127.0.0.1',allow_remote:false,env:{}}.merge(opts))
  end
  def test_version
    out,status = Open3.capture2(RbConfig.ruby,File.expand_path('../bin/citron',__dir__),'--version')
    assert status.success?
    assert_equal "Citron-RDNA4 #{P::VERSION}\n",out
    assert_match(/\A\d+\.\d+\.\d+-beta\.\d+\z/,P::VERSION)
  end
  def test_baseline_presets_and_guard
    env = {}
    assert_equal 4096,config(env:env)
    assert_equal({'CITRON_HOST_STAGING'=>'1','CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512'},env)
    error = assert_raises(ArgumentError) { config(batch:32) }
    assert_match(/4096/,error.message)
    assert_equal 32,config(context:16384)
    assert_equal 4096,config(context:65536)
    assert_equal 32,config(context:8192,batch:32)
  end
  def test_experimental_scope
    [{context:131072},{context:262144},{context:0},{draft:'draft'},{looped:'adapter'},
     {langfix:true},{batch:16384},{batch:32},{env:{'CITRON_PREFILL_SHORT_TAILS'=>'1'}},
     {env:{'CITRON_RDNA4_PREFILL_GRID'=>'stream'}},{env:{'CITRON_PREFILL_MICROBATCH'=>'4096'}}].each do |opts|
      assert_raises(ArgumentError) { config(**opts) }
    end
    assert_equal 16384,config(context:262144,batch:16384,draft:'draft',experimental:true)
  end
  def test_network_even_in_experimental_mode
    assert_raises(ArgumentError) { config(host:'0.0.0.0') }
    assert_raises(ArgumentError) { config(host:'192.0.2.10',experimental:true) }
    assert_equal 4096,config(host:'0.0.0.0',allow_remote:true)
    assert_equal 4096,config(host:'::1')
  end
  def test_guard_fails_closed
    minimum = RUBY_PLATFORM.match?(/mingw|mswin/) ? 256 : 512
    %w[CITRON_VRAM_GUARD_MIB CITRON_VRAM_RESERVE_MIB].each do |key|
      ['0', '-1', 'nope', (minimum - 1).to_s].each do |value|
        assert_raises(ArgumentError) { config(env:{key=>value}) }
      end
      assert_equal 4096,config(env:{key=>minimum.to_s})
    end
    assert_raises(ArgumentError) { config(env:{'CITRON_HOST_STAGING'=>'0'}) }
    assert_equal 4096,config(env:{'CITRON_VRAM_GUARD_MIB'=>'768'})
  end
  def test_cli_rejects_before_loading_native
    exe = File.expand_path('../bin/citron',__dir__)
    [%w[--context-size 131072],%w[--draft nonexistent],%w[--listen 0.0.0.0:8080]].each do |args|
      _,err,status = Open3.capture3(RbConfig.ruby,exe,'--model','unused.gguf',*args)
      refute status.success?
      assert_match(/Beta supports|require --experimental|Remote HTTP/,err)
    end
  end
  def test_langfix_script_rejects_checkpoint_checksum_mismatch
    Dir.mktmpdir do |dir|
      source = File.join(dir,'langfix_v4.pt')
      File.binwrite(source,'not-a-langfix-checkpoint')
      _,err,status = Open3.capture3(RbConfig.ruby,File.expand_path('../ext/citron/langfix.rb',__dir__),source,File.join(dir,'langfix.bin'))
      refute status.success?
      assert_match(/checksum mismatch/i,err)
    end
  end
end

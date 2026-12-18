require 'minitest/autorun'
require 'json'
require 'open3'
require 'rbconfig'
class BenchmarkCliTest < Minitest::Test
  SCRIPT=File.expand_path('../bin/citron-bench',__dir__)
  def plan(mode,*args)
    Open3.capture3(RbConfig.ruby,SCRIPT,mode,'--model','/tmp/model.gguf','--prompt','/tmp/prompt.txt','--dry-run',*args)
  end
  def test_safe_default
    out,err,status=plan('ordinary')
    assert status.success?,err
    parsed=JSON.parse(out)
    assert_equal 32768,parsed['context']
    refute_includes parsed['command'],'--experimental'
  end
  def test_memory_attribution_is_opt_in_and_ordinary_only
    args = ['--vram','--drm-card','/sys/class/drm/cardN','--gpu','0','--label','r3-test']
    out,err,status=plan('ordinary',*args,'--memory-attribution')
    assert status.success?,err
    cmd=JSON.parse(out)['command']
    assert_equal ['python3','-B','diagnostics/r3_memory.py'],cmd.first(3)
    assert_includes cmd,'bin/citron'
    refute_includes cmd,'--experimental'
    out,err,status=plan('ordinary',*args)
    assert status.success?,err
    assert_equal 'bin/citron',JSON.parse(out)['command'].first
    _,err,status=plan('ordinary','--memory-attribution')
    refute status.success?
    assert_match(/requires ordinary/,err)
    _,err,status=plan('ordinary',*args,'--memory-attribution','--experimental')
    refute status.success?
    assert_match(/requires ordinary/,err)
  end

  def test_explicit_experiment
    _,err,status=plan('dflash','--draft','/tmp/draft.gguf','--context-size','32768')
    refute status.success?
    assert_match(/experimental/,err)
    out,err,status=plan('dflash','--draft','/tmp/draft.gguf','--context-size','32768','--experimental','--prefill-batch','512')
    assert status.success?,err
    assert_includes JSON.parse(out)['command'],'--experimental'
    _,err,status=plan('ordinary','--context-size','131072')
    refute status.success?
    assert_match(/experimental/,err)
  end
end

require 'minitest/autorun'
require 'json'
require 'open3'
require 'rbconfig'

class BenchmarkMatrixTest < Minitest::Test
  SCRIPT = File.expand_path('../diagnostics/rx9070-matrix.rb',__dir__)
  def plan(*options)
    Open3.capture3(RbConfig.ruby,SCRIPT,'--model','/tmp/model.gguf','--draft','/tmp/draft.gguf',
                   '--prompt','/tmp/prompt.txt','--gpu','1','--dry-run',*options)
  end

  def test_default_matrix
    out,err,status = plan('--experimental')
    assert status.success?,err
    cases = JSON.parse(out)
    assert_equal 36,cases.size
    assert_equal 9,cases.count { |c| c['mode']=='ordinary' }
    assert_equal 9,cases.count { |c| c['width']==8 }
    assert cases.all? { |c| c['args'].include?('--gpu') && c['args'].include?('--vram') && c['args'].include?('--experimental') }
  end

  def test_explicit_adaptive_policy
    out,err,status = plan('--experimental','--contexts','32768','--batches','4096','--widths','4','--no-adaptive')
    assert status.success?,err
    cases = JSON.parse(out)
    assert_equal 2,cases.size
    assert cases.last['args'].include?('--no-dflash2-adaptive')
    refute cases.first['args'].include?('--no-dflash2-adaptive')
    _,_,status = plan('--experimental','--adaptive','--temperature','0.7')
    refute status.success?
  end

  def test_ordinary_plan_requires_no_opt_in
    _,err,status = plan
    refute status.success?
    assert_match(/experimental/,err)
    out,err,status = plan('--modes','ordinary','--contexts','16384,32768,65536','--batches','auto')
    assert status.success?,err
    cases=JSON.parse(out)
    assert_equal [32,4096,4096],cases.map { |c| c['physical_batch'] }
    refute cases.any? { |c| c['args'].include?('--experimental') }
  end

  def test_memory_attribution_plan
    args = ['--modes','ordinary','--contexts','65536','--batches','4096','--drm-card','/sys/class/drm/cardN']
    out,err,status=plan(*args,'--memory-attribution')
    assert status.success?,err
    assert_includes JSON.parse(out).first['args'],'--memory-attribution'
    out,err,status=plan(*args)
    assert status.success?,err
    refute_includes JSON.parse(out).first['args'],'--memory-attribution'
    _,err,status=plan('--memory-attribution','--experimental')
    refute status.success?
    assert_match(/requires ordinary/,err)
  end

  def test_invalid_batch_rejected
    _,err,status = plan('--experimental','--batches','33')
    refute status.success?
    assert_match(/unsupported prefill batch/,err)
  end
end

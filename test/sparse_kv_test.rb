require 'minitest/autorun'
require_relative '../lib/citron/sparse_kv'

class SparseKVTest < Minitest::Test
  K = Citron::SparseKV
  A = K::ALIGNMENT
  ENV_OK = {'CITRON_KV_HOST_BACKING'=>'1','CITRON_HOST_STAGING'=>'1','CITRON_VRAM_BUDGET_MIB'=>'16304','CITRON_VRAM_GUARD_MIB'=>'512','CITRON_VRAM_RESERVE_MIB'=>'512','CITRON_KV_HOST_BUDGET_MIB'=>'4096'}.freeze

  def test_only_whole_kv_pages_not_indexer
    layout = [[1,A/4,1],[4*A/4,A/4,4],[8*A/4,A/4,1]]
    assert_equal [[A,2*A],[8*A,3*A]],K.ranges(layout,3,12*A,env:ENV_OK)
    assert_equal [],K.ranges(layout,3,12*A,env:{})
    assert_equal [],K.ranges([[1,1,1]],1,A,env:ENV_OK)
  end

  def test_invalid_configuration_and_geometry
    assert_equal 4096*K::MIB,K.budget!(ENV_OK)
    assert_equal 0,K.budget!({})
    ENV_OK.keys.reject { |key| key=='CITRON_KV_HOST_BACKING' }.each do |key|
      assert_raises(ArgumentError) { K.budget!(ENV_OK.reject { |k,_| k==key }) }
    end
    assert_raises(ArgumentError) { K.enabled?({'CITRON_KV_HOST_BACKING'=>'yes'}) }
    assert_raises(ArgumentError) { K.budget!(ENV_OK.merge('CITRON_VRAM_GUARD_MIB'=>'511')) }
    assert_raises(RangeError) { K.ranges([[A/4,A/4,1]],3,3*A,env:ENV_OK) }
    assert_raises(ArgumentError) { K.ranges([[0,A/4,1],[A/4,A/4,1]],3,5*A,env:ENV_OK) }
    assert_raises(ArgumentError) { K.ranges([[0,-1,1]],3,A,env:ENV_OK) }
  end

  def test_minimum_spill_preserves_tail_and_exact_budget
    groups = [[[0,4*A],[8*A,2*A]],[[16*A,5*A]],[]]
    assert_equal [[[0,2*A],[8*A,A]],[[16*A,A]],[]],K.minimum_ranges(groups,3*A+1,4*A)
    assert_equal [[[0,A]],[],[]],K.minimum_ranges(groups,0,A)
    assert_equal groups,K.minimum_ranges(groups,11*A,11*A)
    assert_raises(ArgumentError) { K.minimum_ranges(groups,12*A,12*A) }
    assert_raises(ArgumentError) { K.minimum_ranges(groups,3*A+1,3*A) }
    assert_raises(ArgumentError) { K.minimum_ranges([[[1,A]]],A,A) }
    assert_raises(ArgumentError) { K.policy({'CITRON_KV_HOST_POLICY'=>'bad'}) }
  end

  def test_alignment_property
    rng = Random.new(17)
    1000.times do
      start = rng.rand(0..2*A/4)
      stride = rng.rand(1..4096)
      capacity = rng.rand(1..4096)
      ending = (start+stride*capacity)*4
      ranges = K.ranges([[start,stride,1]],capacity,ending,env:ENV_OK)
      expected = [ending/A-(start*4+A-1)/A,0].max*A
      assert_equal expected,ranges.sum(&:last)
      ranges.each do |lo,n|
        assert_equal 0,lo%A
        assert_equal 0,n%A
        assert_operator lo,:>=,start*4
        assert_operator lo+n,:<=,ending
      end
    end
  end
end

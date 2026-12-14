require 'minitest/autorun'
require_relative '../diagnostics/check-ordinary-batch'
class OrdinaryBatchAuditTest < Minitest::Test
  A=OrdinaryBatchAudit
  def packed(*rows)
    rows.flatten.pack('L<e'*rows.size)
  end
  def test_candidate_order_and_margins
    x=packed([3,0.5],[7,1.0],[8,0.25])
    y=packed([8,0.25],[7,0.875],[3,0.5])
    r=A.compare(x,y)
    assert r[:top1_equal]
    refute r[:same_bytes]
    assert_equal [7,7],r[:top1]
    assert_equal [0.5,0.375],r[:margins]
    assert_equal 3,r[:overlap]
    assert_equal 0.125,r[:max_common_logit_delta]
  end
  def test_mismatch_and_invalid_rows
    r=A.compare(packed([1,1.0],[2,0.5]),packed([2,2.0],[3,0.25]))
    refute r[:top1_equal]
    assert_equal 1,r[:overlap]
    assert_raises(ArgumentError) { A.candidates(packed([1,Float::NAN])) }
    assert_raises(ArgumentError) { A.candidates(packed([1,1.0],[1,0.5])) }
    assert_raises(ArgumentError) { A.candidates('bad') }
  end
end

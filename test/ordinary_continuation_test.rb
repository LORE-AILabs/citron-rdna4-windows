require 'minitest/autorun'
require_relative '../diagnostics/check-ordinary-continuation'

class OrdinaryContinuationTest < Minitest::Test
  C = OrdinaryContinuation

  def reference(ids, termination)
    {'ids'=>ids,'emitted'=>ids.size,'termination'=>termination}
  end

  def test_reference_summary_requires_exact_requested_emitted_and_termination
    line = "reference-greedy summary: #{{requested:4,emitted:2,termination:'eog',mode:'natural'}.to_json}\n"
    summary = C.reference_summary(line,requested:4,mode:'natural')
    assert_equal [4,2,'eog','natural'],[summary['requested'],summary['emitted'],summary['termination'],summary['mode']]
    assert_raises(ArgumentError) { C.reference_summary('log only',requested:4,mode:'natural') }
    assert_raises(ArgumentError) { C.reference_summary("#{C::SUMMARY_PREFIX}{broken\n",requested:4,mode:'natural') }
    assert_raises(ArgumentError) { C.reference_summary("#{C::SUMMARY_PREFIX}[]\n",requested:4,mode:'natural') }
    assert_raises(ArgumentError) { C.reference_summary(line,requested:5,mode:'natural') }
    assert_raises(ArgumentError) { C.reference_summary(line,requested:4,mode:'strict') }
    count = "reference-greedy summary: #{{requested:4,emitted:2,termination:'count',mode:'natural'}.to_json}"
    assert_raises(ArgumentError) { C.reference_summary(count,requested:4,mode:'natural') }
    eog_at_limit = "reference-greedy summary: #{{requested:2,emitted:2,termination:'eog',mode:'natural'}.to_json}"
    assert_raises(ArgumentError) { C.reference_summary(eog_at_limit,requested:2,mode:'natural') }
  end

  def test_parse_tokens_requires_exact_emitted_count_and_ids
    assert_equal [3,7],C.parse_tokens("3\n7\n",2)
    assert_raises(ArgumentError) { C.parse_tokens("3\n",2) }
    assert_raises(ArgumentError) { C.parse_tokens("3\nx\n",2) }
  end

  def test_natural_mode_accepts_identical_eog_position_and_rejects_different_termination
    ref = reference([3,7],'eog')
    result = C.compare(reference:ref,production:ref,requested:16,mode:'natural')
    assert result[:parity]
    assert_equal 'eog',result[:termination]
    assert_equal 2,result[:emitted]
    wrong_eog = C.compare(reference:ref,production:reference([3,7,9],'eog'),requested:16,mode:'natural')
    refute wrong_eog[:parity]
    assert_equal 'emitted token count differs',wrong_eog[:error]
    wrong_reason = C.compare(reference:ref,production:reference([3,7],'count'),requested:2,mode:'natural')
    refute wrong_reason[:parity]
  end

  def test_strict_mode_rejects_short_natural_termination_even_if_tokens_match
    ref = reference([3,7],'eog')
    strict = C.compare(reference:ref,production:ref,requested:16,mode:'strict')
    refute strict[:parity]
    assert_match(/strict continuation/,strict[:error])
    full = reference([3,7,9,11],'count')
    assert C.compare(reference:full,production:full,requested:4,mode:'strict')[:parity]
    short_prod = C.compare(reference:full,production:reference([3,7,9],'count'),requested:4,mode:'strict')
    refute short_prod[:parity]
    assert_match(/production/,short_prod[:error])
  end

  def test_mismatched_tokens_and_invalid_options_fail
    ref = reference([3,7,9],'count')
    mismatch = C.compare(reference:ref,production:reference([3,8,9],'count'),requested:3,mode:'natural')
    refute mismatch[:parity]
    assert_equal 'emitted tokens differ',mismatch[:error]
    assert_raises(ArgumentError) { C.validate_options(0,'natural') }
    assert_raises(ArgumentError) { C.validate_options(1,'unknown') }
  end
end

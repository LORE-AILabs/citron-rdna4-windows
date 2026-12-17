require 'minitest/autorun'
require_relative '../lib/citron/compute'

class LifetimeFailureTest < Minitest::Test
  def test_cleanup_continues_in_reverse_order_and_preserves_first_error
    lifetime = Citron::Compute::Lifetime.new
    calls = []
    first = RuntimeError.new('first')
    lifetime.defer { calls << :parent }
    lifetime.defer { calls << :second; raise 'second' }
    lifetime.defer { calls << :first; raise first }
    assert_same first, assert_raises(RuntimeError) { lifetime.close }
    assert_equal [:first, :second, :parent], calls
    lifetime.close
    assert_equal 3, calls.size
  end

  def test_close_without_failures_runs_every_callback_once_in_reverse_order
    lifetime = Citron::Compute::Lifetime.new
    calls = []
    lifetime.defer { calls << :parent }
    lifetime.defer { calls << :child }
    lifetime.close
    assert_equal [:child, :parent], calls
    lifetime.close
    assert_equal 2, calls.size
  end

  def test_close_without_callbacks_is_a_no_op
    assert_nil Citron::Compute::Lifetime.new.close
  end
end
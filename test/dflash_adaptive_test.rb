require 'minitest/autorun'
require_relative '../lib/citron/dflash2'

class DFlashAdaptiveTest < Minitest::Test
  Window = Citron::DFlash2::AdaptiveWindow

  def test_adaptive_can_bootstrap_without_prior_measurement
    window = Window.new
    12.times do
      assert_equal 2, window.choose([0.9, 0.7, 0.1], 0.35)
      window.observe(2, 0.02)
    end
    choice = window.choose([0.9, 0.7, 0.1], 0.35)
    assert choice.between?(0,3)
    window.observe([choice,2].min,0.02)
  end

  def test_first_choice_with_empty_proposals_and_zero_duration
    window = Window.new
    14.times do
      assert_equal 0, window.choose([], 0.35)
      window.observe(0,0.0)
    end
    assert_equal 0, window.choose([],0.35)
    assert_operator window.send(:cost,0), :>, 0.0
    assert window.send(:cost,0).finite?
  end

  def test_selected_prefix_limits_observations
    window = Window.new
    assert_equal 2, window.choose([0.7,0.6,0.2],0.5)
    window.observe(1,0.02)
    assert_equal 0,window.shortened
    assert_equal 0,window.lengthened
  end

  def test_bucket_range_is_bounded_even_at_one
    window = Window.new
    12.times do
      count = window.choose([1.0,0.5,0.0],0.35)
      window.observe([count,1].min,0.01)
    end
    assert window.choose([1.0,0.5,0.0],0.35).between?(0,3)
    (0..3).each { |n| assert_operator window.send(:cost,n), :>, 0.0 }
  end
end

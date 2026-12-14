require 'minitest/autorun'
require_relative '../lib/citron/prefill_policy'

class PrefillPolicyTest < Minitest::Test
  P = Citron::PrefillPolicy
  def test_checkpoint_span_allows_real_16k_batches
    assert_equal 8192,P.checkpoint_span(4096,{})
    assert_equal 16384,P.checkpoint_span(16384,{})
    assert_equal 32768,P.checkpoint_span(16384,{'CITRON_PREFILL_CHECKPOINT_TOKENS'=>'32768'})
    assert_equal 0,P.checkpoint_span(16384,{'CITRON_PREFILL_CHECKPOINT_TOKENS'=>'0'})
    %w[-1 nope 8192].each do |n|
      assert_raises(ArgumentError) { P.checkpoint_span(16384,{'CITRON_PREFILL_CHECKPOINT_TOKENS'=>n}) }
    end
    assert_equal 20660,P.next_boundary(0,20660,0)
    assert_equal 16384,P.next_boundary(0,20660,16384)
    assert_equal 20660,P.next_boundary(16384,20660,16384)
    assert_equal 32768,P.next_boundary(8193,65536,32768)
  end

  def test_reusable_tail_modes_are_descending_and_distinct
    assert_equal [[4096,20],[512,21],[32,14]],P.tail_modes(16384,nil,{})
    assert_equal [[1024,20],[128,21],[32,14]],P.tail_modes(4096,nil,{'CITRON_PREFILL_REUSABLE_TAILS'=>'1'})
    assert_equal [[512,20],[32,14]],P.tail_modes(4096,nil,{})
    assert_equal [[128,20],[32,14],[7,21]],P.tail_modes(4096,167,{})
  end

  def test_draft_injects_only_live_suffix_for_every_batch_partition
    [[4096,4096,4096,4096,4096,180],[16384,4096,128,32,20],[32]*64,[2048],[17]].each do |widths|
      stop = widths.sum
      first = 0
      calls = widths.flat_map do |n|
        chunks = P.draft_chunks(first,n,stop)
        chunks.each do |pos,count,source|
          assert_operator count,:<=,32
          assert_operator source,:>=,0
          assert_operator source+count,:<=,[n,2048].min
          assert_equal pos-first-[n-2048,0].max,source
        end
        first += n
        chunks
      end
      actual = calls.flat_map { |pos,n,_| (pos...pos+n).to_a }
      assert_equal ([stop-2048,0].max...stop).to_a,actual
    end
    assert_raises(ArgumentError) { P.draft_chunks(0,32,31) }
  end

  def test_transpose_grid_fits_vulkan_minimum_dispatch_limit
    [4096,8192,16384].product([1024,2048,4096,8192]).each do |batch,cols|
      x,y = P.transpose_grid(batch,cols)
      assert_operator x,:<=,65535
      assert_operator y,:<=,65535
      assert_equal batch*cols/1024,x*y
    end
    assert_equal [16384,4],P.transpose_grid(16384,4096)
    assert_equal [16384,8],P.transpose_grid(16384,8192)
    assert_raises(ArgumentError) { P.transpose_grid(16384,1025) }
  end

  def test_kernel_modes_fail_closed
    assert_equal '128',P.kernel_choice('MODE',%w[64 128],'128',{})
    assert_equal '64',P.kernel_choice('MODE',%w[64 128],'128',{'MODE'=>'64'})
    assert_raises(ArgumentError) { P.kernel_choice('MODE',%w[64 128],'128',{'MODE'=>'256'}) }
  end
end

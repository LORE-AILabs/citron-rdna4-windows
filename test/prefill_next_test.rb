require 'minitest/autorun'
require_relative '../lib/citron/prefill_policy'

class PrefillNextTest < Minitest::Test
  P = Citron::PrefillPolicy
  SHORT = {'CITRON_PREFILL_SHORT_TAILS'=>'1','CITRON_RDNA4_DELTA_PARITY'=>'1'}.freeze

  def test_short_modes_do_not_overlap_existing_commands
    modes = P.tail_modes(4096,nil,SHORT,committed_short:true)
    assert_equal [[1024,20],[128,21],[32,14],[8,26]],modes
    assert_equal [[4096,20],[512,21],[32,14],[8,26]],P.tail_modes(16384,nil,SHORT,committed_short:true)
    assert_empty modes.map(&:last) & [0,1,2,3,4,5,6,7,8,9,10,11,12,13,15,16,17,18,19,22,23,24,25]
    assert_equal modes.map(&:last).uniq,modes.map(&:last)
    assert_equal [[512,20],[32,14]],P.tail_modes(4096,nil,{})
    assert_equal P.tail_modes(4096,167,{}),P.tail_modes(4096,167,SHORT,committed_short:true)
    assert_raises(ArgumentError) { P.tail_modes(4096,nil,{'CITRON_PREFILL_SHORT_TAILS'=>'x'},committed_short:true) }
  end

  def test_exact_partition_for_every_tail
    [4096,8192,16384].each do |batch|
      modes = P.tail_modes(batch,nil,SHORT,committed_short:true)
      (0...batch).each do |length|
        remainder = length
        calls = 0
        consumed = modes.sum do |width,_|
          n,remainder = remainder.divmod(width)
          calls += n
          n*width
        end
        assert_equal length,consumed+remainder
        assert_operator remainder,:<,8
        assert_operator calls+remainder,:<=,length
      end
    end
    # Observed request: 28 scalar rows become three committed 8-row blocks plus four scalar rows.
    assert_equal [8,8,8,1,1,1,1],P.each_batch(28,4096,P.tail_modes(4096,nil,SHORT,committed_short:true)).map { |_,width,_| width }
  end

  def test_actual_prefill_dispatch_sequence
    tails = P.tail_modes(4096,nil,SHORT,committed_short:true)
    rows = P.each_batch(21137,4096,tails).to_a
    assert_equal [4096]*5+[128]*5+[8,8,1],rows.map { |r| r[1] }
    assert_equal [1]*5+[21]*5+[26,26,0],rows.map(&:last)
    assert_equal (0...21137).to_a,rows.flat_map { |offset,width,_| (offset...offset+width).to_a }
    assert_equal [[0,8,26]],P.each_batch(8,4096,tails).to_a
    assert_empty P.each_batch(0,4096,tails).to_a
    assert_equal [[0,1,0],[1,1,0]],P.each_batch(2,1,[]).to_a
    assert_raises(ArgumentError) { P.each_batch(8,4096,[[8,4]]).to_a }
    assert_raises(ArgumentError) { P.each_batch(8,4096,[[8,22]]).to_a }
    assert_raises(ArgumentError) { P.each_batch(8,4096,[[8,25],[16,26]]).to_a }
    assert_raises(ArgumentError) { P.each_batch(8,4096,[[16,25],[8,25]]).to_a }
  end

  def test_committed_tail_fails_closed_for_incompatible_graphs
    opts = {ordinary:false,split_ffn:false,looped:false,env:SHORT}
    assert P.validate_committed_short!(4096,nil,**opts)
    refute P.validate_committed_short!(4096,23,**opts)
    refute P.validate_committed_short!(768,nil,**opts)
    refute P.validate_committed_short!(4096,nil,**opts.merge(env:{}))
    [:ordinary,:split_ffn,:looped].each do |key|
      assert_raises(ArgumentError) { P.validate_committed_short!(4096,nil,**opts.merge(key=>true)) }
    end
    assert_raises(ArgumentError) { P.validate_committed_short!(4096,nil,**opts.merge(env:SHORT.merge('CITRON_RDNA4_DELTA_PARITY'=>'0'))) }
    assert_raises(ArgumentError) { P.validate_committed_short!(4096,nil,**opts.merge(env:SHORT.merge('CITRON_REPLAY'=>'op1'))) }
    refute_includes P.tail_modes(4096,nil,SHORT),[8,26]
    assert_raises(ArgumentError) { P.each_batch(16,4096,[[16,26]]).to_a }
    assert_raises(ArgumentError) { P.each_batch(16,4096,[[16,25]]).to_a }
  end

  def test_variant_selection
    direct = {'CITRON_RDNA4_PREFILL_OPERANDS'=>'direct'}
    stream = {'CITRON_RDNA4_PREFILL_GRID'=>'stream'}
    assert_equal({dense:'qwen4_dense_wmma',backbone:'qwen4_backbone_wmma',routed:'qwen4_routed_wmma'},P.wmma_variants(128,64,{}))
    assert_equal 'qwen4_backbone_wmma64',P.wmma_variants(64,32,{})[:backbone]
    assert_equal 'qwen4_routed_wmma_k32',P.wmma_variants(64,32,{})[:routed]
    assert_equal 'qwen4_dense_wmma_direct',P.wmma_variants(128,64,direct)[:dense]
    assert_equal 'qwen4_backbone_wmma_direct',P.wmma_variants(128,64,direct)[:backbone]
    assert_equal 'qwen4_routed_wmma_direct',P.wmma_variants(128,64,direct)[:routed]
    assert_equal 'qwen4_routed_wmma_stream',P.wmma_variants(128,64,stream)[:routed]
    assert_equal 'qwen4_routed_wmma_direct_stream',P.wmma_variants(128,64,direct.merge(stream))[:routed]
    assert_raises(ArgumentError) { P.wmma_variants(64,64,direct) }
    assert_raises(ArgumentError) { P.wmma_variants(128,32,direct) }
    assert_raises(ArgumentError) { P.wmma_variants(128,32,stream) }
    assert_raises(ArgumentError) { P.wmma_variants(128,64,{'CITRON_RDNA4_PREFILL_GRID'=>'bad'}) }
  end

  def test_rdna4_packed_operand_address_coverage
    # Each wave32 lane owns four packed FP16 pairs for its eight elements.
    # Test the mathematical mapping only; the device diagnostic tests shader bytes.
    [36,20].each do |stride|
      [0,8].each do |offset|
        indices = 32.times.flat_map do |lane|
          4.times.map { |pair| offset+(lane%16)*stride+(lane/16)*4+pair }
        end
        expected = 16.times.flat_map { |row| (offset+row*stride...offset+row*stride+8).to_a }
        assert_equal expected.sort,indices.sort
      end
    end
  end
end

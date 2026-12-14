require 'minitest/autorun'
require 'tempfile'
require_relative '../lib/citron'

class NativeTest < Minitest::Test
  def test_native_conversion_respects_ruby_string_ownership
    packed = [1.5, -2.0].pack('e*')
    original = 'abcd'
    output = original.dup
    Citron::Weights.ggml_fp32_to_fp16_row(packed, output, 2)
    assert_equal [0x3e00, 0xc000], output.unpack('S<*')
    assert_equal 'abcd', original
    assert_raises(FrozenError) { Citron::Weights.ggml_fp32_to_fp16_row(packed, original.freeze, 2) }
    assert_raises(RangeError) { Citron::Weights.ggml_fp32_to_fp16_row(packed, 'abc', 2) }
  end

  def test_mapped_rows_rejects_bad_rank_and_type
    tensor = Citron::GGUF::Tensor
    [[128], [128,2,1], [128,0], [128,2**32]].each do |dims|
      assert_raises(ArgumentError) { Citron::Weights::MappedRows.new('/unused',tensor.new('x',dims,'IQ4_NL',0)) }
    end
    assert_raises(ArgumentError) { Citron::Weights::MappedRows.new('/unused',tensor.new('x',[128,2],'unknown',0)) }
  end

  def test_mapping_views_track_bounds_and_lifetime
    Tempfile.create('citron-weights') do |f|
      f.write('01234567')
      f.flush
      mapping = Citron::Weights.map_weights(f.fileno, f.size)
      view = (mapping + 2) + 3
      GC.compact
      assert_equal '567', view[0, 3]
      assert_raises(RangeError) { view[2, 2] }
      assert_raises(IOError) { view[0, 1] = 'x' }
      Citron::Weights.unmap_weights(mapping)
      assert_raises(IOError) { view[0, 1] }
    end
  end
end

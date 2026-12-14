require 'minitest/autorun'
require_relative '../lib/citron/parameter_layout'

class ParameterLayoutTest < Minitest::Test
  P = Citron::ParameterLayout
  def test_wide_relocation_preserves_uint32_literals
    p = P.new(true)
    assert_equal 1<<32,p.temporary_base
    values = [0xffffffff,0x80000000,0x40000000,p.temporary_base+0x80000000,7]
    blob = p.dispatch(values)
    assert_equal 128,blob.bytesize
    assert_equal 16,p.word_count(blob)
    assert_equal values,p.decode(blob).first(values.size)
    native = p.relocate(blob, ->(w) { w>=p.temporary_base ? 0x40000000+256 : w })
    assert_equal 64,native.bytesize
    assert_equal [0xffffffff,0x80000000,0x40000000,0x40000100,7]+[0]*11,native.unpack('L*')
  end

  def test_narrow_abi_unchanged
    p = P.new(false)
    assert_equal 1<<31,p.temporary_base
    words = [1,2,0xffffffff,0]
    assert_equal words.pack('L*').ljust(64,"\0"),p.dispatch(words)
    assert_equal words.pack('L*'),p.relocate(p.encode(words),->(w){w})
    assert_equal 4,p.word_count(p.encode(words))
  end

  def test_rejects_invalid_operands
    p = P.new(true)
    assert_raises(RangeError) { p.encode([-1]) }
    assert_raises(RangeError) { p.encode([1<<64]) }
    assert_raises(RangeError) { p.relocate(p.encode([p.temporary_base]),->(w){w}) }
    assert_raises(ArgumentError) { p.dispatch([0]*17) }
    assert_raises(ArgumentError) { p.decode('a') }
    assert_raises(ArgumentError) { p.word_count('a') }
  end

  def test_parameter_table_offsets_are_native_word_counts
    p = P.new(true)
    table = p.dispatch([1,p.temporary_base])+p.dispatch([2,p.temporary_base+4096])
    assert_equal 32,p.word_count(table)
    native=p.relocate(table,->(w){w>=p.temporary_base ? w-p.temporary_base+32 : w})
    assert_equal 128,native.bytesize
    assert_equal [1,32],native.unpack('L*').first(2)
    assert_equal [2,4128],native.unpack('L*')[16,2]
  end
end

require 'minitest/autorun'
require_relative '../lib/citron/iq3_soa'
class IQ3SoATest < Minitest::Test
  S=Citron::IQ3SoA
  def test_roundtrip
    rng=Random.new(42)
    [[256,4,1],[512,8,2],[2048,32,3],[4096,16,1]].each do |k,n,e|
      raw=rng.bytes(k/256*n*e*98)
      packed=S.pack(raw,k,n,e)
      assert_equal raw.bytesize,packed.bytesize
      assert_equal raw,S.unpack(packed,k,n,e)
    end
  end
  def test_golden
    raw=(0...8).map { |i| ([i]*2+[i+16]*64+[i+32]*32).pack('C*') }.join
    packed=S.pack(raw,512,4)
    assert_equal [16,18,20,22,17,19,21,23].flat_map { |v| [v]*64 }.pack('C*'),packed.byteslice(0,512)
    assert_equal [32,34,36,38,33,35,37,39].flat_map { |v| [v]*32 }.pack('C*'),packed.byteslice(512,256)
    assert_equal [0,2,4,6,1,3,5,7].flat_map { |v| [v]*2 }.pack('C*'),packed.byteslice(768,16)
  end
  def test_reject
    [[0,4,1],[257,4,1],[256,3,1],[256,4,0],[256,4,1.5]].each do |dims|
      assert_raises(ArgumentError) { S.pack('',*dims) }
    end
    assert_raises(ArgumentError) { S.pack('x',256,4) }
    assert_raises(RangeError) { S.geometry(2**40,4,1) }
    refute S.aligned?(256,4,1)
    assert S.aligned?(4096,4,1)
  end
end

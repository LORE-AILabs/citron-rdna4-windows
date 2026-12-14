require 'minitest/autorun'
require_relative '../lib/citron/long_context_prefill'

class LongContextPrefillTest < Minitest::Test
  P = Citron::LongContextPrefill
  Graph = Struct.new(:host_kv_bytes)
  class MockCompute
    attr_reader :calls, :errors
    def initialize(fail_at = nil, status = -4)
      @fail_at, @status, @calls, @errors = fail_at,status,[],[]
    end
    def run_chain(chain, count, mode)
      @calls << [chain,count,mode]
      @calls.size == @fail_at ? @status : 0
    end
    def check(status, operation)
      @errors << [status,operation]
      raise RuntimeError, operation
    end
  end

  def test_only_long_sparse_prefill_is_serialized
    resident=[[Graph.new(0),:a,nil]]
    sparse=[[Graph.new(2*1024**2),:b,nil]]
    refute P.enabled?(65536,sparse)
    refute P.enabled?(131072,sparse)
    refute P.enabled?(262144,resident)
    assert P.enabled?(262144,resident+sparse)
    assert P.serial?(true,1,nil,false)
    refute P.serial?(false,1,nil,false)
    refute P.serial?(true,1,6,false)
    refute P.serial?(true,1,nil,true)
    ([0,2,3,4,5,6,7,14,20,21,24,26]).each { |mode| refute P.serial?(true,mode,nil,false) }
  end

  def test_order_and_optional_head
    [false,true].each do |head|
      c=MockCompute.new
      P.submit([:a,:b,:head],head:head,position:106496,compute:c)
      expected=[ [[:a],1,1], [[:b],1,1] ]
      expected << [[:head],1,1] if head
      assert_equal expected,c.calls
      assert_empty c.errors
    end
  end

  def test_device_lost_aborts_at_exact_group_without_retry
    c=MockCompute.new(2)
    error=assert_raises(RuntimeError) { P.submit([:a,:b,:c,:head],head:false,position:106496,compute:c) }
    assert_match(/group=2\/3.*position=106496/,error.message)
    assert_equal [[[:a],1,1],[[:b],1,1]],c.calls
    assert_equal [-4,error.message],c.errors.first
    assert_raises(ArgumentError) { P.submit([:head],head:false,position:0,compute:c) }
  end
end

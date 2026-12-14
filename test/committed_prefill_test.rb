require 'minitest/autorun'
require_relative '../lib/citron/committed_prefill'

class CommittedPrefillTest < Minitest::Test
  class Backend
    def initialize(events) = @events = events
    def begin_extra(ctx,slot) = (@events << [:begin,ctx,slot]; 0)
    def check(status,_operation=nil) = (raise('native failure') unless status.zero?)
    def local_copies(ctx,data,count) = @events << [:copy,ctx,data.unpack('Q*'),count]
    def finish(ctx) = (@events << [:finish,ctx]; 0)
    def output(ctx,offset,bytes) = @events << [:output,ctx,offset,bytes]
  end

  class Graph
    include Citron::CommittedPrefill
    SAVE = 5
    RESTORE = 6
    COMMIT_MODES = {8=>24}.freeze
    attr_reader :events, :dispatches
    def initialize
      @events = []
      @backend = Backend.new(@events)
      @tail_modes = [[8,26]]
      @delta_parity = true
      @split_ffn = false
      @dispatches = [[:existing_verifier_commands]]
      @verify = {8=>[0,'',@dispatches]}
      @copies = [[10,20,4],[30,40,8],[50,60,2]]
      @prefix_states = {10=>100,50=>200}
      @recurrent_commits = [[1000,2000,30,4,8],[3000,4000,70,4,8]]
      @eps = 12345
      @commit_kernel = 99
    end
    def tail = record_committed_tail(:ctx,:prev,compute:@backend)
    def state(mode,rows) = record_state_mode(:ctx,mode,rows,compute:@backend)
    def record_prompt_rows(ctx,prev,width,dispatches) = @events << [:rows,ctx,prev,width,dispatches]
    def record_aux_outputs(ctx,width) = @events << [:features,ctx,width]
    def record_grid(ctx,kernel,params,x,y,independent) = @events << [:grid,ctx,kernel,params.unpack('L16'),x,y,independent]
  end

  def test_fused_command_has_exact_verified_rows_and_all_accepted_commit
    g = Graph.new
    g.tail
    e = g.events
    assert_equal [:begin,:rows,:features,:copy,:grid,:grid,:finish],e.map(&:first)
    assert_equal [:begin,:ctx,24],e.first
    assert_same g.dispatches,e[1].last
    assert_equal [:rows,:ctx,:prev,8,g.dispatches],e[1]
    assert_equal [:features,:ctx,8],e[2]
    assert_equal [:copy,:ctx,[128*4,10*4,4*4,214*4,50*4,2*4],2],e[3]
    assert_equal [1000,2000,30,0,4,8,8,0,12345]+[0]*7,e[4][3]
    assert_equal [3000,4000,70,0,4,8,8,0,12345]+[0]*7,e[5][3]
    assert_equal [64,1,true],e[4].last(3)
    assert_equal [64,1,false],e[5].last(3)
    assert_equal [:finish,:ctx],e.last
  end

  def test_disabled_and_unsupported_paths_fail_before_recording
    g = Graph.new
    g.instance_variable_set(:@tail_modes,[])
    g.tail
    assert_empty g.events
    [[:@delta_parity,false],[:@split_ffn,true],[:@raw_logits,123]].each do |name,value|
      g = Graph.new
      g.instance_variable_set(name,value)
      assert_raises(RuntimeError) { g.tail }
      assert_empty g.events
    end
    g = Graph.new
    g.instance_variable_set(:@verify,{})
    assert_raises(KeyError) { g.tail }
    assert_empty g.events
  end

  def test_existing_save_restore_and_head_audit_unchanged
    g = Graph.new
    g.state(5,nil)
    assert_equal [[:copy,:ctx,[10,20,4,30,40,8,50,60,2].map { |v| v*4 },3]],g.events
    g.events.clear
    g.state(6,nil)
    assert_equal [[:copy,:ctx,[20,10,4,40,30,8,60,50,2].map { |v| v*4 },3]],g.events
    g.events.clear
    g.instance_variable_set(:@raw_logits,15)
    g.instance_variable_set(:@vocab_size,100)
    g.state(5,nil)
    assert_equal [:output,:ctx,60,400],g.events.last
  end
end

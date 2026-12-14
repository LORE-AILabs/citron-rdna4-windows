require 'minitest/autorun'
require_relative '../lib/citron/dflash_verification'

class DFlashVerificationTest < Minitest::Test
  V = Citron::DFlashVerification
  class Target
    attr_reader :position, :inputs
    def initialize(rows)
      @rows, @position, @inputs = rows, 100, []
    end
    def step(id)
      @inputs << id
      @position += 1
      @rows.fetch(@inputs.size-1)
    end
  end
  class Draft
    attr_reader :injections
    def initialize(target)
      @target, @injections = target, []
    end
    def inject(pos,n)
      raise 'feature position mismatch' unless @target.position==pos+n
      @injections << [pos,n,@target.inputs.last]
    end
  end
  def row(id) = [id,1.0].pack('L<e')
  def proposal(id) = [id,{id=>1.0}]
  def sampling = Citron::Sampling.new(temperature:0)

  def test_mode_validation
    assert_equal 'block',V.mode({})
    assert_equal 'scalar',V.mode({'CITRON_DFLASH_VERIFY'=>'scalar'})
    assert_raises(ArgumentError) { V.mode({'CITRON_DFLASH_VERIFY'=>'unknown'}) }
  end

  def test_scalar_matches_block_and_never_steps_rejected_suffix
    (0..7).each do |n|
      proposals = (1..n).map { |i| proposal(i) }
      (0..n).each do |keep|
        rows = (0..n).map { |i| row(i==keep ? 99 : i+1) }
        target = Target.new(rows)
        draft = Draft.new(target)
        block = V.accept(proposals,sampling,Random.new(42)) { |i| rows.fetch(i) }
        scalar = V.scalar(target,draft,10,proposals,sampling,Random.new(42))
        assert_equal [keep,99],scalar.first(2)
        assert_equal block.first(2),scalar.first(2)
        assert_equal [10]+(1..keep).to_a,target.inputs
        assert_equal 101+keep,target.position
        assert_equal target.inputs.each_with_index.map { |id,i| [100+i,1,id] },draft.injections
      end
    end
  end

  def test_sampled_control_uses_same_rejection_sampler
    rows = [[1,0.8,2,0.2].pack('L<eL<e'),[3,0.6,4,0.4].pack('L<eL<e')]
    proposals = [[1,{1=>0.2,2=>0.8}]]
    sampler = Citron::Sampling.new(temperature:0.7,top_p:1.0)
    100.times do |seed|
      target = Target.new(rows)
      draft = Draft.new(target)
      expected = V.accept(proposals,sampler,Random.new(seed)) { |i| rows.fetch(i) }
      actual = V.scalar(target,draft,10,proposals,sampler,Random.new(seed))
      assert_equal expected.first(2),actual.first(2)
      assert_equal 1+actual.first,target.inputs.size
    end
  end
  # Correction must reproduce the target probability even when the draft's
  # top-16 proposal distribution q is very different. Same-seed output
  # identity is not required for sampled speculative decoding.
  def test_sampled_rejection_correction_preserves_target_distribution
    q = {1=>0.2, 2=>0.7, 3=>0.1}
    p = {1=>0.7, 2=>0.2, 3=>0.1}
    row = p.flat_map { |id,prob| [id,Math.log(prob)] }.pack('L<e'*p.size)
    sampler = Citron::Sampling.new(temperature:1.0,top_p:1.0,min_p:0.0)
    rng = Random.new(901)
    counts = Hash.new(0)
    accepted = 0
    trials = 30_000
    trials.times do
      id = Citron::Sampling.draw(q,rng)
      keep,correction, = V.accept([[id,q]],sampler,rng) { |_| row }
      accepted += keep
      counts[keep == 1 ? id : correction] += 1
    end
    assert_equal trials,counts.values.sum
    p.each { |id,prob| assert_in_delta prob,counts[id].to_f/trials,0.015 }
    assert_in_delta 0.5,accepted.to_f/trials,0.015
  end

  def test_sampled_rejection_with_nucleus_and_min_p_filters
    q = {1=>0.1, 2=>0.65, 3=>0.25}
    row = [1,Math.log(0.6),2,Math.log(0.3),3,Math.log(0.1)].pack('L<e'*3)
    sampler = Citron::Sampling.new(temperature:1,top_p:0.85,min_p:0.2)
    expected = sampler.target(row)
    assert_equal [1,2],expected.keys
    rng = Random.new(902)
    counts = Hash.new(0)
    trials = 30_000
    trials.times do
      id = Citron::Sampling.draw(q,rng)
      keep,correction, = V.accept([[id,q]],sampler,rng) { |_| row }
      counts[keep == 1 ? id : correction] += 1
    end
    assert_equal 0, counts[3], 'filtered target must never output the excluded token'
    assert_in_delta 2.0/3, counts[1].to_f/trials, 0.015
    assert_in_delta 1.0/3, counts[2].to_f/trials, 0.015
  end

end

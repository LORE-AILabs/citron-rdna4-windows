require 'minitest/autorun'
require_relative '../diagnostics/soak-validation'
class SoakValidationTest < Minitest::Test
  S = CitronSoak
  def records
    state = {'graph_ready'=>true,'busy'=>false,'queued_requests'=>0,'last_outcome'=>'completed'}
    before = {'started'=>7,'completed'=>7,'failed'=>0,'cancelled'=>0}
    samples = 30.times.map do |i|
      {'event'=>'sample','requests'=>3*(i+1),'seconds'=>60*(i+1),
       'memory'=>{'vram_bytes'=>14_000*S::MIB,'gtt_bytes'=>3000*S::MIB,'rss_kib'=>500_000},'status'=>state.dup}
    end
    [{'event'=>'metrics_before','counters'=>before},{'event'=>'client_disconnected'},*samples,
     {'event'=>'metrics_after','counters'=>{'started'=>98,'completed'=>97,'failed'=>0,'cancelled'=>1},'status'=>state.dup}]
  end
  def test_pass_and_metric_parser
    result = S.validate(records)
    assert_equal 90,result[:requests]
    assert_equal 30,result[:samples]
    assert_equal 1,result[:deltas]['cancelled']
    assert_equal({'started'=>2,'completed'=>1,'failed'=>0,'cancelled'=>1},S.counters("citron_requests_started_total 2\ncitron_requests_completed_total 1\ncitron_requests_failed_total 0\ncitron_requests_cancelled_total 1\n"))
    assert_raises(ArgumentError) { S.counters('') }
  end
  def test_reject_incomplete_or_unobserved_cancel
    r=records; r.shift
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r.last['counters']['cancelled']=0
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r.last['counters']['failed']=1
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r[3]['status']['queued_requests']=1
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r[4]['memory'].delete('gtt_bytes')
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r[4]['seconds']+=121
    assert_raises(ArgumentError) { S.validate(r) }
  end
  def test_late_growth_and_warmup
    r=records; r[2]['memory']['rss_kib']-=400_000
    assert_equal 90,S.validate(r)[:requests]
    r=records; r[24..31].each { |s| s['memory']['rss_kib']+=200_000 }
    assert_raises(ArgumentError) { S.validate(r) }
    r=records; r[5]['memory']['gtt_bytes']+=513*S::MIB
    assert_raises(ArgumentError) { S.validate(r) }
  end
end

require 'minitest/autorun'
require 'timeout'
require_relative '../lib/citron/monitoring'

class MonitoringTest < Minitest::Test
  M = Citron::Monitoring
  Request = Struct.new(:path,:request_method)
  class Response
    attr_accessor :body,:status
    def initialize = (@headers = {}; @status = 200)
    def []=(key,value); @headers[key] = value; end
    def [](key) = @headers[key]
  end
  class App
    include Citron::MonitoringRoutes
    include Citron::ModelIdentity
    attr_reader :monitor
    def initialize
      configure_model_name('original','swift-qwen4')
      @monitor = Citron::Monitoring.new
      @cache = Struct.new(:graph_ready?).new(false)
      @capacity = 65536
      @metrics_enabled = true
      @draft = 'private-file.gguf'
    end
    def request(path,method='GET')
      res = Response.new
      res['Content-Type'] = 'application/json'
      [monitoring_response(Request.new(path,method),res),res]
    end
    def error(res,status,message)
      res.status = status
      res.body = JSON.generate(error:message)
    end
    def identify(original,name) = configure_model_name(original,name)
    def accepts?(name) = known_model?(name)
  end

  def sample
    ['length',{}, {prompt_n:10,cache_n:3,predicted_n:8,prompt_ms:20.0,predicted_ms:40.0,
      prompt_per_second:500.0,predicted_per_second:175.0,
      speculation:{rounds:2,proposed:9,accepted:6,acceptance:6.0/9}}]
  end

  def test_counters_and_prometheus_units
    m = M.new
    slot = Mutex.new
    assert_equal sample,m.run(slot) { sample }
    m.run(slot) { sample }
    s = m.snapshot
    assert_equal [2,2,20,6,16,4,18,12,0,0],s.values_at(:requests_started,:requests_completed,:prompt_tokens,:cached_tokens,:output_tokens,:draft_rounds,:draft_proposed,:draft_accepted,:active,:queued)
    assert_in_delta 0.04,s[:prompt_seconds]
    assert_in_delta 0.08,s[:decode_seconds]
    assert_equal 'completed',s[:last_outcome]
    text = m.prometheus(graph_ready:true)
    assert_includes text,"# TYPE citron_prompt_tokens_total counter\ncitron_prompt_tokens_total 20\n"
    assert_includes text,"citron_graph_ready 1\n"
    assert_includes text,"citron_last_decode_tokens_per_second 175.0\n"
    assert_includes text,"citron_last_draft_acceptance #{6.0/9}\n"
    assert text.end_with?("\n")
  end

  def test_errors_and_cancellation_do_not_count_success_tokens
    m = M.new
    assert_raises(RuntimeError) { m.run(Mutex.new) { raise 'failure' } }
    assert_raises(Errno::EPIPE) { m.run(Mutex.new) { raise Errno::EPIPE } }
    s = m.snapshot
    assert_equal [2,0,1,1,0,0,0],s.values_at(:requests_started,:requests_completed,:requests_failed,:requests_cancelled,:active,:queued,:output_tokens)
    assert_equal 'cancelled',s[:last_outcome]
    assert_nil s[:last_timings]
    refute_includes m.prometheus(graph_ready:false),'last_draft_acceptance'
  end

  def test_scrape_while_running_and_queued_does_not_wait_for_inference
    m = M.new
    slot = Mutex.new
    entered = Queue.new
    finish = Queue.new
    a = Thread.new { m.run(slot) { entered << true; finish.pop; sample } }
    b = nil
    Timeout.timeout(2) do
      entered.pop
      b = Thread.new { m.run(slot) { sample } }
      Thread.pass until m.snapshot[:queued]==1
      assert_equal [1,1],m.snapshot.values_at(:active,:queued)
      assert_includes m.prometheus(graph_ready:false),"citron_active_requests 1\n"
    end
  ensure
    finish << true
    a&.join
    b&.join
    assert_equal [0,0,2],m.snapshot.values_at(:active,:queued,:requests_completed)
  end

  def test_health_status_metrics_and_methods
    app = App.new
    Citron::MonitoringRoutes::HEALTH.each do |path|
      found,res = app.request(path)
      assert found
      assert_equal 200,res.status
      assert_equal({'status'=>'ok'},JSON.parse(res.body))
    end
    _,res = app.request('/readyz')
    assert_equal({'status'=>'ok','graph_ready'=>false},JSON.parse(res.body))
    _,res = app.request('/api/status')
    status = JSON.parse(res.body)
    assert_equal ['swift-qwen4',65536,false,false,0,true],status.values_at('model','context_size','graph_ready','busy','queued_requests','draft_enabled')
    refute_includes res.body,'private-file'
    _,res = app.request('/metrics','HEAD')
    assert_equal M::CONTENT_TYPE,res['Content-Type']
    assert_includes res.body,"citron_graph_ready 0\n"
    _,res = app.request('/api/health','POST')
    assert_equal 405,res.status
    assert_equal 'GET, HEAD',res['Allow']
    refute app.request('/api/missing').first
    app.instance_variable_set(:@metrics_enabled,false)
    assert_equal 404,app.request('/metrics').last.status
  end

  def test_model_alias_backward_compatibility_and_validation
    app = App.new
    assert app.accepts?('swift-qwen4')
    assert app.accepts?('original')
    refute app.accepts?('other')
    ['', ' x', "x\n",7].each { |bad| assert_raises(ArgumentError) { app.identify('original',bad) } }
    app.identify('original',nil)
    assert app.accepts?('original')
    refute app.accepts?('swift-qwen4')
  end
end

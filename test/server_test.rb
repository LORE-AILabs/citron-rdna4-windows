require 'minitest/autorun'
require 'stringio'
require 'net/http'
require 'tmpdir'
require 'timeout'
require_relative '../lib/citron/server'

class ServerTest < Minitest::Test
  Request = Struct.new(:path,:request_method,:body) do
    def [](name) = (name == 'content-type' ? 'application/json' : nil)
    def body
      data = values[2]
      return data unless block_given?
      yield data if data
    end
  end
  Response = Struct.new(:status,:body,:chunked) do
    def []=(key,value)
      (@headers ||= {})[key] = value
    end
  end

  def setup
    @server = Citron::Server.allocate
    @server.instance_variable_set(:@capacity, 128)
    @server.instance_variable_set(:@tuning, Citron::Tuning.new)
    @server.send(:configure_model_name,'test-model',nil)
    @server.instance_variable_set(:@monitor,Citron::Monitoring.new)
    @server.instance_variable_set(:@metrics_enabled,true)
    @server.instance_variable_set(:@reasoning, 'off')
    @server.instance_variable_set(:@seed, 1)
    @server.instance_variable_set(:@sampling_options, {})
    @server.instance_variable_set(:@slot, Mutex.new)
    @cache = Struct.new(:cached_tokens).new(0)
    @cache.define_singleton_method(:generate) { }
    @cache.define_singleton_method(:graph_ready?) { false }
    @server.instance_variable_set(:@cache, @cache)
  end

  def test_close_cleans_vocab_even_when_cache_cleanup_fails
    server = Citron::Server.allocate
    cache = Object.new
    cache.define_singleton_method(:close) { raise 'cleanup failed' }
    server.instance_variable_set(:@cache, cache)
    vocab = Object.new
    server.instance_variable_set(:@vocab, vocab)
    closed = []
    Citron::Vocab.stub(:close, ->(v) { closed << v }) do
      error = assert_raises(RuntimeError) { server.close }
      assert_equal 'cleanup failed', error.message
    end
    assert_equal [vocab], closed
  end

  def test_close_cleans_cache_then_vocab_in_order
    server = Citron::Server.allocate
    calls = []
    cache = Object.new
    cache.define_singleton_method(:close) { calls << :cache }
    server.instance_variable_set(:@cache, cache)
    vocab = Object.new
    server.instance_variable_set(:@vocab, vocab)
    Citron::Vocab.stub(:close, ->(_v) { calls << :vocab }) do
      server.close
    end
    assert_equal [:cache, :vocab], calls
  end

  def request(data, path = '/v1/chat/completions', pieces: [])
    res = Response.new(200)
    req = Request.new(path, 'POST', JSON.generate(data))
    Citron::Vocab.stub(:tokens,[11,12]) do
      Citron::Vocab.stub(:piece, ->(_,i) { pieces.fetch(i) }) do
        generate = lambda do |ids, limit, timings:, sampling:, seed:, **, &emit|
          yield sampling, seed, limit if block_given?
          timings.start_prompt(ids.size - @cache.cached_tokens - (limit.zero? ? 1 : 0), @cache.cached_tokens)
          timings.finish_prompt
          pieces.each_index(&emit) unless limit.zero?
        end
        @cache.stub(:generate, generate) do
          @server.handle(req,res)
          if res.chunked
            io = StringIO.new
            res.body.call(io)
            res.body = io.string
          end
        end
      end
    end
    [res.status,res.body]
  end

  def test_monitoring_routes_are_mounted_on_real_http_server
    Dir.mktmpdir do |dir|
      server = @server.http('127.0.0.1',0,dir)
      port = server.listeners.first.addr[1]
      worker = Thread.new { server.start }
      begin
        Net::HTTP.start('127.0.0.1',port,nil,open_timeout:2,read_timeout:2) do |http|
          %w[/api/health /api/status /healthz /livez /readyz /metrics /api/metrics /v1/health /status /v1/models].each do |path|
            assert_equal '200',http.get(path).code,path
          end
          assert_equal '405',http.post('/api/health','').code
          assert_equal '404',http.get('/api/unknown').code
          result = http.head('/metrics')
          assert_equal '200',result.code
          assert_match(/text\/plain/,result['Content-Type'])
          assert_nil result.body
        end
      ensure
        server.shutdown
        worker.join
      end
    end
  end

  def test_headless_http_does_not_expose_working_directory
    server = @server.http('127.0.0.1',0,nil)
    port = server.listeners.first.addr[1]
    worker = Thread.new { server.start }
    begin
      Net::HTTP.start('127.0.0.1',port,nil,open_timeout:2,read_timeout:2) do |http|
        assert_equal '200',http.get('/v1/models').code
        assert_equal '200',http.get('/health').code
        assert_equal '404',http.get('/').code
        assert_equal '404',http.get('/README.md').code
      end
    ensure
      server.shutdown
      worker.join
    end
  end

  def test_oversized_content_length_and_chunked_bodies_are_rejected_without_draining
    @server.define_singleton_method(:request_body_limit) { 32 }
    begin
      server = @server.http('127.0.0.1', 0, nil)
      port = server.listeners.first.addr[1]
      worker = Thread.new { server.start }
      begin
        ['/v1/completions', '/v1/chat/completions'].each do |path|
          ["Content-Length: 33\r\n", "Transfer-Encoding: chunked\r\n"].each do |framing|
            socket = TCPSocket.new('127.0.0.1', port)
            begin
              socket.write("POST #{path} HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\n#{framing}\r\n")
              socket.write("10\r\n#{'x' * 16}\r\n11\r\n#{'x' * 17}\r\n") if framing.start_with?('Transfer-Encoding')
              response = begin
                Timeout.timeout(2) { socket.read }
              rescue Timeout::Error
                'timed out waiting for rejection'
              end
              assert_match(/\AHTTP\/1\.1 413\b/, response)
              assert_match(/connection: close/i, response)
              error = JSON.parse(response.split("\r\n\r\n", 2).last).fetch('error')
              assert_equal 'request_too_large', error['code']
              assert_includes error['message'], '32 bytes'
              refute_includes error['message'], '128 MiB'
            ensure
              socket.close
            end
          end
        end
        Net::HTTP.start('127.0.0.1', port, nil) do |http|
          assert_equal '200', http.get('/health').code
          body = '{"model":"not-a-model"}'
          padded = body.ljust(32)
          assert_equal 32, padded.bytesize
          assert_equal '404', http.post('/v1/completions', padded, {'Content-Type'=>'application/json'}).code
          chunked = Net::HTTP::Post.new('/v1/completions', 'Content-Type'=>'application/json', 'Transfer-Encoding'=>'chunked')
          chunked.body_stream = StringIO.new(padded)
          assert_equal '404', http.request(chunked).code
          utf8 = JSON.generate('model'=>'missing-é')
          assert_equal '404', http.post('/v1/completions', utf8, {'Content-Type'=>'application/json'}).code
          assert_equal '400', http.post('/v1/completions', '{', {'Content-Type'=>'application/json'}).code
          assert_equal '200', http.get('/health').code
        end
      ensure
        server.shutdown
        worker.join
      end
    end
  end

  def test_malformed_body_framing_returns_client_errors_and_recovers
    server = @server.http('127.0.0.1', 0, nil)
    port = server.listeners.first.addr[1]
    worker = Thread.new { server.start }
    begin
      [["Transfer-Encoding: chunked\r\n", "ZZ\r\n"],
       ["Content-Length: 10\r\n", "{}"]].each do |framing, body|
        socket = TCPSocket.new('127.0.0.1', port)
        begin
          socket.write("POST /v1/completions HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nConnection: close\r\n#{framing}\r\n#{body}")
          socket.close_write
          response = Timeout.timeout(2) { socket.read }
          assert_match(/\AHTTP\/1\.1 400\b/, response)
        ensure
          socket.close
        end
      end
      Net::HTTP.start('127.0.0.1', port, nil, open_timeout: 2, read_timeout: 2) do |http|
        assert_equal '200', http.get('/health').code
      end
    ensure
      server.shutdown
      worker.join
    end
  end

  def test_concurrent_connection_slots_recover_after_disconnect
    @server.define_singleton_method(:request_body_limit) { 32 }
    server = @server.http('127.0.0.1', 0, nil)
    assert_equal 8, server.config[:MaxClients]
    port = server.listeners.first.addr[1]
    worker = Thread.new { server.start }
    sockets = []
    begin
      8.times do
        socket = TCPSocket.new('127.0.0.1', port)
        socket.write("POST /v1/completions HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: 10\r\n\r\n")
        sockets << socket
      end
      Timeout.timeout(2) { sleep 0.01 until server.tokens.empty? }
      sockets.pop.close
      Timeout.timeout(2) { sleep 0.01 until !server.tokens.empty? }
      Net::HTTP.start('127.0.0.1', port, nil, open_timeout: 2, read_timeout: 2) do |http|
        assert_equal '200', http.get('/health').code
      end
    ensure
      sockets.each { |socket| socket.close rescue nil }
      server.shutdown
      worker.join
    end
  end

  def test_slow_upload_times_out_and_health_recovers
    server = @server.http('127.0.0.1', 0, nil)
    server.config[:RequestTimeout] = 1
    port = server.listeners.first.addr[1]
    worker = Thread.new { server.start }
    begin
      socket = TCPSocket.new('127.0.0.1', port)
      begin
        socket.write("POST /v1/completions HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 10\r\n\r\n{}")
        response = Timeout.timeout(3) { socket.read }
        assert_match(/\AHTTP\/1\.1 408\b/, response)
        assert_match(/connection: close/i, response)
      ensure
        socket.close
      end
      Net::HTTP.start('127.0.0.1', port, nil, open_timeout: 2, read_timeout: 2) do |http|
        assert_equal '200', http.get('/health').code
      end
    ensure
      server.shutdown
      worker.join
    end
  end

  def test_alias_and_monitoring_integration
    @server.send(:configure_model_name,'test-model','swift-qwen4')
    ['test-model','swift-qwen4'].each do |name|
      status,body = request({model:name,prompt:'test'},'/v1/completions',pieces:%w[a b])
      assert_equal 200,status
      assert_equal 'swift-qwen4',JSON.parse(body)['model']
      res = Response.new(200)
      @server.handle(Request.new("/v1/models/#{name}",'GET',nil),res)
      assert_equal 200,res.status
      assert_equal 'swift-qwen4',JSON.parse(res.body)['id']
    end
    res = Response.new(200)
    @server.handle(Request.new('/v1/models','GET',nil),res)
    assert_equal ['swift-qwen4'],JSON.parse(res.body)['data'].map { |m| m['id'] }
    @server.handle(Request.new('/api/status','GET',nil),res)
    status = JSON.parse(res.body)
    assert_equal 'completed',status['last_outcome']
    assert_equal 2,status.dig('last_timings','predicted_n')
    assert_equal false,status['busy']
    @server.handle(Request.new('/metrics','GET',nil),res)
    assert_includes res.body,"citron_requests_completed_total 2\n"
    assert_includes res.body,"citron_output_tokens_total 4\n"
    @server.handle(Request.new('/api/health','GET',nil),res)
    assert_equal({'status'=>'ok'},JSON.parse(res.body))
  end

  def test_request_overrides_server_defaults_for_one_turn
    @server.instance_variable_set(:@reasoning, 'low')
    @server.instance_variable_set(:@sampling_options, {temperature: 0.6, min_p: 0.1})
    @server.instance_variable_set(:@seed, 23)
    @server.instance_variable_set(:@max_output_tokens, 12)
    messages = [{role: 'user', content: 'Hi'}]
    overrides = {chat_template_kwargs: {enable_thinking: false}, temperature: 0, seed: 0, max_tokens: 24}
    [overrides, {}].each do |params|
      status, body = request({messages: messages}.merge(params), pieces: ['hello']) do |sampling, seed, limit|
        expected = params.empty? ? [0.6, 0.95, 23, 12] : [0.0, 0.80, 0, 24]
        assert_equal expected, [sampling.temperature, sampling.top_p, seed, limit]
        assert_equal 0.1, sampling.min_p
      end
      assert_equal 200, status
      field = params.empty? ? 'reasoning_content' : 'content'
      assert_equal 'hello', JSON.parse(body).dig('choices', 0, 'message', field)
    end
  end

  def test_stop_across_utf8_and_token_boundaries
    status, body = request({messages: [{role:'user',content:'Hi'}], stop:['STOP','END']},
                           pieces: ["\xe2".b,"\x82\xacST".b,'OP and more','unseen'])
    assert_equal 200,status
    reply = JSON.parse(body)
    assert_equal '€',reply.dig('choices',0,'message','content')
    assert_equal 'stop',reply.dig('choices',0,'finish_reason')
    assert_equal 3,reply.dig('usage','completion_tokens')
  end

  def test_layout_failure_reports_actionable_json_and_sse
    [false,true].each do |stream|
      status,body = nil,nil
      capture_io do
        status,body = request({messages:[{role:'user',content:'Hi'}],stream:stream}) do
          raise Citron::PrefillPolicy::LayoutError,'native batch exceeds layout; lower batch explicitly'
        end
      end
      if stream
        assert_equal 200,status
        error = body.scan(/^data: (\{.*\})$/).flatten.map { |line| JSON.parse(line) }.find { |event| event['error'] }
        assert_includes body,'data: [DONE]'
      else
        assert_equal 500,status
        error = JSON.parse(body)
      end
      assert_equal 'prefill_layout_error',error.dig('error','code')
      assert_match(/lower batch explicitly/,error.dig('error','message'))
    end
  end

  def test_raw_benchmark_with_draft_and_explicit_fixed_width
    @server.instance_variable_set(:@draft,'draft')
    @server.instance_variable_set(:@tuning,Citron::Tuning.new(draft:'draft',dflash2_adaptive:false))
    data = {model:'test-model',prompt:'frozen prompt',max_tokens:2,seed:42,temperature:0,
            reasoning_temperature:0,top_k:20,top_p:0.95,min_p:0,presence_penalty:0,
            repetition_penalty:1,cache_prompt:false,stream:false}
    2.times do
      status,body = request(data,'/v1/completions',pieces:%w[a b]) do |sampling,seed,limit|
        assert sampling.greedy_throughout?
        refute sampling.penalties?
        assert_equal [42,2],[seed,limit]
      end
      assert_equal 200,status
      result = JSON.parse(body)
      assert_equal 'ab',result.dig('choices',0,'text')
      assert_equal 2,result.dig('usage','completion_tokens')
      assert_equal 0,result.dig('timings','cache_n')
    end
  end

  def test_internal_errors_correlate_json_and_stream_without_leaking_paths
    [false,true].each do |stream|
      status,body = nil,nil
      _,log = capture_io do
        status,body = request({prompt:'frozen',stream:stream},'/v1/completions') do
          raise Citron::InferenceDiagnostics::VulkanError.new(-4,'private pipeline path')
        end
      end
      if stream
        assert_equal 200,status
        assert_includes body,'data: [DONE]'
        body = body.lines.find { |line| line.start_with?('data: {') }.delete_prefix('data: ')
      else
        assert_equal 500,status
      end
      error = JSON.parse(body).fetch('error')
      assert_equal 'vulkan_error',error['code']
      assert_equal(-4,error['vulkan_status'])
      assert_match(/\Acmpl-/,error['request_id'])
      assert_includes log,error['request_id']
      assert_includes log,'private pipeline path'
      refute_includes body,'private pipeline path'
    end
  end

  def test_chat_stream
    _, body = request({messages:[{role:'user',content:'Hi'}], max_completion_tokens:2,
                       stream:true, stream_options:{include_usage:true}}, pieces:%w[a b])
    frames = body.split("\n\n").map { |line| line.delete_prefix('data: ') }
    assert_equal '[DONE]',frames.pop
    frames.map! { |f| JSON.parse(f) }
    assert_equal ['assistant','a','b'], frames.take(3).map { |f| f.dig('choices',0,'delta').values.first }
    assert_equal 'length',frames[-2].dig('choices',0,'finish_reason')
    assert_equal 4,frames.last.dig('usage','total_tokens')
    assert_nil frames[1]['timings']
    assert_equal 2,frames[-2].dig('timings','predicted_n')
    assert_equal frames[-2]['timings'],frames.last['timings']
    assert_equal 1,frames.map { |f| f['id'] }.uniq.size
  end

  def test_usage_distinguishes_cached_tokens_from_total_input
    @cache.cached_tokens = 1
    _,body = request({messages:[{role:'user',content:'Hello'}],prompt_cache_key:'session'},pieces:['Hi'])
    usage = JSON.parse(body).fetch('usage')
    assert_equal 1,usage.dig('prompt_tokens_details','cached_tokens')
    assert_equal 2,usage['prompt_tokens']
    assert_equal 3,usage['total_tokens']
  end

  def test_live_timings_and_request_log
    @cache.cached_tokens = 1
    _, log = capture_io do
      _, body = request({prompt:'Hi', stream:true, timings_per_token:true}, '/v1/completions', pieces:%w[a b c])
      events = body.scan(/^data: (\{.*\})$/).flatten.map { |line| JSON.parse(line) }
      timings = events.map { |event| event.fetch('timings') }
      assert_equal [1,2,3,3], timings.map { |t| t['predicted_n'] }
      assert_equal 0.0, timings.first['predicted_per_second']
      final = timings.last
      assert_equal 1, final['cache_n']
      assert_equal 1, final['prompt_n']
      assert_in_delta 2_000.0 / final['predicted_ms'], final['predicted_per_second']
      assert_in_delta 1_000.0 / final['prompt_ms'], final['prompt_per_second']
    end
    assert_match(/prefill 1 tokens .*1 cached; decode 3 tokens/, log)
  end

  def test_prompt_and_function_call
    schema = {type:'function',function:{name:'stock',parameters:{properties:{sku:{type:'string'},n:{type:'integer'}}}}}
    tool = JSON.parse(JSON.generate(schema))
    turns = [{'role'=>'developer','content'=>'Use stock.'},{'role'=>'user','content'=>[{'type'=>'text','text'=>'007'}]}]
    chat = Citron::Chat.new(turns,[tool],'auto')
    call = chat.parse_call("<function=stock>\n<parameter=sku>\n007\n</parameter>\n<parameter=n>\n4\n</parameter>\n</function>")
    assert_equal({'sku'=>'007','n'=>4},JSON.parse(call[:function][:arguments]))
    turns << {'role'=>'assistant','content'=>nil,'tool_calls'=>[JSON.parse(JSON.generate(call))]}
    turns << {'role'=>'tool','tool_call_id'=>call[:id],'content'=>'ready'}
    prompt = chat.prompt(Citron::Sampling.new(reasoning:'off'))
    assert_includes prompt,"<|im_start|>system\nUse stock.<|im_end|>"
    assert_includes prompt,"<parameter=sku>\n007\n</parameter>"
    assert_includes prompt,"<|im_start|>tool\nready\n<|im_end|>"
  end

  def test_streamed_tool_call_uses_openai_delta
    @server.instance_variable_set(:@tool_start, 0)
    @server.instance_variable_set(:@tool_end, 2)
    data = {messages:[{role:'user',content:'Look it up.'}], stream:true,
            tools:[{type:'function',function:{name:'lookup'}}]}
    status, body = request(data, pieces:['',"<function=lookup>\n</function>",''])
    assert_equal 200,status
    events = body.scan(/^data: (\{.*\})$/).flatten.map { |line| JSON.parse(line) }
    call = events.fetch(1).dig('choices',0,'delta','tool_calls',0)
    assert_equal 0,call.fetch('index')
    assert_equal 'lookup',call.dig('function','name')
    assert_equal '{}',call.dig('function','arguments')
    assert_equal 'tool_calls',events.last.dig('choices',0,'finish_reason')
  end

  def test_ui_pre_encode_never_generates_a_continuation
    _, body = request({messages:[{role:'user',content:'Hello'}], n_predict:0}, pieces:['unused'])
    reply = JSON.parse(body)
    assert_equal 0,reply.dig('usage','completion_tokens')
    assert_equal '',reply.dig('choices',0,'message','content')
    assert_equal 1, reply.dig('timings','prompt_n')
    assert_equal 0.0, reply.dig('timings','predicted_per_second')
  end

  def test_adaptive_rejects_sampling_before_streaming
    @server.instance_variable_set(:@tuning, Citron::Tuning.new(draft:'draft',dflash2_adaptive:true))
    status, body = request({messages:[{role:'user',content:'Hi'}],temperature:0.7,stream:true})
    assert_equal 400,status
    assert_match(/adaptive verification requires greedy/, JSON.parse(body).dig('error','message'))
  end

  def test_speculation_metrics
    t = Citron::Server::Timings.new
    t.start_prompt(10,2)
    t.finish_prompt
    t.record_token
    t.record_speculation([3,7,9,6,{verify:0.012,commit:0.003}])
    s = t.to_h.fetch(:speculation)
    assert_equal [3,7,9,6],s.values_at(:rounds,:emitted,:proposed,:accepted)
    assert_in_delta 2.0/3,s[:acceptance]
    assert_in_delta 12,s[:phase_ms][:verify]
    t.start_prompt(10,0)
    t.finish_prompt
    refute t.to_h.key?(:speculation)
  end

  def test_rejects_bad_requests_before_streaming
    [{messages:[]},{messages:[{role:'user',content:7}]},{prompt:'x',max_tokens:0}].each do |data|
      status,body = request(data.merge(stream:true), data.key?(:prompt) ? '/v1/completions' : '/v1/chat/completions')
      assert_equal 400,status
      assert_equal 'invalid_request_error',JSON.parse(body).dig('error','type')
    end
    status,_ = request({model:'absent',prompt:'x'},'/v1/completions')
    assert_equal 404,status
  end
end

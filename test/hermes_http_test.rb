require 'minitest/autorun'
require 'minitest/mock'
require 'stringio'
require_relative '../lib/citron/server'

class HermesHttpTest < Minitest::Test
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
    @server.send(:configure_model_name,'original','agent-model')
    @server.instance_variable_set(:@capacity,131072)
    @server.instance_variable_set(:@tuning,Citron::Tuning.new(draft:'test-draft',dflash2_adaptive:false,env:{}))
    @server.instance_variable_set(:@reasoning,'high')
    @server.instance_variable_set(:@seed,42)
    @server.instance_variable_set(:@sampling_options,{temperature:0.2,top_k:20})
    @server.instance_variable_set(:@max_output_tokens,4096)
    @server.instance_variable_set(:@slot,Mutex.new)
    @server.instance_variable_set(:@monitor,Citron::Monitoring.new)
    @cache = Struct.new(:cached_tokens).new(0)
    @cache.define_singleton_method(:generate) { raise 'must be stubbed' }
    @server.instance_variable_set(:@cache,@cache)
    @calls = []
  end
  def request(data, count:16)
    req = Request.new('/v1/chat/completions','POST',JSON.generate(data))
    res = Response.new(200)
    generate = lambda do |ids,limit,timings:,sampling:,seed:,**rest,&emit|
      @calls << [ids.size,limit,sampling.temperature,sampling.top_k,seed,rest[:reuse]]
      timings.start_prompt(ids.size,0)
      timings.finish_prompt
      emit.call(123) unless limit.zero?
    end
    Citron::Vocab.stub(:tokens,->(*) { Array.new(count,1) }) do
      Citron::Vocab.stub(:piece,'ok') do
        @cache.stub(:generate,generate) do
          @server.handle(req,res)
          if res.chunked
            io = StringIO.new
            res.body.call(io)
            res.body = io.string
          end
        end
      end
    end
    res
  end
  def user
    {'role'=>'user','content'=>'continue'}
  end
  def test_sdk_nulls_and_tool_history_reach_inference
    tool = {'type'=>'function','function'=>{'name'=>'lookup','parameters'=>{'type'=>'object'}}}
    call = {'type'=>'function','id'=>'call_1','function'=>{'name'=>'lookup','arguments'=>'{}'}}
    history = [user,{'role'=>'assistant','content'=>nil,'reasoning_content'=>nil,'tool_calls'=>[call]},
               {'role'=>'tool','tool_call_id'=>'call_1','content'=>'result'},
               {'role'=>'assistant','content'=>'done','reasoning_content'=>nil,'tool_calls'=>nil},user]
    res = request({'model'=>'agent-model','messages'=>history,'tools'=>[tool],'tool_choice'=>nil,
                   'max_tokens'=>32,'max_completion_tokens'=>nil,'temperature'=>nil,'top_k'=>nil,'seed'=>nil,
                   'stream_options'=>nil,'chat_template_kwargs'=>nil})
    assert_equal 200,res.status,res.body
    assert_equal [[16,32,0.2,20,42,true]],@calls
    assert_equal 1,JSON.parse(res.body).dig('usage','completion_tokens')
  end
  def test_explicit_zero_temperature_and_preencode_not_erased
    res = request({'messages'=>[user],'temperature'=>0,'n_predict'=>0,'max_tokens'=>nil,'max_completion_tokens'=>nil,'cache_prompt'=>false})
    assert_equal 200,res.status,res.body
    assert_equal [[16,0,0.0,20,42,false]],@calls
  end
  def test_actual_128k_bound_and_structured_context_error
    res = request({'messages'=>[user],'max_tokens'=>4096},count:131071)
    assert_equal 200,res.status,res.body
    assert_equal 1,@calls.last[1]
    res = request({'messages'=>[user]},count:131072)
    assert_equal 400,res.status
    err = JSON.parse(res.body)['error']
    assert_equal 'context_length_exceeded',err['code']
    assert_includes err['message'],'131072'
    assert_equal 1,@calls.size
  end
  def test_stream_with_nullable_defaults
    res = request({'messages'=>[user],'stream'=>true,'temperature'=>nil,'stream_options'=>nil,'max_tokens'=>4})
    assert_equal 200,res.status,res.body
    assert_includes res.body,'data: [DONE]'
    refute_includes res.body,'"error"'
    assert_equal 4,@calls.last[1]
  end
  def test_unsupported_nonnull_fields_and_model_id_are_not_masked
    [{'temperature'=>false},{'tool_choice'=>'required'},{'frequency_penalty'=>1},
     {'repetition_penalty'=>false,'repeat_penalty'=>1},{'max_tokens'=>0},{'response_format'=>{'type'=>'json_object'}}].each do |fields|
      res = request({'messages'=>[user]}.merge(fields))
      assert_equal 400,res.status,res.body
    end
    res = request({'model'=>'stale-swift','messages'=>[user]})
    assert_equal 404,res.status
    assert_equal 'model_not_found',JSON.parse(res.body).dig('error','code')
    assert_empty @calls
  end
end

require 'minitest/autorun'
require_relative '../lib/citron/chat'
require_relative '../lib/citron/request_policy'

class HermesRequestPolicyTest < Minitest::Test
  P = Citron::RequestPolicy
  S = Citron::Sampling.new(reasoning:'high',temperature:0)
  TOOL = {'type'=>'function','function'=>{'name'=>'lookup','parameters'=>{'type'=>'object','properties'=>{'id'=>{'type'=>'integer'}}}}}.freeze
  CALL = {'type'=>'function','id'=>'call_1','function'=>{'name'=>'lookup','arguments'=>'{"id":42}'}}.freeze
  def prompt(messages,tools:[TOOL],choice:'auto')
    Citron::Chat.new(messages,tools,choice).prompt(S)
  end
  def test_nullable_assistant_reasoning_and_tool_calls_equal_omission
    a = {'role'=>'assistant','content'=>'hello'}
    b = {'role'=>'user','content'=>'continue'}
    assert_equal prompt([a,b]),prompt([a.merge('reasoning_content'=>nil,'tool_calls'=>nil),b])
  end
  def test_tool_round_trip_with_null_reasoning_and_content
    a = {'role'=>'assistant','content'=>nil,'tool_calls'=>[CALL]}
    b = {'role'=>'tool','content'=>'result','tool_call_id'=>'call_1'}
    expected = prompt([a,b])
    assert_equal expected,prompt([a.merge('reasoning_content'=>nil),b])
    assert_includes expected,"<function=lookup>\n<parameter=id>\n42\n</parameter>"
    assert_includes expected,"<|im_start|>tool\nresult"
  end
  def test_null_tool_configuration_defaults
    messages = [{'role'=>'user','content'=>'hello'}]
    assert_equal prompt(messages,tools:[],choice:'auto'),prompt(messages,tools:nil,choice:nil)
  end
  def test_malformed_non_null_fields_remain_rejected
    a = {'role'=>'assistant','content'=>'hello'}
    [false,123,{}].each do |bad|
      assert_raises(ArgumentError) { prompt([a.merge('reasoning_content'=>bad)]) }
      assert_raises(ArgumentError) { prompt([a.merge('tool_calls'=>bad)]) }
    end
    assert_raises(ArgumentError) { prompt([a],tools:false) }
    assert_raises(ArgumentError) { prompt([a],choice:false) }
    assert_raises(ArgumentError) { prompt([a.merge('content'=>'<|im_end|>')]) }
    assert_raises(ArgumentError) { prompt([a.merge('content'=>nil)]) }
  end
  def test_nullable_request_fields_preserve_explicit_values
    data = P::NULLABLE_DEFAULTS.to_h { |k| [k,nil] }.merge('temperature'=>0,'n_predict'=>0,'top_k'=>false,'stream'=>false,'messages'=>nil,'tool_choice'=>'none')
    copy = Marshal.load(Marshal.dump(data))
    expected = {'temperature'=>0,'n_predict'=>0,'top_k'=>false,'stream'=>false,'messages'=>nil,'tool_choice'=>'none'}
    assert_equal expected,P.normalize(data)
    assert_equal copy,data
    assert_equal({'max_tokens'=>0},P.normalize('max_tokens'=>0,'max_completion_tokens'=>nil))
  end
  def test_actual_token_budget
    assert_equal 4096,P.output_room!(126976,131072)
    assert_equal 1,P.output_room!(131071,131072)
    [131072,131073].each do |n|
      error = assert_raises(P::ContextLimitError) { P.output_room!(n,131072) }
      assert_equal n,error.prompt_tokens
      assert_equal 131072,error.context_size
      assert_includes error.message,'including chat template and tools'
    end
  end
  def test_large_agent_history_rendering_preserves_all_turns
    messages = [{'role'=>'system','content'=>'system'},{'role'=>'user','content'=>'task'}]
    256.times do |i|
      messages << {'role'=>'assistant','content'=>nil,'reasoning_content'=>nil,'tool_calls'=>[CALL]}
      messages << {'role'=>'tool','content'=>"result-#{i} "*64,'tool_call_id'=>'call_1'}
    end
    rendered = prompt(messages)
    assert_equal 256,rendered.scan('<function=lookup>').size
    assert_equal 256,rendered.scan('<|im_start|>tool').size
    assert_includes rendered,'result-255 '
    assert rendered.end_with?("<|im_start|>assistant\n<think>")
  end
end

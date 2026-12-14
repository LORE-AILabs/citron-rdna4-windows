require 'minitest/autorun'
require 'stringio'
require_relative '../lib/citron/prefill_policy'
require_relative '../lib/citron/inference_diagnostics'

class InferenceDiagnosticsTest < Minitest::Test
  D = Citron::InferenceDiagnostics
  def test_generic_exception_logs_details_but_does_not_expose_them
    e = RuntimeError.new('private path /absolute/path/model')
    io = StringIO.new
    details = D.report(e,'cmpl-123',io:io)
    assert_equal 'inference_error',details[:code]
    assert_equal 'Inference failed',details[:message]
    assert_equal 'cmpl-123',details[:request_id]
    refute_includes details.inspect,'/absolute/path'
    assert_includes io.string,'cmpl-123'
    assert_includes io.string,'/absolute/path/model'
  end

  def test_layout_error_retains_actionable_message
    e = Citron::PrefillPolicy::LayoutError.new('lower native prefill batch explicitly')
    details = D.details(e,'cmpl-456')
    assert_equal 'prefill_layout_error',details[:code]
    assert_equal e.message,details[:message]
    assert_equal 'cmpl-456',details[:request_id]
  end

  def test_vulkan_error_keeps_status_and_context_without_disclosing_operation
    e = D::VulkanError.new(-4,'pipeline private_path')
    assert_equal(-4,e.status)
    assert_equal 'pipeline private_path',e.operation
    assert_match(/Vulkan returned -4 during pipeline/,e.message)
    details = D.details(e,'cmpl-789')
    assert_equal 'vulkan_error',details[:code]
    assert_equal(-4,details[:vulkan_status])
    refute_includes details.inspect,'private_path'
    assert_equal 'Vulkan returned -1',D::VulkanError.new(-1).message
  end
end

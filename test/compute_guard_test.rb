require 'minitest/autorun'
require_relative '../lib/citron/compute'

# Native-backed suite only (requires build/citron-native); deliberately absent
# from rake policy_test's portable file list so portable CI never loads native.
class ComputeGuardTest < Minitest::Test
  D = Citron::InferenceDiagnostics

  def test_guard_rejected_constant_matches_native_sentinel
    header = File.read(File.expand_path('../src/compute.h', __dir__))
    sentinel = header[/#define CITRON_GUARD_REJECTED \(\(VkResult\)(-?\d+)\)/, 1]
    refute_nil sentinel,'CITRON_GUARD_REJECTED definition not found in src/compute.h'
    assert_equal sentinel.to_i,Citron::Compute::GUARD_REJECTED
  end

  def test_check_maps_guard_rejection_to_memory_guard_error
    assert_nil Citron::Compute.check(0)
    assert_raises(D::VulkanError) { Citron::Compute.check(-2,'resident') }
    error = assert_raises(D::MemoryGuardError) { Citron::Compute.check(Citron::Compute::GUARD_REJECTED,'resident') }
    assert_equal Citron::Compute::GUARD_REJECTED,error.status
    refute_kind_of D::MemoryGuardError,D::VulkanError.new(-2)
  end
end
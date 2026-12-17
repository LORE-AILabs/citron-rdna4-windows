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

  # R01/R02/R03 static guards: portable source-level checks that native
  # creation routes through Compute.check and that alloc/free trace
  # categories stay reconcilable. Physical OOM reproduction stays deferred.
  def test_native_creation_errors_route_through_typed_check
    ext = File.read(File.expand_path('../ext/citron/compute.c', __dir__))
    refute_match(/rb_raise\(rb_eRuntimeError,\s*"Vulkan returned/,ext,
      'native creation must not raise a generic Vulkan RuntimeError')
    refute_match(/rb_raise\(rb_eRuntimeError,\s*"citron memory guard rejected/,ext,
      'guard rejection must raise typed MemoryGuardError via Compute.check')
    assert_match(/rb_funcall\(self, rb_intern\("check"\)/,ext,
      'nonzero creation status must route through Compute.check')
  end

  def test_free_categories_match_allocation_categories
    src = File.read(File.expand_path('../src/compute.c', __dir__))
    # Categories on the allocation side: string literals on lines that call
    # allocate_tracked, plus values assigned to the tracked label fields.
    alloc = []
    src.each_line do |line|
      next unless line.include?('allocate_tracked') || line =~ /(?:memory|local)_label\s*=/
      line.scan(/"[a-z][a-z-]+"/).each { |m| alloc << m[1..-2] }
    end
    alloc.uniq!
    %w[transfer mapped workspace resident sparse-resident sparse-host-kv].each do |label|
      assert_includes alloc,label,"allocation category '#{label}' missing from src/compute.c"
    end
    # Every literal category on the free side must exist on the allocation side.
    src.each_line do |line|
      next unless line.include?('free_tracked(')
      line.scan(/"[a-z][a-z-]+"/).each do |m|
        assert_includes alloc,m[1..-2],"free category '#{m[1..-2]}' has no matching allocation category"
      end
    end
    # Freed logs must flow through free_tracked (after the actual vkFreeMemory);
    # ad-hoc category literals and the old upload-arena label must be gone.
    refute_match(/fprintf\(stderr,\s*"citron memory freed [a-z]/,src)
    refute_match(/freed upload arena/,src)
  end
end
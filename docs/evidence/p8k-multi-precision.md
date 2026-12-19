# P8K multi-precision capability gate

FP16 remains the default. INT8 and FP8 are experimental candidates, not implemented runtime modes. RX 9070 RADV 26.2.4 reports KHR cooperative matrix and EXT shader float8 features. Exact tuples remain unverified.

Run `bash diagnostics/p8k-matrix-capabilities.sh` with recent Vulkan headers and loader. The probe selects AMD discrete device ID 7550 and prints all matrix tuples using numeric VkComponentTypeKHR values (interpret using installed Vulkan headers). It does not create a logical device or dispatch shaders. A reported tuple is necessary but not sufficient for native execution. Next validate feature enabling, subgroup size, SPIR-V, GPU results and ISA. Preserve existing FP16, decode, model format and memory guards. Adaptive route dispatch is independent of precision. No HIP dependency is required by this probe.

# P0 — INT8 WMMA GPU Correctness Harness (status)

Date: 2026-12-19
Target: AMD Radeon RX 9070 (RADV GFX1201), Vulkan device 0x7550, Mesa/RADV 26.2.4

## Harness (written, ready)

- `diagnostics/p8k-int8-wmma-correctness.comp` — int8 coop-mat matmul C = A*B (16x16x16 subgroup scope,
  coopmat<int8_t> operands, coopmat<int> accumulator). Three variants via -D:
  - v0: B row-major, int32 C
  - v1: B column-major, int32 C
  - v2: B row-major, FP32 per-element scale epilogue (float C)
- `diagnostics/p8k-int8-wmma-correctness.c` — Vulkan harness: selects RX 9070 by device ID 0x7550,
  dispatches 9 cases (16x16x16 / 16x16x32 / 32x32x32 multi-tile, row-major & column-major B,
  all-minus-128 edge, epilogue), compares bit-exact vs CPU int64->int32 reference (or float scale).
- `diagnostics/p8k-int8-wmma-correctness.sh` — builds (glslc -> .spv, cc -> harness) and runs.

## Compile + SPIR-V validation: PASS

All three variants compile with the pinned toolchain and pass validation:
- `glslc --target-env=vulkan1.3 -O` rc=0 for v0/v1/v2.
- `spirv-val --target-env vulkan1.3` rc=0 for all three.

## GPU execution: BLOCKED (environment, not int8, not the toolchain)

The harness could NOT execute any test: creating a compute pipeline crashes RADV in fresh processes,
**even for a minimal trivial non-coop-mat shader** (no coop-mat, empty pipeline layout, no queues,
queue families 0-3, direct and proc-addr symbols). The crash is at the same RADV address
(libvulkan_radeon.so) as the int8 pipeline creation, and is NOT specific to int8 or to the
coop-mat feature.

Evidence this is environmental/loader, not int8 and not the glslang toolchain:
- Minimal trivial non-coop-mat shader (empty layout, no queues) also crashes at pipeline creation.
- Missing core function: `vkGetPhysicalDeviceQueueProperties` returns NULL via vkGetInstanceProcAddr
  and dlsym and is not a direct symbol (broken/incomplete vulkan-loader signal).
- `diagnostics/p8k-matrix-capabilities` (device enumeration/features, NO pipeline creation) works
  and reports the int8 coop-mat tuple — so enumeration/device is fine; only pipeline creation crashes.
- dmesg shows no amdgpu/vulkan errors; citran previously ran compute (before being stopped by user).
- Consistent crash address across minimal/int8/queue variants.

Conclusion: GPU int8 correctness was NOT verified (blocked by the environment pipeline-creation
crash), and int8 is NOT shown broken (a trivial non-coop-mat shader also crashes at pipeline
creation → environment, not int8). This is NOT the glslang/toolchain blocker (that is refuted in
p8k-int8-toolchain-verification.md). The harness is ready and will run once the environment can
create compute pipelines (e.g., verify/repair the vulkan-loader or driver state; the missing
vkGetPhysicalDeviceQueueProperties and the fresh-process pipeline-creation crash are the leads).

## NOT claimed

- Int8 WMMA not validated on GPU (test blocked environmentally).
- Int8 WMMA not shown broken (trivial non-coop-mat also crashes → environment).
- P8K complete not claimed (DP4A was not substituted; production kernel integration pending GPU validation).
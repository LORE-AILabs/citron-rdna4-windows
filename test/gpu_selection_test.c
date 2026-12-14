#include <assert.h>
#include <stdio.h>
#include "../src/gpu_policy.h"

int main(void) {
    assert(citron_classify_gpu(0x1002, 0x744c, 1, "AMD Radeon RX 7900 XTX") == CITRON_GPU_XTX);
    assert(citron_classify_gpu(0x1002, 0, 1, "AMD Radeon RX 7900 XTX") == CITRON_GPU_XTX);
    assert(citron_classify_gpu(0x1002, 0x744c, 1, "AMD Radeon RX 7900 XT") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x7352, 1, "Unidentified AMD GPU") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x7550, 1, "AMD Radeon RX 9070 (RADV GFX1201)") == CITRON_GPU_RDNA4_9070);
    assert(citron_classify_gpu(0x1002, 0, 1, "AMD Radeon RX 9070") == CITRON_GPU_RDNA4_9070);
    assert(citron_classify_gpu(0x1002, 0x7550, 1, "AMD Radeon RX 9070 XT") == CITRON_GPU_RDNA4_9070);
    assert(citron_classify_gpu(0x1002, 0x7550, 1, "AMD Radeon AI PRO R9700") == CITRON_GPU_RDNA4_9070);
    assert(citron_classify_gpu(0x1002, 0, 1, "AMD RADV GFX1201") == CITRON_GPU_RDNA4_9070);
    assert(citron_classify_gpu(0x1002, 0x7550, 0, "AMD Radeon RX 9070") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x13c0, 0, "AMD Ryzen 7 9700X") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x13c0, 0, "AMD Ryzen Phoenix") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x73bf, 1, "AMD Radeon RX 6900 XT") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x731f, 1, "AMD Radeon Pro W7900") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0x743f, 1, "AMD Radeon RX 7600 STRIX") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x1002, 0, 1, "AMD RADV GFX1200") == CITRON_GPU_OTHER);
    assert(citron_classify_gpu(0x8086, 0x7550, 1, "RX 9070") == CITRON_GPU_OTHER);

    /* Synthetic component/scope IDs: exercise matching independently of Vulkan. */
    const CitronMatrixShape required = {16, 16, 16, 1, 1, 2, 2, 3, 0};
    assert(citron_matrix_matches(required, required));
    CitronMatrixShape actual = required;
    actual.m = 8; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.n = 8; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.k = 8; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.a = 4; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.b = 4; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.c = 4; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.result = 4; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.scope = 4; assert(!citron_matrix_matches(actual, required));
    actual = required; actual.saturating = 1; assert(!citron_matrix_matches(actual, required));
    puts("GPU policy: 27 assertions passed");
    return 0;
}

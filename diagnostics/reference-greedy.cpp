// CPU-only Q8_0 KV greedy continuation for a fixed little-endian token stream.
// Natural mode stops at EOG; strict mode requires exactly COUNT non-EOG tokens.
#include "llama.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <limits>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 5 && argc != 6) {
        std::fprintf(stderr, "usage: %s MODEL TOKENS CONTEXT COUNT [natural|strict]\n", argv[0]);
        return 1;
    }
    const char *mode = argc == 6 ? argv[5] : "natural";
    bool strict = false;
    if (std::strcmp(mode, "natural") == 0) {
        strict = false;
    } else if (std::strcmp(mode, "strict") == 0) {
        strict = true;
    } else {
        std::fprintf(stderr, "mode must be natural or strict\n");
        return 1;
    }
    char *end = nullptr;
    long context = std::strtol(argv[3], &end, 10);
    if (!end || *end || context < 1 || context > 65536) return 1;
    long count = std::strtol(argv[4], &end, 10);
    if (!end || *end || count < 1 || count > 256) return 1;
    std::ifstream file(argv[2], std::ios::binary | std::ios::ate);
    auto bytes = static_cast<std::streamoff>(file.tellg());
    if (bytes <= 0 || bytes % sizeof(llama_token) || bytes / static_cast<std::streamoff>(sizeof(llama_token)) + count > context) return 1;
    std::vector<llama_token> ids(bytes / sizeof(llama_token));
    file.seekg(0);
    if (!file.read(reinterpret_cast<char *>(ids.data()), bytes)) return 1;
    llama_backend_init();
    if (ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_ACCEL)) {
        std::fprintf(stderr, "CPU reference cannot isolate registered ACCEL backend\n");
        return 1;
    }
    auto mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    ggml_backend_dev_t devices[1] = {};
    mp.devices = devices;
    auto *model = llama_model_load_from_file(argv[1], mp);
    if (!model) return 1;
    auto cp = llama_context_default_params();
    cp.n_ctx = context;
    cp.n_batch = cp.n_ubatch = 1;
    cp.n_threads = cp.n_threads_batch = 8;
    cp.type_k = cp.type_v = GGML_TYPE_Q8_0;
    cp.offload_kqv = cp.op_offload = false;
    auto *ctx = llama_init_from_model(model, cp);
    if (!ctx) return 1;
    std::fprintf(stderr, "reference context: requested=%u actual=%u kv=Q8_0\n", cp.n_ctx, llama_n_ctx(ctx));
    auto *batch = llama_batch_ext_init(ctx);
    if (!batch) return 1;
    const auto *vocab = llama_model_get_vocab(model);
    const int size = llama_vocab_n_tokens(vocab);
    llama_pos pos = 0;
    auto process = [&](llama_token token) -> bool {
        if (token < 0 || token >= size) return false;
        llama_batch_ext_clear(batch);
        if (llama_batch_ext_add_token(batch, 0, token) != 0 ||
            !llama_batch_ext_set_pos(batch, 0, &pos) ||
            !llama_batch_ext_set_output_logits(batch, 0, true) ||
            llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) return false;
        ++pos;
        return true;
    };
    bool ok = true;
    for (auto token : ids) if (!process(token)) { ok = false; break; }
    long emitted = 0;
    const char *termination = "count";
    bool hit_eog = false;
    for (long i = 0; ok && i < count; ++i) {
        const float *logits = llama_get_logits_ith(ctx, -1);
        if (!logits) { ok = false; break; }
        if (!std::all_of(logits, logits + size, [](float value) { return std::isfinite(value); })) {
            std::fprintf(stderr, "nonfinite logits at position %d\n", pos - 1);
            ok = false;
            break;
        }
        const auto next = static_cast<llama_token>(std::max_element(logits, logits + size) - logits);
        if (llama_vocab_is_eog(vocab, next)) {
            termination = "eog";
            hit_eog = true;
            break;
        }
        std::printf("%d\n", next);
        ++emitted;
        if (i + 1 < count && !process(next)) { ok = false; break; }
    }
    if (!ok) termination = "error";
    if (strict && hit_eog) ok = false;
    std::fprintf(stderr, "reference-greedy summary: {\"requested\":%ld,\"emitted\":%ld,\"termination\":\"%s\",\"mode\":\"%s\"}\n",
                 count, emitted, termination, strict ? "strict" : "natural");
    llama_batch_ext_free(batch);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
    return ok && std::fflush(stdout) == 0 ? 0 : 1;
}

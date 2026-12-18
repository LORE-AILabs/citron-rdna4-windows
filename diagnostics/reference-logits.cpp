#include "llama.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <limits>
#include <map>
#include <regex>
#include <string>
#include "ggml-backend.h"
#include <vector>

struct Capture {
    std::string directory;
    std::regex pattern;
    int pos = 0;
    bool ok = true;
    std::map<std::string, unsigned> occurrences;
};

static bool capture_tensor(ggml_tensor *tensor, bool ask, void *opaque) {
    auto &capture = *static_cast<Capture *>(opaque);
    if (ask) return std::regex_match(tensor->name, capture.pattern);
    if (!ggml_is_contiguous(tensor)) {
        std::fprintf(stderr, "cannot capture strided tensor %s\n", tensor->name);
        return capture.ok = false;
    }
    std::vector<char> data(ggml_nbytes(tensor));
    ggml_backend_tensor_get(tensor, data.data(), 0, data.size());
    // Qwen4 names both attention and FFN mixer results hc_mixed-N.
    // Keep the first occurrence at its historical path and preserve later ones.
    const unsigned occurrence = capture.occurrences[tensor->name]++;
    const std::string path = capture.directory + "/" + std::to_string(capture.pos) + "-" +
        tensor->name + (occurrence ? "." + std::to_string(occurrence) : "") + ".bin";
    if (std::ifstream(path, std::ios::binary).good()) {
        std::fprintf(stderr, "refusing to overwrite capture %s\n", path.c_str());
        return capture.ok = false;
    }
    std::ofstream file(path, std::ios::binary);
    file.write(data.data(), data.size());
    file.close();
    if (!file) capture.ok = false;
    return capture.ok;
}

// Consume llama-debug's little-endian int32 token stream, emit one float32
// vocabulary vector per token. Both local reference backends are little-endian.
int main(int argc, char **argv) {
    if (argc != 3 && argc != 5) {
        std::fprintf(stderr, "usage: %s MODEL.gguf TOKENS.bin [CAPTURE_DIR TENSOR_REGEX] > LOGITS.f32\n", argv[0]);
        return 1;
    }
    std::ifstream file(argv[2], std::ios::binary | std::ios::ate);
    auto size = static_cast<std::streamoff>(file.tellg());
    if (size <= 0 || size % sizeof(llama_token) || size / sizeof(llama_token) > std::numeric_limits<int32_t>::max()) {
        std::fprintf(stderr, "invalid token file\n");
        return 1;
    }
    std::vector<llama_token> ids(size / sizeof(llama_token));
    file.seekg(0);
    if (!file.read(reinterpret_cast<char *>(ids.data()), size)) return 1;

    llama_backend_init();
    auto mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    ggml_backend_dev_t devices[2] = {};
    mp.devices = devices; // A null pointer means all available devices, not CPU only.
    const bool use_vulkan = std::getenv("CITRON_REFERENCE_VULKAN") != nullptr;
    if (!use_vulkan && ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_ACCEL)) {
        std::fprintf(stderr, "CPU reference cannot isolate registered ACCEL backend\n");
        return 1;
    }
    if (use_vulkan) {
        ggml_backend_load_all();
        devices[0] = ggml_backend_dev_by_name("Vulkan0");
        if (!devices[0] || !std::strstr(ggml_backend_dev_description(devices[0]), "7900 XTX")) {
            std::fprintf(stderr, "reference requires an RX 7900 XTX as Vulkan0\n");
            return 1;
        }
        mp.devices = devices;
        mp.n_gpu_layers = -1;
    }
    auto *model = llama_model_load_from_file(argv[1], mp);
    if (!model) return 1;
    auto cp = llama_context_default_params();
    cp.n_ctx = static_cast<uint32_t>(ids.size());
    if (const char *value = std::getenv("CITRON_REFERENCE_CONTEXT")) {
        char *end = nullptr;
        const long capacity = std::strtol(value, &end, 10);
        if (end == value || *end || capacity < 1 || capacity > 65536 ||
            static_cast<size_t>(capacity) < ids.size()) {
            std::fprintf(stderr, "invalid CITRON_REFERENCE_CONTEXT\n");
            llama_model_free(model);
            llama_backend_free();
            return 1;
        }
        cp.n_ctx = static_cast<uint32_t>(capacity);
    }
    cp.n_batch = cp.n_ubatch = 1;
    cp.n_threads = cp.n_threads_batch = 8;
    cp.type_k = cp.type_v = GGML_TYPE_Q8_0;
    if (!use_vulkan) cp.offload_kqv = cp.op_offload = false;
    Capture capture{argc == 5 ? argv[3] : "", std::regex(argc == 5 ? argv[4] : ""), 0, true, {}};
    if (argc == 5) {
        cp.cb_eval = capture_tensor;
        cp.cb_eval_user_data = &capture;
    }
    auto *ctx = llama_init_from_model(model, cp);
    if (!ctx) return 1;
    std::fprintf(stderr, "reference context: requested=%u actual=%u kv=Q8_0\n", cp.n_ctx, llama_n_ctx(ctx));
    auto *batch = llama_batch_ext_init(ctx);
    if (!batch) return 1;
    const int vocab = llama_vocab_n_tokens(llama_model_get_vocab(model));
    bool ok = true;
    for (llama_pos pos = 0; pos < static_cast<llama_pos>(ids.size()); ++pos) {
        capture.pos = pos;
        capture.occurrences.clear();
        llama_batch_ext_clear(batch);
        if (ids[pos] < 0 || ids[pos] >= vocab || llama_batch_ext_add_token(batch, 0, ids[pos]) != 0 ||
            !llama_batch_ext_set_pos(batch, 0, &pos) || !llama_batch_ext_set_output_logits(batch, 0, true) ||
            llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
            ok = false;
            break;
        }
        const float *logits = llama_get_logits_ith(ctx, -1);
        if (!logits || !std::all_of(logits, logits + vocab, [](float x) { return std::isfinite(x); }) ||
            std::fwrite(logits, sizeof(float), vocab, stdout) != static_cast<size_t>(vocab)) {
            ok = false;
            break;
        }
    }
    llama_batch_ext_free(batch);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
    return ok && capture.ok && std::fflush(stdout) == 0 ? 0 : 1;
}

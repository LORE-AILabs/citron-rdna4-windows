// Diagnostic-only Linux ELF interposer. Build against the exact pinned headers.
// The runner must require successful audit rows; an un-interposed call is NOT evidence.
#include "ggml-backend.h"
#include <cstdio>
#include <cstdlib>
#include <dlfcn.h>

using run_fn = decltype(&ggml_backend_sched_graph_compute_async);

extern "C" enum ggml_status ggml_backend_sched_graph_compute_async(
    ggml_backend_sched_t sched, struct ggml_cgraph *graph) {
    static const auto real = reinterpret_cast<run_fn>(
        dlsym(RTLD_NEXT, "ggml_backend_sched_graph_compute_async"));
    if (!real || !sched || !graph) {
        std::fprintf(stderr, "issue8-scheduler {\"status\":\"error\",\"reason\":\"missing real scheduler or graph\"}\n");
        return GGML_STATUS_FAILED;
    }
    const int count = ggml_backend_sched_get_n_backends(sched);
    auto backend = count == 1 ? ggml_backend_sched_get_backend(sched, 0) : nullptr;
    auto device = backend ? ggml_backend_get_device(backend) : nullptr;
    if (!device || ggml_backend_dev_type(device) != GGML_BACKEND_DEVICE_TYPE_CPU) {
        std::fprintf(stderr, "issue8-scheduler {\"status\":\"rejected\",\"count\":%d}\n", count);
        return GGML_STATUS_FAILED;
    }
    auto buft = ggml_backend_sched_get_buffer_type(sched, backend);
    auto bufdev = buft ? ggml_backend_buft_get_device(buft) : nullptr;
    // At the pinned GGML revision the built-in CPU buffer type has
    // .device = NULL. Accept that only when it is the actual CPU device's
    // default buffer type; a generic host or GPU staging type is not proof.
    const bool own_cpu_buffer = buft && buft == ggml_backend_dev_buffer_type(device);
    const bool typed_cpu_buffer = bufdev && ggml_backend_dev_type(bufdev) == GGML_BACKEND_DEVICE_TYPE_CPU;
    if (!own_cpu_buffer || (bufdev && !typed_cpu_buffer) || !ggml_backend_buft_is_host(buft)) {
        std::fprintf(stderr, "issue8-scheduler {\"status\":\"rejected\",\"reason\":\"non-CPU compute buffer\"}\n");
        return GGML_STATUS_FAILED;
    }
    const auto status = real(sched, graph);
    const auto bytes = ggml_backend_sched_get_buffer_size(sched, backend);
    std::fprintf(stderr, "issue8-scheduler {\"status\":\"%s\",\"count\":1,\"device\":\"CPU\",\"host_buffer\":true,\"compute_bytes\":%zu}\n",
                 status == GGML_STATUS_SUCCESS ? "ok" : "error", bytes);
    return status;
}

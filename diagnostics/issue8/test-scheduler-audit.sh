#!/usr/bin/env bash
# Test the actual ELF interposer against a miniature mock shared library, using
# the pinned real public header. No model or hardware needed; not a GPU test.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cxx=${CXX:-c++}
header=deps/llama.cpp/ggml/include
cat > "$tmp/mock.cpp" <<'CPP'
#include "ggml-backend.h"
#include <cstdlib>
struct ggml_backend_sched {};
struct ggml_backend {};
struct ggml_backend_device {};
struct ggml_backend_buffer_type {};
struct ggml_cgraph {};
static ggml_backend b;
static ggml_backend_device d;
static ggml_backend_buffer_type t, other;
static int mode() { const char *s=std::getenv("TEST_MODE"); return s?std::atoi(s):0; }
int ggml_backend_sched_get_n_backends(ggml_backend_sched_t) { return mode()==1?2:1; }
ggml_backend_t ggml_backend_sched_get_backend(ggml_backend_sched_t,int) { return &b; }
ggml_backend_dev_t ggml_backend_get_device(ggml_backend_t) { return &d; }
enum ggml_backend_dev_type ggml_backend_dev_type(ggml_backend_dev_t) {
    return mode()==2?GGML_BACKEND_DEVICE_TYPE_GPU:GGML_BACKEND_DEVICE_TYPE_CPU;
}
ggml_backend_buffer_type_t ggml_backend_sched_get_buffer_type(ggml_backend_sched_t,ggml_backend_t) { return mode()==5?&other:&t; }
ggml_backend_buffer_type_t ggml_backend_dev_buffer_type(ggml_backend_dev_t) { return &t; }
ggml_backend_dev_t ggml_backend_buft_get_device(ggml_backend_buffer_type_t) { return nullptr; }
bool ggml_backend_buft_is_host(ggml_backend_buffer_type_t) { return mode()!=3; }
size_t ggml_backend_sched_get_buffer_size(ggml_backend_sched_t,ggml_backend_t) { return 4096; }
enum ggml_status ggml_backend_sched_graph_compute_async(ggml_backend_sched_t,ggml_cgraph *) {
    return mode()==4?GGML_STATUS_FAILED:GGML_STATUS_SUCCESS;
}
CPP
cat > "$tmp/main.cpp" <<'CPP'
#include "ggml-backend.h"
int main() {
    return ggml_backend_sched_graph_compute_async(
        reinterpret_cast<ggml_backend_sched_t>(1),reinterpret_cast<ggml_cgraph *>(1))==GGML_STATUS_SUCCESS?0:1;
}
CPP
flags=(-std=c++17 -Wall -Wextra -Werror -I "$header")
"$cxx" "${flags[@]}" -shared -fPIC "$tmp/mock.cpp" -o "$tmp/libmock.so"
"$cxx" "${flags[@]}" "$tmp/main.cpp" -L "$tmp" -lmock -Wl,-rpath,"$tmp" -o "$tmp/probe"
"$cxx" "${flags[@]}" -shared -fPIC diagnostics/issue8/cpu-scheduler-audit.cpp -ldl -o "$tmp/audit.so"
TEST_MODE=0 LD_PRELOAD="$tmp/audit.so" "$tmp/probe" 2>"$tmp/ok"
grep -Fq '"status":"ok","count":1,"device":"CPU","host_buffer":true,"compute_bytes":4096' "$tmp/ok"
for mode in 1 2 3 4 5; do
  if TEST_MODE="$mode" LD_PRELOAD="$tmp/audit.so" "$tmp/probe" 2>"$tmp/negative"; then
    echo "negative control unexpectedly succeeded: $mode" >&2; exit 1
  fi
  grep -Eq '"status":"(rejected|error)"' "$tmp/negative"
done
echo 'scheduler audit: CPU allowed; multi-backend, GPU, nonhost buffer, foreign host buffer, failed execution rejected'

#!/usr/bin/env bash
# Compile the real reference-logits capture callback with pinned headers.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/capture.cpp" <<'CPP'
#define main reference_main_unused
#include "diagnostics/reference-logits.cpp"
#undef main
#include <cassert>
static char sample='A';
static bool contiguous=true;
bool ggml_is_contiguous(const ggml_tensor *) { return contiguous; }
size_t ggml_nbytes(const ggml_tensor *) { return 1; }
void ggml_backend_tensor_get(const ggml_tensor *, void *data,size_t,size_t size) {
    assert(size==1); *static_cast<char *>(data)=sample;
}
int main(int argc,char **argv) {
    assert(argc==2);
    Capture c{argv[1],std::regex("hc_mixed-0"),0,true,{}};
    ggml_tensor tensor{};
    std::strcpy(tensor.name,"hc_mixed-0");
    assert(capture_tensor(&tensor,true,&c));
    assert(capture_tensor(&tensor,false,&c));
    sample='B';
    assert(capture_tensor(&tensor,false,&c));
    assert(std::ifstream(c.directory+"/0-hc_mixed-0.bin").get()=='A');
    assert(std::ifstream(c.directory+"/0-hc_mixed-0.1.bin").get()=='B');
    c.pos=1; c.occurrences.clear();
    sample='C'; assert(capture_tensor(&tensor,false,&c));
    assert(std::ifstream(c.directory+"/1-hc_mixed-0.bin").get()=='C');
    c.pos=0; c.occurrences.clear();
    assert(!capture_tensor(&tensor,false,&c));  // existing path never overwritten
    assert(!c.ok);
    assert(std::ifstream(c.directory+"/0-hc_mixed-0.bin").get()=='A');
    c.pos=2; c.ok=true; contiguous=false;
    assert(!capture_tensor(&tensor,false,&c) && !c.ok);
}
CPP
"${CXX:-c++}" -std=c++17 -Wall -Wextra -Werror -ffunction-sections -fdata-sections \
  -I . -I deps/llama.cpp/include -I deps/llama.cpp/ggml/include "$tmp/capture.cpp" \
  -Wl,--gc-sections -o "$tmp/capture"
mkdir "$tmp/data"
"$tmp/capture" "$tmp/data"
echo 'reference capture: duplicate names, position resets, existing output and strided tensor controls passed'

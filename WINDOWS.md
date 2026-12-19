# Citron-RDNA4 on Windows

This fork runs [Citron-RDNA4](https://github.com/tmasabari/citron-rdna4) on Windows. Upstream targets Linux with Mesa RADV on an RX 9070. Here the same engine builds under MSYS2 and runs on AMD's Windows driver.

You need an RDNA4 card with 16 GB, the two model files upstream pins, and about an hour for the first build. Nothing else changes: the API, the model, and the ordinary profiles are upstream's.

## What I tested

One machine, so read the numbers that way.

- RX 9070 XT 16 GB, also driving the display. Ryzen 5 5600X, 48 GB RAM.
- Windows, AMD driver 26.11.2, Vulkan 1.4.359.
- Ruby 4.0.10 from MSYS2. Upstream measured on Ruby 3.3.8.

At 32K context, without speculation:

| | tok/s |
|---|---:|
| Decode, prose | 175.1 |
| Decode, code | 174.8 |
| Prefill, 8,513 tokens | 3,532 |
| Prefill, 21,603 tokens | 3,853 |

Median of three runs, temperature 0.6, reasoning low, 1,024 output tokens, prompt cache off. Upstream reports 164.6–167.2 tok/s ordinary decode on the non-XT card, which has fewer compute units. The 574 tok/s on the upstream README is a synthetic DFlash2 run where the drafter was almost always right. Real prose and code don't look like that, and this fork doesn't claim it.

Quality held up. On a 40-question set I also use for other engines, Citron scored 39/40, the same as the comparison engine. All ten code answers passed their tests when I ran them. Japanese output, JSON, stop strings, and questions over a 10,069-token document were fine.

The conditions, the harder question sets, and the full answers are in [docs/evidence/2026-12-19-windows.md](docs/evidence/2026-12-19-windows.md).

## Before you start

**The memory guard is 256 MiB here, not 512.** Upstream reserves 512 MiB on top of what the driver reports. On this display-driving card, with the desktop and a few GPU apps holding about 1.3 GB, 16K missed by 136 MiB at 512. An explicit 256 ran 16K and 32K. That's one machine's observation, not a guarantee: the reported budget moves, and a fixed reserve protects against future swings, which isn't the same thing as current usage. This fork's release policy allows an explicit 256 on Windows only, so every other ordinary check still runs and nothing passes `--experimental`. The default stays 512 everywhere.

**64K and DFlash2 work, but I wouldn't run them daily.** Both need the reserve down near 16 MiB on a card that also drives the display. I ran eleven requests in each configuration without a device loss or a display reset. One quiet afternoon isn't a promise, though. A browser opening a video can still make allocation fail. The experimental launcher says this out loud before it starts.

**Long reasoning can return an empty answer.** Citron passes the effort level to the template and doesn't cap reasoning tokens. On hard problems the model sometimes spends the whole output budget thinking. Give it a generous `max_tokens`, or turn reasoning off for work that doesn't need it.

One more fixed cost: when a prompt crosses a size class, the engine rebuilds its graph. A short request can take about ten seconds of wall clock even though the token rates look normal.

## Install

### 1. MSYS2 and packages

Install [MSYS2](https://www.msys2.org/), then open the **UCRT64** shell. Everything below runs there. The plain MSYS shell won't work, because the extension has to link against the UCRT Ruby.

```sh
pacman -Syu
pacman -S --needed git make unzip diffutils \
  mingw-w64-ucrt-x86_64-git-lfs \
  mingw-w64-ucrt-x86_64-gcc \
  mingw-w64-ucrt-x86_64-libgomp \
  mingw-w64-ucrt-x86_64-ruby \
  mingw-w64-ucrt-x86_64-cmake \
  mingw-w64-ucrt-x86_64-ninja \
  mingw-w64-ucrt-x86_64-shaderc \
  mingw-w64-ucrt-x86_64-spirv-tools \
  mingw-w64-ucrt-x86_64-vulkan-headers \
  mingw-w64-ucrt-x86_64-vulkan-loader
gem install webrick rake minitest
```

Don't skip `libgomp`. The gcc package doesn't pull it in, and the build fails late without it. `spirv-tools` matters too: the workspace shaders need `spirv-dis` and `spirv-as`, so `glslc` alone isn't enough.

Versions I built with: gcc 16.2.0, Ruby 4.0.10, CMake 4.5.1, make 4.4.1, glslc 2026.5, SPIRV-Tools v2026.4, WEBrick 1.9.2. Newer ones will probably work. I haven't tried older ones.

### 2. Clone and build

```sh
GIT_LFS_SKIP_SMUDGE=1 git clone --recurse-submodules https://github.com/LORE-AILabs/citron-rdna4-windows
cd citron-rdna4
git lfs install --skip-repo
git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt
rake native
rake shaders
ruby bin/citron --version
```

The LFS step isn't optional. The clone skips LFS content, and `rake shaders` needs the 30 MB LangFix checkpoint from the submodule. Without it the shader build stops partway through and tells you to fetch the weights. `--skip-repo` is there because the repository ships its own pre-push hook; a plain `git lfs install` inside the checkout exits 2. The file should be 30,046,716 bytes with SHA-256 `5c9126410c4134b38753d3323f0c6848a629fd6fe8ffd919613f4fcbe8b5045b`.

`rake shaders` compiles 187 shaders and validates them. If it stops on a missing `spirv-dis`, you installed the shader compiler without SPIRV-Tools.

For the chat UI, which is optional:

```sh
rake chat_ui
```

### 3. The model

Citron wants the exact pair upstream pins in [docs/GUIDE.md](docs/GUIDE.md#tested-model-setup). Download both files and check the hashes before you do anything else. A filename that looks right isn't enough, because catalogs change.

| File | SHA-256 |
|---|---|
| `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf` | `6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033` |
| `Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf` (PLE) | `419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4` |

The loader finds the second shard by editing the first shard's name, so the PLE file has to sit beside it under the matching name. Use a hard link rather than a copy. The file is about 10.7 GB, and MSYS2's `ln -s` copies large files under some settings, which you'll notice only when the disk fills.

In PowerShell:

```powershell
New-Item -ItemType HardLink `
  -Path "D:\models\Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf" `
  -Target "D:\models\Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf"
```

Hard links can't cross drives. If the two files live on different drives, move one or use a directory junction.

### 4. Run it

```sh
export CITRON_MODEL=/d/models/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
deployment/windows/serve-ordinary.sh 32768 4096
```

The API listens on `http://127.0.0.1:8083/v1` with the model name `qwen4-35b-a3b-rdna4`. It has no authentication and serves one inference at a time, same as upstream. Keep it on loopback.

| Context | Command | Notes |
|---|---|---|
| 32K | `serve-ordinary.sh 32768 4096` | What I recommend. Prefill is fast here. |
| 16K | `serve-ordinary.sh 16384 32` | Works, but the narrow batch makes prefill slow. |
| 64K | `serve-experimental.sh ordinary 65536 4096 16` | Thin margin. See above. |
| DFlash2 16K | `serve-experimental.sh dflash 16384 4096 16` | Needs `CITRON_DRAFT`. Code got about 28% faster; prose didn't move. |

Add `--ui` through `CITRON_UI=1` if you built the chat UI.

## What the port changes

Four files in the engine, 68 lines. The code changes sit inside `#ifdef _WIN32` or `if(WIN32)`, and the release policy change applies on Windows only, so the Linux build sees the same behaviour as before.

- `src/weights.c` maps the embedding file with `CreateFileMapping` and `MapViewOfFile`, since Windows has no `mmap`. The mapping handle stays alive next to the view, because the Ruby loader closes its own file right after mapping. `PrefetchVirtualMemory` replaces `madvise`; it's a hint, and the rows read the same without it.
- `ext/citron/CMakeLists.txt` links Ruby's import library. An ELF extension can leave Ruby symbols undefined. A Windows DLL can't.
- `ext/citron/bindings.c` exports `Init_citron_native`.
- The release policy allows an explicit 256 MiB memory guard on Windows, as described above. Every other ordinary check still runs, and the default stays 512 MiB.

The part I expected to break didn't. Upstream's shader comments say the cooperative-matrix register layout follows RADV and isn't portable to arbitrary drivers. I checked it before building anything else: known asymmetric inputs, wave32 forced, all 256 elements compared against a CPU reference, for both the standard path and the hand-packed one, in fp16 and int8. AMD's Windows driver agreed every time. If a future driver changes that layout, the engine will produce wrong answers quietly, so it's worth rechecking after a major driver update.

That check ships in `diagnostics/`, so another card or driver can be tested before trusting output:

```sh
glslc -fshader-stage=compute diagnostics/coopmat-layout-check.comp -o coopmat-layout-check.spv
gcc -O2 diagnostics/coopmat-layout-check.c -o coopmat-layout-check -lvulkan-1 -lm
./coopmat-layout-check coopmat-layout-check.spv
```

On Windows the loader is `-lvulkan-1`; Linux uses `-lvulkan`. It uses the first discrete GPU, or a device id passed as the second argument (hex, as printed in its GPU list), and exits 1 if any path disagrees with the CPU reference. The packaged version was run here on 2026-12-19 both ways and passed every path; a deliberately shifted layout failed with exit 1, so the check does catch a wrong layout rather than passing everything.

I can't test the Linux build here. The branches are narrow, but the upstream policy test run stopped at a failing `push_privacy_test` and the items after it weren't run, so I won't call that suite passing. Someone building it on RADV is the real test.

## What CI does and doesn't tell you

There's a Windows workflow that builds the native extension under MSYS2 UCRT64, compiles all 187 shaders and validates the SPIR-V, and runs the policy tests that don't need POSIX signals or `/proc`. A green run means the code still compiles with current MSYS2 packages and the shaders are well formed. That's worth knowing, because MSYS2 is a rolling distribution and a Ruby or gcc update can break the link step without anyone here touching a line.

It doesn't mean the engine works on your card. A GitHub runner has no RDNA4 GPU, so nothing in CI executes a shader. The cooperative-matrix layout, whether 32K fits inside the budget your driver reports, and whether the answers are right all need real hardware. CI can't catch a driver that packs fragments differently, which is the failure this fork worries about most, because that one produces wrong answers quietly instead of an error.

Two gaps are deliberate and labelled rather than hidden. The push-privacy test is skipped on Windows with a comment in the workflow, so a green run says nothing about it; the full `rake policy_test` and the repository's pre-push hook stay intact. And Linux is untested by me. The port's changes sit inside `#ifdef _WIN32`, `if(WIN32)` or the Windows arm of the release policy, so the Linux build should see the same behaviour as upstream, but "should" is doing real work in that sentence. Someone building it on RADV is the actual test.

## Reporting your hardware

If you try this on another card or driver, a report helps even when the build stops. Run `bash diagnostics/collect-env.sh` from the repository root in the UCRT64 shell. It prints the commit, GPU and driver, Vulkan extensions, toolchain versions and how much dedicated VRAM other processes hold, and it scrubs your user name, paths and machine name out of the block before you see it. It only reads, and it doesn't need administrator rights.

The layout check above is the part I'd most like to see. If it disagrees with the CPU reference on your driver, that's a finding rather than a mistake, and it's the thing that decides whether this fork is usable beyond the machine it was written on. The hardware report template asks for both outputs together.

## Credit

Citron-RDNA4 is [tmasabari](https://github.com/tmasabari/citron-rdna4)'s work, adapted from Kazuho Oku's [Citron](https://github.com/kazuho/citron). This fork adds Windows support and nothing else. MIT, same as upstream. The engine license doesn't cover the model weights.

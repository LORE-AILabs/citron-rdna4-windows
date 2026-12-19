# citron-rdna4-windows

An unofficial Windows port of [Citron-RDNA4](https://github.com/tmasabari/citron-rdna4), [tmasabari](https://github.com/tmasabari)'s RDNA4 adaptation of Kazuho Oku's [Citron](https://github.com/kazuho/citron). Upstream runs on Linux with Mesa RADV. This fork builds the same engine under MSYS2 and runs it on AMD's Windows driver.

The engine itself is upstream's: native Vulkan inference for Qwen4-35B-A3B on a single 16 GB RDNA4 card, with an OpenAI-compatible API and no CUDA or ROCm runtime. For how the engine works, its Linux benchmarks, and its long-context experiments, read the [upstream README](https://github.com/tmasabari/citron-rdna4). I haven't copied that material here, because most of it describes a different platform than this fork.

## What I tested

One machine, so read the numbers that way: an RX 9070 XT 16 GB that also drives the display, AMD driver 26.11.2, Vulkan 1.4.359, Ruby 4.0.10 from MSYS2. Other cards and drivers aren't tested yet.

At 32K context, without speculation, prose decode was **175.1 tok/s** and prefill over 21,603 tokens was **3,853 tok/s**. Quality held up too: 39/40 on a question set I also use for other engines, and all ten code answers passed their tests when I ran them.

You'll see 574 tok/s on the upstream README. That's a synthetic DFlash2 run on Linux where the drafter was almost always right. Real prose and code don't look like that, and this fork doesn't claim it. Conditions, harder question sets, and the full record are in [docs/evidence/2026-12-19-windows.md](docs/evidence/2026-12-19-windows.md).

## Start here

[WINDOWS.md](WINDOWS.md) has the whole path: the MSYS2 packages, the build, the two model files and their hashes, the launchers, and the limits. The short version, once MSYS2 UCRT64 and the model are in place:

```sh
export CITRON_MODEL=/d/models/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
deployment/windows/serve-ordinary.sh 32768 4096
```

The API listens on `http://127.0.0.1:8083/v1` with the model name `qwen4-35b-a3b-rdna4`. It has no authentication and serves one inference at a time, same as upstream. Keep it on loopback.

Don't follow upstream's quick start for this fork. Those steps install Ubuntu packages, clone the Linux release, and launch the RX 9070 Linux scripts.

## Limits worth knowing first

- **32K is the configuration I recommend.** 64K and DFlash2 both work, but on a card that also drives the display they need the memory reserve down near 16 MiB. They're experimental here, and the launcher says so before it starts.
- **The memory guard is 256 MiB on Windows, not 512.** Upstream's 512 missed 16K by 136 MiB on this machine, where the desktop holds about 1.3 GB. The policy allows an explicit 256 on Windows only, so every other ordinary check still runs. The default stays 512 everywhere.
- **Long reasoning can return an empty answer.** The engine doesn't cap reasoning tokens, so hard problems sometimes spend the whole output budget thinking. Give it a generous `max_tokens`, or turn reasoning off.
- **One card, one driver.** I can't test the Linux build either. The changes sit inside Windows branches, but the upstream policy test run stopped at a failing item, so I won't call that suite passing.

Upstream's 128K and 256K profiles, its soak results, and its CI and release badges describe the Linux project. I haven't run those profiles here, so this fork doesn't claim them.

## What the port changes

Four files in the engine, 68 lines, all inside `#ifdef _WIN32` or `if(WIN32)`. Windows file mapping replaces `mmap`, the extension links Ruby's import library and exports its entry point, and the release policy allows the memory guard above. [WINDOWS.md](WINDOWS.md) explains each one.

The part I expected to break didn't. Upstream's shader comments say the cooperative-matrix register layout follows RADV and isn't portable to arbitrary drivers. I checked it before building anything else, comparing all 256 elements against a CPU reference on six paths, and AMD's Windows driver agreed every time. That check ships in [diagnostics/](diagnostics/), so another card or a new driver can be tested before you trust the output.

## Credit and license

Citron-RDNA4 is [tmasabari](https://github.com/tmasabari/citron-rdna4)'s work, adapted from Kazuho Oku's [Citron](https://github.com/kazuho/citron). This fork adds Windows support and nothing else. It's MIT licensed, same as upstream; see [LICENSE](LICENSE). The engine license doesn't cover the model weights.

Problems with the Windows build belong here. Questions about the engine, its Linux profiles, or its benchmarks belong [upstream](https://github.com/tmasabari/citron-rdna4).

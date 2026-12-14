# Tested model setup

The [validated candidate](results/2026-12-14-dflash2-candidate.md) reuses these exact three pinned weights. Verify the adjacent PLE and drafter hashes before using the [recommended launcher](DFLASH2-PARAMETERS.md); no new model download or quantization is required if they already match.

The RX 9070 evidence uses **Qwen4-35B-A3B GSQ-RCO IQ3_XXS** and a specific compatible IQ4_NL per-layer embedding (PLE) shard. Weight files are not shipped or automatically downloaded. Obtain files under their own licenses. The original upstream recipe uses the larger Q8_0 n-gram table; this project tested the IQ4_NL table below. Other compatible tables need separate validation.

| File | Source |
|---|---|
| Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf | [ISTA-DASLab model repository](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf | [Unsloth model repository](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), exact historical PLE file |

Use the named first shard and the target-named adjacent second shard. The tested second file may be a symlink to the Unsloth PLE shard. Do not overwrite an existing shard without inspecting it. Use absolute paths to the two local files:

```sh
read -r -p 'Absolute path of target first shard: ' CITRON_MODEL
read -r -p 'Absolute path of tested PLE shard: ' PLE
export CITRON_MODEL
shard2="${CITRON_MODEL%-00001-of-00002.gguf}-00002-of-00002.gguf"
printf '%s  %s\n' \
  6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033 "$CITRON_MODEL" \
  419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 "$PLE" |
  sha256sum -c -
# Only after both hashes match, and if the target-named shard does not exist:
ln -s -- "$PLE" "$shard2"
sha256sum "$CITRON_MODEL" "$shard2"
```

If the target-named second shard already exists, check its hash and use it if it matches; do not replace it blindly. The expected PLE tensor is per_layer_token_embd.weight, IQ4_NL, dimensions [128,160003584], at least 160003086 required rows. Hash and shape identity do not prove quality equivalence with Q8_0 PLE. Catalog contents can change; the hashes, rather than a filename alone, define the tested artifacts.

## Optional experimental drafter

The historical Q8_0 DFlash2 file (Qwen4-35B-A3B-DFlash2-Q8_0.gguf) has SHA-256:

`7edcdaf1c20aa629e2638fbde50310db5f560aa3dabb863cddf47e7bd185ef18`

The upstream [BF16 conversion](https://huggingface.co/gufo-org/Qwen4-35B-A3B-DFlash2-GGUF/resolve/66d7eb473e4a26ce6331e7cf78a2551b439e341a/Qwen4-35B-A3B-DFlash2-BF16.gguf) derives from [RadixArk](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2). The historical recipe uses an appropriate llama-quantize build and retains BF16 selectors:

```sh
llama-quantize --tensor-type 'selector_.*=bf16' \
  Qwen4-35B-A3B-DFlash2-BF16.gguf Qwen4-35B-A3B-DFlash2-Q8_0.gguf q8_0
```

The conversion's bytes can depend on tool revision; verify the output, do not assume a matching hash. The raw drafter is accepted by Citron; no separate Strata pack is interchangeable. See [experimental guide](EXPERIMENTAL.md). No model distribution rights are implied by the engine license.

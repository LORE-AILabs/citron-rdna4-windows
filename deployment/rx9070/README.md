# Citron-RDNA4 beta deployment

Candidate ordinary profiles: 16K/32, 32K/4096 and 64K/4096 (context/physical prefill batch). Set the Vulkan index explicitly; never assume card1 on another machine. Use only one GPU engine. No automatic model downloads. Build with rake compile; optional UI needs rake chat_ui and --ui.

    export CITRON_ROOT="$PWD"
    export CITRON_MODEL=/absolute/path/to/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
    vulkaninfo --summary
    read -r -p 'Vulkan index of the discrete RX 9070: ' CITRON_GPU
    export CITRON_GPU
    deployment/rx9070/serve-ordinary.sh 32768 4096

Or use llama-swap (not both):

    llama-swap -validate -config deployment/rx9070/llama-swap.yaml
    llama-swap -listen 127.0.0.1:8090 -config deployment/rx9070/llama-swap.yaml

All profiles advertise qwen4-35b-a3b-rdna4. Only one is resident. 128K and DFlash2 are experimental and deliberately absent from the proxy. HTTP has no authentication; bind loopback. See docs/release/BETA.md for final hardware sign-off.

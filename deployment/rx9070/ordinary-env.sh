#!/usr/bin/env bash
# Source this file; keep only explicitly named CITRON inputs in this process.
citron_ordinary_environment() {
    local key
    while IFS= read -r key; do
        case "$key" in
            CITRON_*)
                case " $* " in
                    *" $key "*) ;;
                    *) unset "$key" ;;
                esac ;;
        esac
    done < <(compgen -e)
    export CITRON_HOST_STAGING=1
    export CITRON_VRAM_GUARD_MIB=512
    export CITRON_VRAM_RESERVE_MIB=512
}

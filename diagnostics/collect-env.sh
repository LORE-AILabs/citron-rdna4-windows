#!/usr/bin/env bash
# Collect the environment details a hardware report needs, in one block
# you can paste into a public issue.
#
#   bash diagnostics/collect-env.sh
#
# Run it from the repository root in the MSYS2 UCRT64 shell. It only
# reads: no writes, no administrator rights, no network, and it does
# not start the engine or load a model. Missing tools print
# "unavailable" instead of stopping the script.
#
# The output is scrubbed before you see it. Your user name, home and
# checkout paths, machine name and anything that looks like a serial
# or UUID are replaced, because this text is meant to be pasted in
# public. Read it once anyway before you post it.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 1

have() { command -v "$1" >/dev/null 2>&1; }
line() { printf '%s: %s\n' "$1" "$2"; }

collect() {
  echo "citron-rdna4-windows environment"
  echo "--------------------------------"

  # Repository state. The remote URL stays out on purpose: it can
  # carry a token or a local path.
  if have git && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    line "commit" "$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
    line "branch" "$(git branch --show-current 2>/dev/null || echo unknown)"
    if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
      line "working tree" "modified (file names omitted)"
    else
      line "working tree" "clean"
    fi
    # Submodule pins matter for the shader build; the leading -/+ is
    # the part worth seeing.
    git submodule status 2>/dev/null | sed 's/^/submodule: /'
  else
    line "commit" "unavailable (not a git checkout?)"
  fi
  [ -f VERSION ] && line "VERSION" "$(head -n1 VERSION)"

  # Windows build. `ver` is a cmd builtin, so ask PowerShell first
  # and fall back quietly.
  if have powershell.exe; then
    ps_os=$(powershell.exe -NoProfile -NonInteractive -Command \
      '$o=Get-CimInstance Win32_OperatingSystem; "$($o.Caption) build $($o.BuildNumber)"' \
      2>/dev/null | tr -d '\r' | head -n1)
    line "windows" "${ps_os:-unavailable}"
    # Adapter RAM from CIM is a 32-bit field and wraps above 4 GiB,
    # so it isn't printed here. The Vulkan heap sizes below are the
    # numbers to trust.
    powershell.exe -NoProfile -NonInteractive -Command \
      'Get-CimInstance Win32_VideoController | ForEach-Object { "display adapter: $($_.Name) | driver $($_.DriverVersion) | $($_.DriverDate)" }' \
      2>/dev/null | tr -d '\r'
    ram=$(powershell.exe -NoProfile -NonInteractive -Command \
      '[math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB)' \
      2>/dev/null | tr -d '\r' | head -n1)
    [ -n "${ram:-}" ] && line "system RAM" "${ram} GiB"
  else
    line "windows" "unavailable (no powershell.exe on PATH)"
  fi
  line "uname" "$(uname -srm 2>/dev/null || echo unavailable)"
  line "MSYSTEM" "${MSYSTEM:-unset (are you in the UCRT64 shell?)}"

  echo
  echo "toolchain"
  for tool in gcc ruby cmake make ninja glslc spirv-val git; do
    if have "$tool"; then
      v=$("$tool" --version 2>&1 | head -n1)
      line "  $tool" "${v:-present, version unknown}"
    else
      line "  $tool" "unavailable"
    fi
  done
  if have gem; then
    for g in webrick rake minitest; do
      v=$(gem list --exact "$g" 2>/dev/null | head -n1)
      line "  gem $g" "${v:-not installed}"
    done
  fi
  if have pacman; then
    line "  pacman" "$(pacman --version 2>/dev/null | sed -n 2p | sed 's/^ *//')"
  fi

  echo
  echo "vulkan"
  if have vulkaninfo; then
    # vulkaninfo prints a lot, including file paths for layers and
    # ICDs. Keep only the device summary fields this engine depends
    # on, then let the scrubber catch anything that slipped through.
    vulkaninfo --summary 2>/dev/null | grep -E \
      'deviceName|deviceType|deviceID|vendorID|driverName|driverInfo|driverID|apiVersion|driverVersion|conformanceVersion|Vulkan Instance Version' \
      | sed 's/^ *//; s/^/  /'
    echo "  extensions this engine cares about:"
    exts=$(vulkaninfo 2>/dev/null)
    for e in VK_KHR_cooperative_matrix VK_EXT_memory_budget \
             VK_KHR_shader_bfloat16 VK_KHR_16bit_storage \
             VK_KHR_8bit_storage VK_KHR_shader_float16_int8 \
             VK_EXT_shader_image_atomic_int64 VK_KHR_shader_subgroup_extended_types; do
      if printf '%s' "$exts" | grep -q "$e"; then
        line "    $e" "present"
      else
        line "    $e" "absent"
      fi
    done
  else
    echo "  vulkaninfo unavailable (install mingw-w64-ucrt-x86_64-vulkan-tools,"
    echo "  or run the layout check below - it prints the GPU and driver too)"
  fi

  echo
  echo "GPU memory right now"
  if have powershell.exe; then
    # Dedicated VRAM in use, summed across processes. Process names
    # aren't printed: what matters for the memory guard is how much
    # the desktop and other apps hold, not which apps they are.
    # These counters don't need administrator rights, but they are
    # absent on some driver installs.
    powershell.exe -NoProfile -NonInteractive -Command '
      try {
        $s = (Get-Counter "\GPU Process Memory(*)\Dedicated Usage" -ErrorAction Stop).CounterSamples
        $tot = ($s | Measure-Object CookedValue -Sum).Sum
        $n = ($s | Where-Object { $_.CookedValue -gt 1MB }).Count
        "  dedicated VRAM in use: {0:N0} MiB across {1} processes over 1 MiB" -f ($tot/1MB), $n
      } catch { "  dedicated VRAM in use: unavailable (GPU counters not present)" }
      try {
        $a = (Get-Counter "\GPU Adapter Memory(*)\Dedicated Usage" -ErrorAction Stop).CounterSamples
        foreach ($x in $a) { if ($x.CookedValue -gt 0) { "  adapter dedicated usage: {0:N0} MiB" -f ($x.CookedValue/1MB) } }
      } catch { }
    ' 2>/dev/null | tr -d '\r'
    echo "  note: the WDDM budget itself moves with display load. The engine"
    echo "  logs the budget it saw at startup, and that line is worth more"
    echo "  than any number taken here while nothing is running."
  else
    echo "  unavailable"
  fi

  echo
  echo "cooperative-matrix layout check"
  # Reuse an existing result if the user already ran it. Compiling
  # and running it here would write files and touch the GPU, which
  # this script promises not to do.
  found=""
  for f in coopmat-layout-check.txt diagnostics/coopmat-layout-check.txt \
           coopmat-result.txt diagnostics/coopmat-result.txt; do
    if [ -f "$f" ]; then found=$f; break; fi
  done
  if [ -n "$found" ]; then
    echo "  from $found:"
    sed 's/^/  /' "$found" | head -n 40
  elif [ -x ./coopmat-layout-check ] || [ -x ./coopmat-layout-check.exe ]; then
    echo "  binary is built but no saved result. Please run it and paste"
    echo "  the output, or save it as coopmat-layout-check.txt and rerun this."
  else
    echo "  not run yet. Build and run it as WINDOWS.md describes, then either"
    echo "  paste its output into the issue or save it as"
    echo "  coopmat-layout-check.txt and rerun this script."
  fi
}

# Scrub anything that identifies the machine or the person. This runs
# over the whole block rather than field by field, so a tool that
# prints a path in its version banner doesn't leak one.
scrub() {
  local user host home win_home root
  user=${USER:-${USERNAME:-}}
  host=${HOSTNAME:-${COMPUTERNAME:-}}
  home=${HOME:-}
  win_home=${USERPROFILE:-}
  root=$ROOT
  local prog='s/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<uuid>/g
s/(serial|SerialNumber|UUID|uuid|MachineGuid|ProductId|hostname|HostName|computer|user|UserName)[[:space:]:=]+[^[:space:]]+/\1 <redacted>/g
s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g
s#([A-Za-z]:\\Users\\)[^\\[:space:]]+#\1<user>#g
s#(/home/|/Users/)[^/[:space:]]+#\1<user>#g
s#https?://[^[:space:]@]+@#https://<redacted>@#g'
  # Literal replacements for the values we know. Escape regex and
  # delimiter characters first; paths contain plenty of both.
  add() {
    [ -n "${1:-}" ] || return 0
    local esc
    esc=$(printf '%s' "$1" | sed 's/[][\.*^$/|(){}+?#]/\\&/g')
    prog="$prog
s#$esc#$2#g"
  }
  add "$root" "<checkout>"
  add "$home" "<home>"
  add "$win_home" "<home>"
  # MSYS2 also shows the Windows profile in POSIX form.
  if have cygpath; then
    # Tools disagree about which form a path takes: MSYS2 prints
    # /d/work/repo while a native binary in the same block prints
    # D:\work\repo. Redact both spellings of the checkout and home.
    add "$(cygpath -w "$root" 2>/dev/null)" "<checkout>"
    add "$(cygpath -m "$root" 2>/dev/null)" "<checkout>"
    if [ -n "$win_home" ]; then
      add "$(cygpath -u "$win_home" 2>/dev/null)" "<home>"
    fi
    if [ -n "$home" ]; then
      add "$(cygpath -w "$home" 2>/dev/null)" "<home>"
    fi
  fi
  add "$host" "<machine>"
  # User name last, and only when it's long enough not to mangle
  # ordinary words in tool banners.
  if [ "${#user}" -ge 3 ]; then add "$user" "<user>"; fi
  sed -E "$prog"
}

collect | scrub

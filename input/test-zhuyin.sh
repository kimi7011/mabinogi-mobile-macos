#!/bin/bash
# Compare the stock and corrected builtin IME in separate disposable bottles.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
stock_bin="${CROSSOVER_APP:-/Applications/CrossOver.app}/Contents/SharedSupport/CrossOver/bin"
patched="${1:?Pass the full path to bin/wine inside the tested Wine copy}"
[[ -x "$stock_bin/wine" && -x "$patched" && "$stock_bin/wine" != "$patched" ]]
temp="$(mktemp -d "${TMPDIR:-/tmp}/mabi-ime.XXXXXX")"
export CX_BOTTLE_PATH="$temp/bottles"
unset CX_INITIALIZED WINEPREFIX
mkdir "$CX_BOTTLE_PATH"
trap 'rm -rf "$temp"' EXIT
if [[ -n "${2:-}" ]]; then
    cp "$2" "$temp/check-ime.exe"
else
    x86_64-w64-mingw32-gcc -O2 -Wall -Werror -static "$here/check-ime.c" -limm32 -o "$temp/check-ime.exe"
fi
for mode in stock patched; do
    export CX_BOTTLE="MabiIMETest-$mode"
    wine="$stock_bin/wine"
    if [[ "$mode" = patched ]]; then wine="$patched"; fi
    "$stock_bin/cxbottle" --bottle "$CX_BOTTLE" --create --template win10_64
    drive="$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c"
    touch "$drive/ime-test-bottle.marker"
    cp "$temp/check-ime.exe" "$drive/check-ime.exe"
    "$stock_bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait-all
    "$wine" --bottle "$CX_BOTTLE" --no-gui --wait "$drive/check-ime.exe" "$mode" | tee "$temp/$mode.log"
    "$wine" --bottle "$CX_BOTTLE" --no-gui --wait-all
    grep -q "PASS: $mode, " "$temp/$mode.log"
done

#!/bin/bash
# The only process receiving synthetic Win32 input is the off-screen fixture.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
resources="${1:?Pass the built .app path}/Contents/Resources"
bin="${CROSSOVER_APP:-/Applications/CrossOver.app}/Contents/SharedSupport/CrossOver/bin"
temp="$(mktemp -d "${TMPDIR:-/tmp}/mabi-focus.XXXXXX")"
export CX_BOTTLE_PATH="$temp/bottles" CX_BOTTLE=MabiFocusTest
unset CX_INITIALIZED WINEPREFIX
mkdir "$CX_BOTTLE_PATH"
drive="$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c"
cleanup_focus_test() {
    if [[ -d "$drive" ]]; then
        "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait-all || true
    fi
    rm -rf "$temp"
}
trap cleanup_focus_test EXIT
x86_64-w64-mingw32-gcc -O2 -Wall -Werror -static -DUNICODE \
    "$here/check-focus.c" -o "$temp/fixture.exe"
"$bin/cxbottle" --bottle "$CX_BOTTLE" --create --template win10_64
touch "$drive/focus-test-bottle.marker"
cp "$resources/MabinogiFocus.exe" "$drive/"
mkdir -p "$drive/Nexon/Library/MabinogiMobile_TW/appdata"
for location in "" "Nexon/Library/MabinogiMobile_TW/appdata/"; do
    mode=game
    if [[ -z "$location" ]]; then mode=wrong-path; fi
    target="$drive/${location}MabinogiMobile.exe"
    cp "$temp/fixture.exe" "$target"
    "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait "$target" "$mode" | tee "$temp/log"
    grep -q 'PASS: Return and keypad Enter' "$temp/log"
    if [[ "$mode" = wrong-path ]]; then grep -q 'PASS: ignored same executable' "$temp/log"; fi
done
grep -q 'PASS: skipped transient loss' "$temp/log"

#!/bin/bash
# Reproduce a macOS Dock restore in a disposable bottle, using only the packaged driver.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
resources="${1:?Pass a built launcher .app}/Contents/Resources"
root="${CROSSOVER_APP:-/Applications/CrossOver.app}/Contents"
stock="$root/SharedSupport/CrossOver"
driver=lib/wine/x86_64-unix/winemac.so
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$root/Info.plist")" == '26.3.0.39832' ]]
[[ -f "$resources/WineDock.so" && -x "$stock/bin/cxbottle" ]]
tmp="$(mktemp -d "${TMPDIR:-/tmp}/mabi-restore.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
unset WINEPREFIX CX_INITIALIZED CX_ROOT WINELOADER WINESERVER
export CX_BOTTLE_PATH="$tmp/bottles" CX_BOTTLE="MabiRestore-${tmp##*.}"
drive="$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c"
copy="$tmp/SharedSupport/CrossOver"
wine="$copy/bin/wine"
job=""
cleanup() {
    if [[ -n "$job" ]]; then
        touch "$drive/restore.abort" || true
        wait "$job" || true
        cat "$tmp/result" || true
    fi
    if [[ -f "$drive/restore.marker" ]]; then
        "$wine" --scope private --bottle "$CX_BOTTLE" --no-gui --wait-all || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
x86_64-w64-mingw32-gcc -O2 -Wall -Werror -static -municode -mwindows \
    "$here/check-restore.c" -o "$tmp/fixture.exe"
xcrun swiftc -O "$here/restore-window.swift" -o "$tmp/control"
mkdir "$CX_BOTTLE_PATH" "$tmp/SharedSupport" "$tmp/Resources"
cp -cR "$stock" "$copy" || ditto "$stock" "$copy"
[[ -f "$copy/$driver" && ! -L "$copy/$driver" && ! "$copy/$driver" -ef "$stock/$driver" ]]
cp "$resources/WineDock.so" "$copy/$driver"
cp "$root/Resources/app-icon-roundrect-mask.png" "$tmp/Resources/"
"$stock/bin/cxbottle" --bottle "$CX_BOTTLE" --create --template win10_64
[[ -d "$drive" && ! -L "$drive" && ! -e "$drive/Nexon" ]]
touch "$drive/restore.marker"
game="$drive/Nexon/Library/MabinogiMobile_TW/appdata"
mkdir -p "$game"
# Same Unity class and driver. Only the verified game path should be corrected.
for name in Control.exe MabinogiMobile.exe; do
    expected=baseline
    if [[ "$name" == MabinogiMobile.exe ]]; then expected=fixed; fi
    title="Restore fixture ${tmp##*.} $expected"
    cp "$tmp/fixture.exe" "$game/$name"
    "$wine" --scope private --bottle "$CX_BOTTLE" --no-gui --wait --debugmsg -all \
        --workdir "$game" "$game/$name" "$title" "$expected" > "$tmp/result" 2>&1 &
    job=$!
    "$tmp/control" "$drive" "$game/$name" "$title"
    wait "$job"
    job=""
    cat "$tmp/result"
    grep -q "^PASS $expected" "$tmp/result"
    rm "$drive"/restore.[123].{ready,minimized}
done

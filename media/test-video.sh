#!/bin/bash
# No game, account, or existing bottle required.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
resources="${1:?Pass the built .app path}/Contents/Resources"
bin="${CROSSOVER_APP:-/Applications/CrossOver.app}/Contents/SharedSupport/CrossOver/bin"
temp="$(mktemp -d "${TMPDIR:-/tmp}/mabi-video.XXXXXX")"
export CX_BOTTLE_PATH="$temp/bottles" CX_BOTTLE=MabiVideoTest CX_GRAPHICS_BACKEND=dxmt
unset CX_INITIALIZED WINEPREFIX
cleanup_video_test() {
    if [[ -d "$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c" ]]; then
        "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait-all || true
    fi
    rm -rf "$temp"
}
trap cleanup_video_test EXIT
mkdir "$CX_BOTTLE_PATH"
x86_64-w64-mingw32-gcc -O2 -Wall -Werror -static -municode "$here/check-frame.c" \
    -o "$temp/check-frame.exe" -ld3d11 -ldxgi -lmfplat -lmfreadwrite -lmfuuid -lole32 -luuid
"$bin/cxbottle" --bottle "$CX_BOTTLE" --create --template win10_64 \
    --param 'EnvironmentVariables:CX_GRAPHICS_BACKEND=dxmt'
drive="$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c"
for name in mfplat mfreadwrite; do
    cp "$resources/$name-native.dll" "$drive/windows/system32/$name.dll"
done
export WINEDLLOVERRIDES='mfplat,mfreadwrite=n'
for size in 466x310 1280x852 480x270; do
    "${FFMPEG:-ffmpeg}" -loglevel error -f lavfi -i "color=black:s=$size:r=30:d=1" \
        -vf 'drawbox=x=24:y=0:w=80:h=ih:color=white:t=fill' -an -c:v libx264 -pix_fmt yuv420p \
        -movflags +faststart "$drive/$size.mp4"
    "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait "$temp/check-frame.exe" \
        "C:\\$size.mp4" "${size%x*}" "${size#*x}" | tee "$temp/result"
    grep -Fq "PASS: $size," "$temp/result"
done

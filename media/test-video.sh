#!/bin/bash
# No game, account, or existing bottle required.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
resources="${1:?Pass the built .app path}/Contents/Resources"
cx="${CROSSOVER_APP:-/Applications/CrossOver.app}"
runtime="$cx/Contents/SharedSupport/CrossOver"
bin="$runtime/bin"
temp="$(mktemp -d "${TMPDIR:-/tmp}/mabi-video.XXXXXX")"
export CX_BOTTLE_PATH="$temp/bottles" CX_BOTTLE=MabiVideoTest CX_GRAPHICS_BACKEND=dxmt
export GST_REGISTRY_1_0="$temp/registry.bin"
unset CX_INITIALIZED WINEPREFIX
cleanup_video_test() {
    if [[ -d "$CX_BOTTLE_PATH/$CX_BOTTLE/drive_c" ]]; then
        "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait-all || true
    fi
    rm -rf "$temp"
}
trap cleanup_video_test EXIT
# Match the launcher's version and checksum gate. Replace only the module in
# this test's disposable Wine copy, never the one installed by CrossOver.
module=lib/wine/x86_64-unix/winegstreamer.so
if [[ -f "$resources/WineGStreamer.so" &&
      "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$cx/Contents/Info.plist")" == 26.3.0.39832 &&
      "$(shasum -a 256 "$runtime/$module" | cut -d' ' -f1)" == 1a1b12a5860447a3e9aa73d29c6a0686a0526c193cc863fd7cfab0a9eaa1c0d3 ]]; then
    cp -cR "$runtime" "$temp/CrossOver"
    [[ -f "$temp/CrossOver/$module" && ! -L "$temp/CrossOver/$module" ]]
    cp "$resources/WineGStreamer.so" "$temp/CrossOver/$module"
    bin="$temp/CrossOver/bin"
    echo 'Testing the packaged Wine GStreamer module'
else
    echo 'Testing the original CrossOver GStreamer module'
fi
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
for size in 466x310 1280x852 480x270 640x360 1920x1080; do
    "${FFMPEG:-ffmpeg}" -loglevel error -f lavfi -i "color=black:s=$size:r=30:d=1" \
        -vf 'drawbox=x=24:y=0:w=80:h=ih:color=white:t=fill' -an -c:v libx264 -pix_fmt yuv420p \
        -movflags +faststart "$drive/$size.mp4"
    # Wine background processes can retain a pipe past the end of the test.
    "$bin/wine" --bottle "$CX_BOTTLE" --no-gui --wait "$temp/check-frame.exe" \
        "C:\\$size.mp4" "${size%x*}" "${size#*x}" > "$temp/result" 2>&1 || { cat "$temp/result" >&2; exit 1; }
    cat "$temp/result"
    if grep -Eq 'GStreamer[^ ]*-CRITICAL|gst_video_info_from_caps: assertion' "$temp/result"; then
        echo "GStreamer failed during $size playback" >&2
        exit 1
    fi
    grep -Fq "PASS: $size," "$temp/result"
done

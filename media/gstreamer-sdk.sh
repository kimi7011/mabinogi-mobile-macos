#!/bin/bash
# Source this from the Wine macOS build directory. Only headers and link targets
# are needed here. At run time Wine loads CrossOver's own libraries from lib64.
set -euo pipefail
if ! command -v zstd >/dev/null; then
    echo '建置影片相容元件需安裝 zstd。可執行 brew install zstd。' >&2
    exit 1
fi
mkdir -p ../gst-sdk
extract_sdk() {
    local pkg="$1.conda" hash="$2"
    shift 2
    curl --disable -fsSL --proto '=https' --retry 2 --max-time 120 -o "../gst-sdk/$pkg" \
        "https://conda.anaconda.org/conda-forge/osx-64/$pkg"
    printf '%s  %s\n' "$hash" "../gst-sdk/$pkg" | shasum -a 256 -c -
    unzip -p "../gst-sdk/$pkg" 'pkg-*.tar.zst' | zstd -dq | tar -xf - -C ../gst-sdk "$@"
}
extract_sdk glib-2.78.4-h81c1438_4 \
    0e1ef56ec3bc4b58b1a54095e44c636bd32fd0da12ff1c9001e19c9f26f9c614 \
    include/glib-2.0 lib/glib-2.0/include lib/libglib-2.0.dylib lib/libgobject-2.0.dylib
extract_sdk libglib-2.78.4-h81c1438_4 \
    fc0e4e35cce6a405970270f6cf0e4bb52aff4bc9701ba987f0c07ab3c2c8233b 'lib/libglib-*.dylib' 'lib/libgobject-*.dylib'
extract_sdk gstreamer-1.24.4-hbc75551_1 \
    37aa014ab6c9ebb98ee11a2b23719f71e472ca14a7f892a6b8d5f37c60333eac include/gstreamer-1.0 'lib/libgst*.dylib'
extract_sdk gst-plugins-base-1.24.4-h0e442b8_1 \
    c5de30e321472cd79abce6133a62635db8f103f0066ea5d1291880fb5a29e8af include/gstreamer-1.0 'lib/libgst*.dylib'

export GSTREAMER_CFLAGS="-I../gst-sdk/include/gstreamer-1.0 -I../gst-sdk/include/glib-2.0 -I../gst-sdk/lib/glib-2.0/include"
export GSTREAMER_LIBS="-L../gst-sdk/lib -lgstvideo-1.0 -lgstaudio-1.0 -lgstbase-1.0 -lgsttag-1.0 -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0 -Wl,-rpath,@loader_path/../../../lib64"

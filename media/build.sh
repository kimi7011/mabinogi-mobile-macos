#!/bin/bash
# Build Wine's MF modules for native loading from the selected bottle.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$here/../Support/media"
mkdir -p "$out"
inputs="$(cat "$here/build.sh" "$here/mfreadwrite-padded-nv12.patch" | shasum -a 256)"
if [[ -f "$out/inputs" && "$(<"$out/inputs")" == "$inputs" ]] &&
    (cd "$out" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1); then
    exit 0
fi

# macOS ships Bison 2.3. Prefer Homebrew's keg-only Bison when installed.
if command -v brew >/dev/null && [[ -x "$(brew --prefix)/opt/bison/bin/bison" ]]; then
    export PATH="$(brew --prefix)/opt/bison/bin:$PATH"
fi
if ! command -v x86_64-w64-mingw32-gcc >/dev/null ||
    ! bison --version | head -1 | grep -Eq ' ([3-9]|[1-9][0-9]+)\.'; then
    echo '建置影片相容元件需安裝 MinGW-w64 和 Bison 3 以上。可執行 brew install mingw-w64 bison。' >&2
    exit 1
fi
stage="$(mktemp -d "$out/.build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cd "$stage"
fetch_source() {
    local archive="$1.tar.gz"
    curl --disable --fail --silent --show-error --location --proto '=https' --retry 2 \
        --max-time 300 --output "$archive" "https://codeload.github.com/$2"
    echo "$3  $archive" | shasum -a 256 -c -
    mkdir "$1"
    tar -xzf "$archive" -C "$1" --strip-components=1
}
fetch_source wine wine-mirror/wine/tar.gz/refs/tags/wine-11.0 \
    f09e8153aa46a581d2b56a5b1363b04832070b9409d9244a68cf482b243ff14a
fetch_source shared FurkanDGN/wine-mfplat-shared-textures/tar.gz/abb03c69f917fed9df342c9bd9f73cf53e9027b0 \
    6d762648915e464b58ed60b39b72d355763dc73281dc400b2d02857f0404d4f5

cd wine
for fix in ../shared/mfplat-shared-textures.patch ../shared/mfplat-reuse-linear-buffers.patch \
           ../shared/mfreadwrite-skip-redundant-copy.patch "$here/mfreadwrite-padded-nv12.patch"; do
    patch -f -F 0 -p1 < "$fix"
done
# Without this change Wine redirects the files back to its global builtin DLLs.
./configure --enable-archs=x86_64 --without-x --without-freetype --disable-tests > ../configure.log 2>&1 ||
    { tail -30 ../configure.log >&2; exit 1; }
sed 's/ -Wl,--wine-builtin / /g' Makefile > Makefile.native
make -f Makefile.native -j6 dlls/mfplat/x86_64-windows/mfplat.dll \
    dlls/mfreadwrite/x86_64-windows/mfreadwrite.dll > ../make.log 2>&1 ||
    { tail -40 ../make.log >&2; exit 1; }
for name in mfplat mfreadwrite; do
    dll="dlls/$name/x86_64-windows/$name.dll"
    if [[ "$(dd if="$dll" bs=1 skip=64 count=16 2>/dev/null)" == 'Wine builtin DLL' ]]; then
        echo "$dll 仍是 Wine 內建元件，無法從容器載入。" >&2
        exit 1
    fi
    x86_64-w64-mingw32-strip --strip-debug -o "../$name-native.dll" "$dll"
done
cp COPYING.LIB ../Wine-LGPL.txt
cp ../shared/LICENSE ../SharedTextures-MIT.txt
cd ..
shasum -a 256 *-native.dll *.txt > SHA256SUMS
printf '%s\n' "$inputs" > inputs
mv *-native.dll *.txt SHA256SUMS inputs "$out/"

#!/bin/bash
# Build the input, Dock and video modules for the game's private Wine runtime.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$here/../../Support/ime}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
media="$here/../../media"
fixes=("$here"/{wine-11-ime,crossover-26.3-ime,crossover-26.3-dock,crossover-26.3-restore,crossover-26.3-frames}.patch "$media/crossover-26.3-gstreamer.patch")
inputs="$(cat "$0" "$media/gstreamer-sdk.sh" "${fixes[@]}" | shasum -a 256)"
if [[ -z "${IME_SOURCE_OUTPUT:-}" && -f "$out/inputs" && "$(<"$out/inputs")" == "$inputs" ]] &&
   (cd "$out" && shasum -a 256 -c SHA256SUMS >/dev/null 2>&1); then exit 0; fi
stage="$(mktemp -d "$out/.build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
if command -v brew >/dev/null && [[ -x "$(brew --prefix)/opt/bison/bin/bison" ]]; then
    export PATH="$(brew --prefix)/opt/bison/bin:$PATH"
fi
archive="${CROSSOVER_SOURCE_ARCHIVE:-$stage/crossover.tar.gz}"
if [[ -z "${CROSSOVER_SOURCE_ARCHIVE:-}" ]]; then
    curl --disable -fsSL --proto '=https' --retry 2 --max-time 600 -o "$archive" \
        https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz
fi
printf '%s  %s\n' ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872 "$archive" | shasum -a 256 -c -
mkdir "$stage/wine"
tar -xzf "$archive" -C "$stage/wine" --strip-components=2 sources/wine
cd "$stage/wine"
for fix in "${fixes[@]}"; do patch -f -F 0 -p1 < "$fix"; done
if [[ -n "${IME_SOURCE_OUTPUT:-}" ]]; then
    # Archive the full corresponding source before configure generates any files.
    cp "$here/BUILDING.md" "$stage/BUILDING.md"
    cp "$media/gstreamer-sdk.sh" "$stage/"
    COPYFILE_DISABLE=1 tar -czf "$IME_SOURCE_OUTPUT" -C "$stage" BUILDING.md gstreamer-sdk.sh wine
fi
# Keep the source tree clean for both the Windows module and the x86_64
# macOS driver used by CrossOver on Apple silicon and Intel Macs.
src="$stage/wine"
mkdir "$stage/tools" "$stage/mac"
cd "$stage/tools"
"$src/configure" --enable-archs=x86_64 --without-x --without-freetype --disable-tests > "$stage/configure.log" 2>&1 ||
    { tail -30 "$stage/configure.log" >&2; exit 1; }
make -j6 dlls/imm32/x86_64-windows/imm32.dll > "$stage/make.log" 2>&1 ||
    { tail -30 "$stage/make.log" >&2; exit 1; }
SOURCE_DATE_EPOCH=1796983498 x86_64-w64-mingw32-strip --strip-debug \
    -o "$stage/imm32.dll" dlls/imm32/x86_64-windows/imm32.dll
cd "$stage/mac"
source "$media/gstreamer-sdk.sh"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
# CrossOver loads this soname at runtime; our win32u link dependency is not shipped.
ac_cv_lib_soname_MoltenVK=libMoltenVK.dylib \
CC="$(xcrun -f clang) -arch x86_64 -mmacosx-version-min=12.0" \
CXX="$(xcrun -f clang++) -arch x86_64 -mmacosx-version-min=12.0" \
    "$src/configure" --build="$(uname -m)-apple-darwin" --host=x86_64-apple-darwin \
        --with-wine-tools="$stage/tools" --enable-archs=x86_64 --without-x --without-freetype --disable-tests --with-gstreamer \
        > "$stage/mac-configure.log" 2>&1 || { tail -30 "$stage/mac-configure.log" >&2; exit 1; }
make -j6 dlls/winemac.drv/winemac.so dlls/winegstreamer/winegstreamer.so > "$stage/mac-make.log" 2>&1 ||
    { tail -30 "$stage/mac-make.log" >&2; exit 1; }
cp dlls/winemac.drv/winemac.so dlls/winegstreamer/winegstreamer.so "$stage/"
for module in winemac.so winegstreamer.so; do
    /usr/bin/codesign --force --sign - --timestamp=none "$stage/$module"
done
cp "$src/COPYING.LIB" "$stage/Wine-LGPL.txt"
cd "$stage"
shasum -a 256 imm32.dll winemac.so winegstreamer.so Wine-LGPL.txt > SHA256SUMS
printf '%s\n' "$inputs" > inputs
mv imm32.dll winemac.so winegstreamer.so Wine-LGPL.txt SHA256SUMS inputs "$out/"

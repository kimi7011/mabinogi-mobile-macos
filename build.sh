#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")" && pwd)"
build_dir="${1:-$project_dir/dist}"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"
if ! /usr/bin/xcrun --find swiftc >/dev/null 2>&1; then
    echo '請先安裝 Apple Command Line Tools：xcode-select --install' >&2
    exit 1
fi
stage="$(mktemp -d "$build_dir/.mabinogi-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/瑪奇 Mobile 啟動.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/module-cache"
cp "$project_dir/Info.plist" "$app/Contents/Info.plist"
cp "$project_dir/NexonBridge.swift" "$stage/main.swift"
wrapper_pe="$project_dir/Support/cefhelper-wrapper.pe"
vuplex_pe="$project_dir/Support/vuplex-wrapper.pe"
mkdir -p "$project_dir/Support"
# Both wrappers are built from the same source. Check the cached outputs as well.
wrapper_checksums="$project_dir/Support/wrappers.sha256"
if ! (cd "$project_dir" && shasum -a 256 -c "$wrapper_checksums" >/dev/null 2>&1); then
    if ! command -v i686-w64-mingw32-gcc >/dev/null 2>&1 || ! command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
        echo '建置網頁相容元件需要 MinGW-w64。可執行 brew install mingw-w64。' >&2
        exit 1
    fi
    i686-w64-mingw32-gcc -O2 -s -mwindows -o "$wrapper_pe" "$project_dir/cefhelper-wrapper.c" -static
    x86_64-w64-mingw32-gcc -O2 -s -mwindows \
        -DREAL_NAME='"Vuplex WebView.mabinogi-original.exe"' \
        -o "$vuplex_pe" "$project_dir/cefhelper-wrapper.c" -static
    (cd "$project_dir" && shasum -a 256 cefhelper-wrapper.c Support/cefhelper-wrapper.pe Support/vuplex-wrapper.pe > "$wrapper_checksums")
fi
cp "$wrapper_pe" "$app/Contents/Resources/cefhelper-wrapper.pe"
cp "$vuplex_pe" "$app/Contents/Resources/vuplex-wrapper.pe"
# Rebuild from source so a cached helper cannot silently undo an input fix.
x86_64-w64-mingw32-gcc -O2 -Wall -Werror -static -s -mwindows -municode \
    "$project_dir/input/game-focus.c" -o "$app/Contents/Resources/MabinogiFocus.exe"
bash "$project_dir/media/build.sh"
bash "$project_dir/input/zhuyin/build.sh"
cp "$project_dir/Support/ime/winemac.so" "$app/Contents/Resources/WineDock.so"
cp "$project_dir/Support/ime/winegstreamer.so" "$app/Contents/Resources/WineGStreamer.so"
cp "$project_dir/Support/ime/imm32.dll" "$app/Contents/Resources/WineIME.dll"
cp "$project_dir/Support/ime/SHA256SUMS" "$app/Contents/Resources/WineIME-SHA256.txt"
cp "$project_dir/input/zhuyin/"{wine-11-ime,crossover-26.3-ime,crossover-26.3-dock,crossover-26.3-restore,crossover-26.3-frames}.patch "$app/Contents/Resources/"
cp "$project_dir/media/crossover-26.3-gstreamer.patch" "$app/Contents/Resources/"
cp "$project_dir/Support/media/"{mfplat-native.dll,mfreadwrite-native.dll,Wine-LGPL.txt,SharedTextures-MIT.txt} \
    "$app/Contents/Resources/"
cp "$project_dir/network-settings.sh" "$app/Contents/Resources/network-settings.sh"
if [ -n "${MABINOGI_ICON_PATH:-}" ]; then
    /usr/bin/iconutil -c iconset -o "$stage/CustomIcon.iconset" "$MABINOGI_ICON_PATH"
    mkdir -p "$app/Contents/Resources"
    cp "$MABINOGI_ICON_PATH" "$app/Contents/Resources/CustomIcon.icns"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string CustomIcon.icns' "$app/Contents/Info.plist"
fi
arch="$(/usr/bin/uname -m)"
case "$arch" in arm64|x86_64) ;; *) echo '不支援此處理器架構。' >&2; exit 1 ;; esac
/usr/bin/xcrun swiftc -swift-version 5 -O -target "${arch}-apple-macosx12.0" \
    -module-cache-path "$stage/module-cache" -framework AppKit \
    "$stage/main.swift" "$project_dir/ZhuyinRuntime.swift" "$project_dir/GameExitProcesses.swift" "$project_dir/GameExitTracker.swift" \
    "$project_dir/NexonStartupRecovery.swift" "$project_dir/GameBackgroundLoad.swift" "$project_dir/GameDisplayGuard.swift" \
    "$project_dir/GameExitTests.swift" -o "$app/Contents/MacOS/NexonBridge"
icon_file="${MABINOGI_ICON_PATH:-}"
if [ -n "${MABINOGI_DMG_PATH:-}" ] && [ -z "$icon_file" ]; then
    # Release builds embed the current Taiwan App Store artwork, validated like the App's runtime fetch.
    lookup="$stage/app-store.json"
    artwork_pattern='^https://is[0-9]+-ssl\.mzstatic\.com/image/thumb/([A-Za-z0-9_-][A-Za-z0-9_.-]*/)+[0-9]{2,4}x[0-9]{2,4}bb\.(jpg|jpeg|png|webp)$'
    fetch() { /usr/bin/curl --disable --fail --silent --show-error --proto '=https' --max-time 30 --max-filesize 4194304 -o "$2" "$1"; }
    fetch 'https://itunes.apple.com/lookup?id=6759030432&country=tw' "$lookup"
    track_id="$(/usr/bin/plutil -extract results.0.trackId raw -o - "$lookup")"
    bundle_id="$(/usr/bin/plutil -extract results.0.bundleId raw -o - "$lookup")"
    artwork_url="$(/usr/bin/plutil -extract results.0.artworkUrl512 raw -o - "$lookup")"
    if [[ "$track_id" != 6759030432 || "$bundle_id" != com.nexon.devcat.mm.tw || ! "$artwork_url" =~ $artwork_pattern ]]; then
        echo '無法驗證台灣 App Store 的瑪奇 Mobile 圖示來源。' >&2
        exit 1
    fi
    if ! fetch "${artwork_url%/*}/1024x1024bb.png" "$stage/artwork"; then fetch "$artwork_url" "$stage/artwork"; fi
    "$app/Contents/MacOS/NexonBridge" --make-app-icon "$stage/artwork" "$stage/MabinogiOfficial.iconset"
    icon_file="$app/Contents/Resources/MabinogiOfficial.icns"
    /usr/bin/iconutil -c icns -o "$icon_file" "$stage/MabinogiOfficial.iconset"
    /usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string MabinogiOfficial.icns' "$app/Contents/Info.plist"
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/NexonBridge" --self-test
if [ -e "$build_dir/瑪奇 Mobile 啟動.app" ]; then
    echo '輸出位置已有 App，請改用新的輸出資料夾。' >&2
    exit 1
fi
mv "$app" "$build_dir/瑪奇 Mobile 啟動.app"
echo "建置完成：$build_dir/瑪奇 Mobile 啟動.app"

# Release image: MABINOGI_DMG_PATH=/absolute/folder bash build.sh /absolute/build-folder
if [ -n "${MABINOGI_DMG_PATH:-}" ]; then
    mkdir -p "$MABINOGI_DMG_PATH"
    dmg_dir="$(cd "$MABINOGI_DMG_PATH" && pwd)"
    dmg="$dmg_dir/MabinogiMobileMac.dmg"
    if [ -e "$dmg" ]; then echo "輸出位置已有 $dmg，請改用新的資料夾。" >&2; exit 1; fi
    image_root="$stage/image"
    mkdir -p "$image_root"
    /usr/bin/ditto "$build_dir/瑪奇 Mobile 啟動.app" "$image_root/瑪奇 Mobile 啟動.app"
    ln -s /Applications "$image_root/應用程式"
    cp "$project_dir/uninstall.command" "$image_root/解除安裝.command"
    cat > "$image_root/打不開請看這裡.txt" <<'EOF'
1. 把「瑪奇 Mobile 啟動」拖到「應用程式」，再從「應用程式」開啟。
2. 若 macOS 顯示「無法打開」或「無法驗證開發者」，先按「完成」，
   到「系統設定 → 隱私權與安全性」，往下找到「瑪奇 Mobile 啟動」，按「強制打開」，
   再輸入 Mac 登入密碼確認。這只需要做一次，之後的更新會由 App 自動完成。
3. 第一次開啟時，App 會請你輸入一次管理員密碼來套用網路相容設定。

使用前需先安裝 CrossOver，並在容器內安裝台灣版 Nexon Launcher：
https://github.com/kimi7011/mabinogi-mobile-macos
EOF
    writable="$stage/writable.dmg"
    /usr/bin/hdiutil create -quiet -volname '瑪奇 Mobile 啟動' -srcfolder "$image_root" -fs HFS+ -format UDRW "$writable"
    # An external build directory may not permit nested mounts. Let macOS
    # choose the mount point, including when another version is already open.
    (
        /usr/bin/hdiutil attach -plist -nobrowse -noautoopen "$writable" > "$stage/mount.plist"
        disk="$(/usr/bin/plutil -extract system-entities.0.dev-entry raw -o - "$stage/mount.plist")"
        trap '/usr/bin/hdiutil detach -quiet "$disk"' EXIT
        volume="$(/usr/bin/python3 -c 'import plistlib,sys
print(next(e["mount-point"] for e in plistlib.load(sys.stdin.buffer)["system-entities"] if "mount-point" in e))' < "$stage/mount.plist")"
        cp "$build_dir/瑪奇 Mobile 啟動.app/Contents/Resources/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$build_dir/瑪奇 Mobile 啟動.app/Contents/Info.plist")" \
            "$volume/.VolumeIcon.icns"
        /usr/bin/SetFile -a C "$volume"
    )
    /usr/bin/hdiutil convert -quiet "$writable" -format UDZO -imagekey zlib-level=9 -o "$dmg"
    /usr/bin/hdiutil verify -quiet "$dmg"
    (cd "$dmg_dir" && /usr/bin/shasum -a 256 MabinogiMobileMac.dmg > SHA256SUMS.txt)
    echo "DMG 完成：$dmg"
    echo "上傳到 GitHub Release（標籤 v$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$project_dir/Info.plist")）：$dmg 與 $dmg_dir/SHA256SUMS.txt"
fi

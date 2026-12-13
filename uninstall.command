#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")" && pwd)"
target_dir="$HOME/Applications"
if [ ! -d "$target_dir/瑪奇 Mobile 啟動.app" ] && [ -d "/Applications/瑪奇 Mobile 啟動.app" ]; then
    target_dir=/Applications
fi
keep_network=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --app-dir)
            [ "$#" -ge 2 ] && [[ "$2" = /* ]] || { echo '--app-dir 需要絕對路徑。' >&2; exit 2; }
            target_dir="$2"; shift 2 ;;
        --keep-network) keep_network=true; shift ;;
        *) echo 'Usage: bash uninstall.command [--app-dir /absolute/path] [--keep-network]' >&2; exit 2 ;;
    esac
done
app="$target_dir/瑪奇 Mobile 啟動.app"
if [ -L "$app" ]; then echo '目標 App 是符號連結，已保留。' >&2; exit 1; fi
if [ -e "$app" ]; then
    app_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
    if [ "$app_id" != io.github.kimi7011.mabinogi-mobile-macos ]; then
        echo '同名 App 不屬於此版本，已保留 App 和網路設定。'
        exit 0
    fi
fi
echo '移除本專案的開機設定；CrossOver 容器、帳號與遊戲安裝資料會保留。'
network_script="$project_dir/network-settings.sh"
if [ ! -f "$network_script" ]; then network_script="$app/Contents/Resources/network-settings.sh"; fi
if ! $keep_network; then
    if [ ! -f "$network_script" ] || [ -L "$network_script" ]; then echo '找不到網路設定腳本，請用 --keep-network 只移除 App。' >&2; exit 1; fi
    /usr/bin/sudo /bin/bash "$network_script" remove
fi
# Recheck after the system authorization prompt in case the target changed.
if [ -L "$app" ]; then echo '目標 App 是符號連結，已保留。' >&2; exit 1; fi
if [ -d "$app" ]; then
    app_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
    if [ "$app_id" = io.github.kimi7011.mabinogi-mobile-macos ]; then
        "$app/Contents/MacOS/NexonBridge" --restore-handler
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app"
        mkdir -p "$HOME/.Trash"
        trash_dir="$(mktemp -d "$HOME/.Trash/MabinogiMobileMac.XXXXXX")"
        mv "$app" "$trash_dir/瑪奇 Mobile 啟動.app"
        cache="$HOME/Library/Caches/io.github.kimi7011.mabinogi-mobile-macos/wine-ime"
        if [ -d "$cache" ] && [ ! -L "$cache" ]; then
            in_use=false
            for loader in "$cache"/*/lib/wine/x86_64-unix/wine; do
                if [ -f "$loader" ] && /usr/sbin/lsof -t "$loader" >/dev/null 2>&1; then in_use=true; break; fi
            done
            if "$in_use"; then
                echo '遊戲容器正在使用注音快取，已保留在原處。'
            else
                mv "$cache" "$trash_dir/wine-ime"
            fi
        fi
        echo '啟動 App 已移到垃圾桶。'
    else
        echo '同名 App 不屬於此版本，已保留。'
    fi
fi

#!/bin/bash
# Only this fixed system configuration requires root. No executable is installed as root.
# Larger TCP send/receive buffers work around Wine/CrossOver socket limits that can stall
# Nexon downloads and delay world/player sync packets arriving into the game.
set -euo pipefail
label=io.github.kimi7011.mabinogi-mobile-macos.tcp
plist="/Library/LaunchDaemons/$label.plist"
target_value=1300000
send_key=net.inet.tcp.sendspace
recv_key=net.inet.tcp.recvspace
send_arg="$send_key=$target_value"
recv_arg="$recv_key=$target_value"
default_buffer=131072
action="${1:-}"
if [ "$action" != install ] && [ "$action" != remove ]; then
    echo 'Usage: sudo bash network-settings.sh install|remove' >&2
    exit 2
fi
if [ "$(/usr/bin/id -u)" != 0 ]; then
    echo '此操作需要管理員權限。' >&2
    exit 1
fi
valid_number() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
read_sysctl() { /usr/sbin/sysctl -n "$1"; }
if [ -L "$plist" ]; then echo '拒絕使用符號連結設定檔。' >&2; exit 1; fi

original_send=''
original_recv=''
needs_rewrite=false
if [ -e "$plist" ]; then
    # Refuse to replace or remove an unrelated file, even if it has the same name.
    [ "$(/usr/bin/stat -f %u "$plist")" = 0 ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist")" = "$label" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$plist")" = /usr/sbin/sysctl ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$plist")" = -w ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:2' "$plist")" = "$send_arg" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :RunAtLoad' "$plist")" = true ]
    original_send="$(/usr/libexec/PlistBuddy -c 'Print :MabinogiOriginalSendspace' "$plist")"
    valid_number "$original_send"
    existing_recv="$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:3' "$plist" 2>/dev/null || true)"
    if [ "$existing_recv" = "$recv_arg" ]; then
        original_recv="$(/usr/libexec/PlistBuddy -c 'Print :MabinogiOriginalRecvspace' "$plist")"
        valid_number "$original_recv"
    else
        # Older installs only raised sendspace. Upgrade in place so player sync can use a larger receive window.
        [ -z "$existing_recv" ]
        needs_rewrite=true
        original_recv="$(read_sysctl "$recv_key")"
        valid_number "$original_recv"
        if [ "$original_recv" = "$target_value" ]; then
            original_recv=$default_buffer
        fi
    fi
else
    if [ "$action" = remove ]; then echo '沒有此專案的開機設定，無需移除。'; exit 0; fi
    original_send="$(read_sysctl "$send_key")"
    original_recv="$(read_sysctl "$recv_key")"
    valid_number "$original_send"
    valid_number "$original_recv"
fi

write_plist() {
    local tmp
    tmp="$(/usr/bin/mktemp /Library/LaunchDaemons/.mabinogi-mobile-tcp.XXXXXX)"
    trap '/bin/rm -f "$tmp"' EXIT
    /bin/cat > "$tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>/usr/sbin/sysctl</string><string>-w</string><string>$send_arg</string><string>$recv_arg</string></array>
<key>RunAtLoad</key><true/>
<key>MabinogiOriginalSendspace</key><integer>$original_send</integer>
<key>MabinogiOriginalRecvspace</key><integer>$original_recv</integer>
</dict></plist>
EOF
    /usr/sbin/chown root:wheel "$tmp"
    /bin/chmod 0644 "$tmp"
    /usr/bin/plutil -lint "$tmp"
    /bin/mv "$tmp" "$plist"
    trap - EXIT
}

if [ "$action" = install ]; then
    if [ ! -e "$plist" ] || $needs_rewrite; then
        if $needs_rewrite && /bin/launchctl print "system/$label" >/dev/null 2>&1; then
            /bin/launchctl bootout "system/$label"
        fi
        write_plist
    fi
    /bin/launchctl enable "system/$label"
    if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
        /bin/launchctl kickstart "system/$label"
    else
        /bin/launchctl bootstrap system "$plist"
    fi
    for _attempt in 1 2 3 4 5; do
        if /bin/launchctl print "system/$label" | /usr/bin/grep -q 'last exit code = 0' &&
           [ "$(read_sysctl "$send_key")" = "$target_value" ] &&
           [ "$(read_sysctl "$recv_key")" = "$target_value" ]; then
            echo '開機自動設定已安裝，數值已驗證。'
            exit 0
        fi
        /bin/sleep 1
    done
    echo '開機項目未回報成功，請查看 launchctl print 的結果。' >&2
    exit 1
else
    if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
        /bin/launchctl bootout "system/$label"
    fi
    /bin/rm "$plist"
    restore=()
    if [ "$(read_sysctl "$send_key")" = "$target_value" ]; then
        restore+=("$send_key=$original_send")
    else
        echo 'TCP 傳送緩衝區已被其他設定變更，因此保留目前數值。'
    fi
    if [ "$(read_sysctl "$recv_key")" = "$target_value" ]; then
        restore+=("$recv_key=$original_recv")
    else
        echo 'TCP 接收緩衝區已被其他設定變更，因此保留目前數值。'
    fi
    if [ "${#restore[@]}" -gt 0 ]; then
        /usr/sbin/sysctl -w "${restore[@]}"
    fi
    echo '已移除此專案的開機項目。'
fi

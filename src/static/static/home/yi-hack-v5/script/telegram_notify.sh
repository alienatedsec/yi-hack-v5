#!/bin/sh
# telegram_notify.sh - send a Telegram message or photo from the camera (#165)
#
# Usage:
#   telegram_notify.sh text "message"          send a text message
#   telegram_notify.sh photo <file.jpg> [caption]  send a photo
#   telegram_notify.sh test                    send a test message
#
# Reads TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID / TELEGRAM_DRY_RUN from
# $YI_HACK_PREFIX/etc/system.conf. With TELEGRAM_DRY_RUN=yes nothing is
# sent over the network; the request is logged instead. Exit 0 on
# success (or dry-run), 1 on failure. The bot token is never printed.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
SYS_CONF="$YI_HACK_PREFIX/etc/system.conf"
# The bundled curl links against OpenSSL 1.1: libssl in the SD tree,
# libcrypto in /home/lib. No CA bundle exists on the camera, so pass
# the shipped one explicitly instead of -k.
export LD_LIBRARY_PATH="$YI_HACK_PREFIX/lib:/home/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
CACERT="$YI_HACK_PREFIX/etc/ca-certificates.crt"

get_conf() {
    sed -n "s/^$1=//p" "$SYS_CONF" 2>/dev/null | tail -1
}

TOKEN=$(get_conf TELEGRAM_BOT_TOKEN)
CHAT=$(get_conf TELEGRAM_CHAT_ID)
DRY=$(get_conf TELEGRAM_DRY_RUN)

[ -z "$TOKEN" ] || [ -z "$CHAT" ] && { echo "telegram: token or chat id not configured" >&2; exit 1; }

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] telegram: $*" >> "$YI_HACK_PREFIX/log/telegram.log"; }

send_api() {
    # $1 = method, rest = curl arguments (form fields)
    if [ "$DRY" = "yes" ]; then
        log "DRY-RUN $1 chat_id=$CHAT $*"
        return 0
    fi
    out=$(curl -s --max-time 30 --cacert "$CACERT" -F "chat_id=$CHAT" "$@" \
        "https://api.telegram.org/bot$TOKEN/$1" 2>/dev/null)
    ok=$(printf '%s' "$out" | jq -r '.ok // false' 2>/dev/null)
    if [ "$ok" = "true" ]; then
        log "$1 ok"
        return 0
    fi
    desc=$(printf '%s' "$out" | jq -r '.description // "no response"' 2>/dev/null)
    log "$1 failed: $desc"
    return 1
}

case "$1" in
    text)
        [ -n "$2" ] || { echo "usage: telegram_notify.sh text <message>" >&2; exit 1; }
        send_api sendMessage -F "text=$2"
        ;;
    photo)
        [ -f "$2" ] || { echo "telegram: photo not found: $2" >&2; exit 1; }
        if [ -n "$3" ]; then
            send_api sendPhoto -F "photo=@$2" -F "caption=$3"
        else
            send_api sendPhoto -F "photo=@$2"
        fi
        ;;
    test)
        send_api sendMessage -F "text=Telegram test from $(get_conf HOSTNAME 2>/dev/null || echo camera) at $(date '+%Y-%m-%d %H:%M:%S')"
        ;;
    *)
        echo "usage: $0 {text|photo|test} ..." >&2
        exit 1
        ;;
esac

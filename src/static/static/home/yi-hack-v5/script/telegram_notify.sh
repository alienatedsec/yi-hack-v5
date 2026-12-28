#!/bin/sh
# telegram_notify.sh - send a Telegram message or photo from the camera (#165)
#
# Usage:
#   telegram_notify.sh text "message"          send a text message
#   telegram_notify.sh photo <file.jpg> [caption]  send a photo
#   telegram_notify.sh snapshot [caption]      take a photo and send it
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

log() { mkdir -p "$YI_HACK_PREFIX/log"; echo "[$(date '+%Y-%m-%d %H:%M:%S')] telegram: $*" >> "$YI_HACK_PREFIX/log/telegram.log"; }

send_api() {
    # $1 = method, rest = curl arguments (form fields)
    # shift it away, or curl takes the method for a second URL to post to
    method=$1; shift
    if [ "$DRY" = "yes" ]; then
        log "DRY-RUN $method chat_id=$CHAT $*"
        return 0
    fi
    out=$(curl -s --max-time 60 --cacert "$CACERT" -F "chat_id=$CHAT" "$@" \
        "https://api.telegram.org/bot$TOKEN/$method" 2>/dev/null)
    ok=$(printf '%s' "$out" | jq -r '.ok // false' 2>/dev/null)
    if [ "$ok" = "true" ]; then
        log "$method ok"
        return 0
    fi
    desc=$(printf '%s' "$out" | jq -r '.description // "no response"' 2>/dev/null)
    log "$method failed: $desc"
    return 1
}

# Write one JPEG to $1. Returns 1 when no picture could be taken.
grab()
{
    if [ -x "$YI_HACK_PREFIX/bin/hwsnap" ]; then
        # The JPEG channel is 2 on non-1080p models, 3 on 1080p.
        case "$(cat /home/app/.camver 2>/dev/null)" in
            *_1080p) CHN=3 ;;
            *)       CHN=2 ;;
        esac
        "$YI_HACK_PREFIX/bin/hwsnap" -c $CHN > "$1" 2>/dev/null
    else
        # snapshot.sh is a CGI: drop its headers. read + cat keep the picture
        # binary-safe, awk does not. "Status:" is only sent on a failure.
        QUERY_STRING="res=low" "$YI_HACK_PREFIX/www/cgi-bin/snapshot.sh" 2>/dev/null | {
            CR=$(printf '\r')
            while IFS= read -r line; do
                case "$line" in
                    Status:*) exit 1 ;;
                    ""|"$CR") cat; exit 0 ;;
                esac
            done
            exit 1
        } > "$1"
    fi && [ -s "$1" ]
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
    snapshot)
        snap=/tmp/telegram_snap.$$.jpg
        trap 'rm -f "$snap"' EXIT
        grab "$snap" || { log "snapshot failed"; exit 1; }
        send_api sendPhoto -F "photo=@$snap" ${2:+-F "caption=$2"}
        ;;
    test)
        send_api sendMessage -F "text=Telegram test from $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
        ;;
    *)
        echo "usage: $0 {text|photo|snapshot|test} ..." >&2
        exit 1
        ;;
esac

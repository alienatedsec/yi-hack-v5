#!/bin/sh
# telegram_bot.sh - long-poll Telegram getUpdates and answer commands (#165)
#
# Commands (only from TELEGRAM_CHAT_ID):
#   /snapshot  take a snapshot with the existing snapshot.sh and send it
#   /status    uptime, load and firmware version
#   /help      command list
#
# Started by system.sh when TELEGRAM_ENABLED=yes. Exits cleanly when
# disabled or unconfigured; restarts itself after an API error.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
SYS_CONF="$YI_HACK_PREFIX/etc/system.conf"
NOTIFY="$YI_HACK_PREFIX/script/telegram_notify.sh"
# Bundled curl needs OpenSSL 1.1 libs (SD tree + /home/lib) and the
# shipped CA bundle; see telegram_notify.sh.
export LD_LIBRARY_PATH="$YI_HACK_PREFIX/lib:/home/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
CACERT="$YI_HACK_PREFIX/etc/ca-certificates.crt"

get_conf() { sed -n "s/^$1=//p" "$SYS_CONF" 2>/dev/null | tail -1; }

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] telegram_bot: $*" >> "$YI_HACK_PREFIX/log/telegram.log"; }

while :; do
    [ "$(get_conf TELEGRAM_ENABLED)" = "yes" ] || exit 0
    TOKEN=$(get_conf TELEGRAM_BOT_TOKEN)
    CHAT=$(get_conf TELEGRAM_CHAT_ID)
    [ -n "$TOKEN" ] && [ -n "$CHAT" ] || { sleep 30; continue; }

    resp=$(curl -s --max-time 40 --cacert "$CACERT" \
        "https://api.telegram.org/bot$TOKEN/getUpdates?timeout=30&offset=$(cat /tmp/telegram_offset 2>/dev/null || echo 0)" 2>/dev/null)
    [ -z "$resp" ] && { sleep 5; continue; }
    ok=$(printf '%s' "$resp" | jq -r '.ok // false' 2>/dev/null)
    [ "$ok" != "true" ] && { log "getUpdates failed"; sleep 10; continue; }

    printf '%s' "$resp" | jq -c '.result[]?' 2>/dev/null | while read -r upd; do
        printf '%s' "$upd" | jq -r '.update_id + 1' > /tmp/telegram_offset
        from_chat=$(printf '%s' "$upd" | jq -r '.message.chat.id // empty')
        text=$(printf '%s' "$upd" | jq -r '.message.text // empty')
        [ "$from_chat" = "$CHAT" ] || continue
        case "$text" in
            /snapshot*)
                snap=$(mktemp /tmp/telegram_snap.XXXXXX.jpg 2>/dev/null || echo /tmp/telegram_snap.jpg)
                if $YI_HACK_PREFIX/www/cgi-bin/snapshot.sh res=low > "$snap" 2>/dev/null && [ -s "$snap" ]; then
                    $NOTIFY photo "$snap" "Snapshot from $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
                else
                    $NOTIFY text "Snapshot failed on $(hostname)."
                fi
                rm -f "$snap"
                ;;
            /status*)
                $NOTIFY text "$(hostname) - up $(cut -d' ' -f1 /proc/uptime | cut -d. -f1)s, load $(cut -d' ' -f1-3 /proc/loadavg), fw $(cat $YI_HACK_PREFIX/version 2>/dev/null)"
                ;;
            /help*)
                $NOTIFY text "Commands: /snapshot - take a photo, /status - camera status, /help - this list"
                ;;
            *)
                [ -n "$text" ] && $NOTIFY text "Unknown command. Send /help."
                ;;
        esac
    done
done

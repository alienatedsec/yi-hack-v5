#!/bin/sh
# telegram_motion.sh - send new motion captures to Telegram (#165)
#
# Polls TELEGRAM_MOTION_DIR (default $YI_HACK_PREFIX/motion_files) for
# .jpg files newer than the last run and sends each one, throttled by
# TELEGRAM_THROTTLE seconds. Started by system.sh when
# TELEGRAM_ENABLED=yes and TELEGRAM_MOTION=yes.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
SYS_CONF="$YI_HACK_PREFIX/etc/system.conf"
NOTIFY="$YI_HACK_PREFIX/script/telegram_notify.sh"
STATE=/tmp/telegram_motion_last

get_conf() { sed -n "s/^$1=//p" "$SYS_CONF" 2>/dev/null | tail -1; }

while :; do
    if [ "$(get_conf TELEGRAM_ENABLED)" != "yes" ] || [ "$(get_conf TELEGRAM_MOTION)" != "yes" ]; then
        sleep 30
        continue
    fi
    DIR=$(get_conf TELEGRAM_MOTION_DIR)
    [ -z "$DIR" ] && DIR="$YI_HACK_PREFIX/motion_files"
    THROTTLE=$(get_conf TELEGRAM_THROTTLE); [ -z "$THROTTLE" ] && THROTTLE=60
    LAST=$(cat "$STATE" 2>/dev/null || echo 0)
    NOW=$(date +%s)
    [ $((NOW - LAST)) -ge "$THROTTLE" ] && [ -d "$DIR" ] && {
        newest=$(ls -t "$DIR"/*.jpg 2>/dev/null | sed -n '1p')
        if [ -n "$newest" ]; then
            mtime=$(stat -c %Y "$newest" 2>/dev/null || stat -f %m "$newest" 2>/dev/null)
            if [ -n "$mtime" ] && [ "$mtime" -gt "$LAST" ]; then
                $NOTIFY photo "$newest" "Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
                date +%s > "$STATE"
            fi
        fi
    }
    sleep 10
done

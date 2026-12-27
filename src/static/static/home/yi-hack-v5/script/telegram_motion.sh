#!/bin/sh
# telegram_motion.sh - send a photo to Telegram on motion (#165)
#
# Motion is detected from new recording segments under
# /tmp/sd/record/<date-hour>/, which the stock firmware creates
# only on motion. On a new segment, a snapshot is taken with
# hwsnap and sent via telegram_notify.sh, throttled by
# TELEGRAM_THROTTLE seconds. If TELEGRAM_MOTION_DIR is set and
# holds .jpg files, the newest one is sent instead.
# Started by system.sh when TELEGRAM_ENABLED=yes and TELEGRAM_MOTION=yes.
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
    THROTTLE=$(get_conf TELEGRAM_THROTTLE); [ -z "$THROTTLE" ] && THROTTLE=60
    LAST=$(cat "$STATE" 2>/dev/null || echo 0)
    NOW=$(date +%s)
    if [ $((NOW - LAST)) -ge "$THROTTLE" ]; then
        DIR=$(get_conf TELEGRAM_MOTION_DIR)
        SENT=no
        if [ -n "$DIR" ] && [ -d "$DIR" ]; then
            newest=$(ls -t "$DIR"/*.jpg 2>/dev/null | sed -n '1p')
            if [ -n "$newest" ]; then
                mtime=$(stat -c %Y "$newest" 2>/dev/null || stat -f %m "$newest" 2>/dev/null)
                if [ -n "$mtime" ] && [ "$mtime" -gt "$LAST" ]; then
                    $NOTIFY photo "$newest" "Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')" && SENT=yes
                fi
            fi
        fi
        if [ "$SENT" != "yes" ] && [ -d /tmp/sd/record ]; then
            # Newest recording segment across all hour directories.
            newest=$(ls -t /tmp/sd/record/*/*.mp4 2>/dev/null | sed -n '1p')
            if [ -n "$newest" ]; then
                mtime=$(stat -c %Y "$newest" 2>/dev/null || stat -f %m "$newest" 2>/dev/null)
                if [ -n "$mtime" ] && [ "$mtime" -gt "$LAST" ]; then
                    snap=$(mktemp /tmp/telegram_motion.XXXXXX.jpg 2>/dev/null || echo /tmp/telegram_motion.jpg)
                    # Grab directly with hwsnap (binary-safe). The JPEG
                    # channel is 2 on non-1080p models, 3 on 1080p.
                    case "$(cat /home/app/.camver 2>/dev/null)" in
                        *_1080p) CHN=3 ;;
                        *)       CHN=2 ;;
                    esac
                    if [ -x "$YI_HACK_PREFIX/bin/hwsnap" ]; then
                        $YI_HACK_PREFIX/bin/hwsnap -c $CHN > "$snap" 2>/dev/null
                    else
                        $YI_HACK_PREFIX/www/cgi-bin/snapshot.sh res=low 2>/dev/null | awk '/^\r?$/{f=1; next} f{print}' > "$snap"
                    fi
                    if [ -s "$snap" ]; then
                        $NOTIFY photo "$snap" "Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
                    fi
                    rm -f "$snap"
                fi
            fi
        fi
        date +%s > "$STATE"
    fi
    sleep 10
done

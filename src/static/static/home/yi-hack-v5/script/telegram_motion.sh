#!/bin/sh
# telegram_motion.sh - send a photo to Telegram on motion (#165)
#
# Motion is detected from the stock ONVIF motion_alarm file
# (/tmp/onvif_notify_server/motion_alarm), whose mtime updates when
# rmm reports motion. On a new alarm, a snapshot is taken with the
# existing snapshot.sh and sent via telegram_notify.sh, throttled by
# TELEGRAM_THROTTLE seconds. If TELEGRAM_MOTION_DIR is set and holds
# .jpg files, the newest one is sent instead of taking a snapshot.
# Started by system.sh when TELEGRAM_ENABLED=yes and TELEGRAM_MOTION=yes.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
SYS_CONF="$YI_HACK_PREFIX/etc/system.conf"
NOTIFY="$YI_HACK_PREFIX/script/telegram_notify.sh"
ALARM=/tmp/onvif_notify_server/motion_alarm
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
    if [ $((NOW - LAST)) -ge "$THROTTLE" ] && [ -f "$ALARM" ]; then
        MTIME=$(stat -c %Y "$ALARM" 2>/dev/null || stat -f %m "$ALARM" 2>/dev/null)
        if [ -n "$MTIME" ] && [ "$MTIME" -gt "$LAST" ]; then
            DIR=$(get_conf TELEGRAM_MOTION_DIR)
            SENT=no
            if [ -n "$DIR" ] && [ -d "$DIR" ]; then
                newest=$(ls -t "$DIR"/*.jpg 2>/dev/null | sed -n '1p')
                if [ -n "$newest" ]; then
                    $NOTIFY photo "$newest" "Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')" && SENT=yes
                fi
            fi
            if [ "$SENT" != "yes" ]; then
                snap=$(mktemp /tmp/telegram_motion.XXXXXX.jpg 2>/dev/null || echo /tmp/telegram_motion.jpg)
                # Grab directly with hwsnap (binary-safe). The JPEG
                # channel is 2 on non-1080p models, 3 on 1080p models.
                case "$(cat /home/app/.camver 2>/dev/null)" in
                    *_1080p) CHN=3 ;;
                    *)       CHN=2 ;;
                esac
                if [ -x "$YI_HACK_PREFIX/bin/hwsnap" ]; then
                    $YI_HACK_PREFIX/bin/hwsnap -c $CHN > "$snap" 2>/dev/null
                else
                    # Fallback: snapshot.sh is a CGI and prints HTTP
                    # headers before the JPEG body.
                    $YI_HACK_PREFIX/www/cgi-bin/snapshot.sh res=low 2>/dev/null | awk '/^\r?$/{f=1; next} f{print}' > "$snap"
                fi
                if [ -s "$snap" ]; then
                    $NOTIFY photo "$snap" "Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
                fi
                rm -f "$snap"
            fi
            date +%s > "$STATE"
        fi
    fi
    sleep 10
done

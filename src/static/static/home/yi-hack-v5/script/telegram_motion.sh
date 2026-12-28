#!/bin/sh
# telegram_motion.sh - send a photo to Telegram on motion (#165)
#
# Motion is detected from new recording segments under
# /tmp/sd/record/<date-hour>/, which the stock firmware creates
# only on motion. On a new segment a snapshot is taken and sent
# via telegram_notify.sh, at most one every TELEGRAM_THROTTLE
# seconds. If TELEGRAM_MOTION_DIR is set and holds .jpg files,
# the newest one is sent instead.
# Started by system.sh when TELEGRAM_ENABLED=yes and TELEGRAM_MOTION=yes.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
SYS_CONF="$YI_HACK_PREFIX/etc/system.conf"
NOTIFY="$YI_HACK_PREFIX/script/telegram_notify.sh"

get_conf() { sed -n "s/^$1=//p" "$SYS_CONF" 2>/dev/null | tail -1; }

# Newest picture or segment. Only the last two hour directories are listed:
# a glob over the whole card can exceed the argument limit, and would also
# match other mp4 files stored under record/.
newest()
{
    DIR=$(get_conf TELEGRAM_MOTION_DIR)
    if [ -n "$DIR" ]; then
        jpg=$(ls -t "$DIR" 2>/dev/null | grep '\.jpg$' | sed -n '1p')
        [ -n "$jpg" ] && { echo "$DIR/$jpg"; return; }
    fi
    for d in $(ls /tmp/sd/record 2>/dev/null | grep 'H$' | tail -n 2); do
        ls /tmp/sd/record/$d/*.mp4 2>/dev/null
    done | tail -n 1
}

uptime_s() { read -r up _ < /proc/uptime; echo "${up%%.*}"; }

# What is already on the card at boot is not motion
SEEN=$(newest)
SENT_AT=""

while :; do
    sleep 10
    if [ "$(get_conf TELEGRAM_ENABLED)" != "yes" ] || [ "$(get_conf TELEGRAM_MOTION)" != "yes" ]; then
        sleep 20
        continue
    fi
    NEW=$(newest)
    [ -n "$NEW" ] && [ "$NEW" != "$SEEN" ] || continue
    SEEN=$NEW
    THROTTLE=$(get_conf TELEGRAM_THROTTLE); [ -z "$THROTTLE" ] && THROTTLE=60
    NOW=$(uptime_s)
    [ -n "$SENT_AT" ] && [ $((NOW - SENT_AT)) -lt "$THROTTLE" ] && continue
    CAPTION="Motion on $(hostname) at $(date '+%Y-%m-%d %H:%M:%S')"
    case "$NEW" in
        *.jpg) $NOTIFY photo "$NEW" "$CAPTION" ;;
        *)     $NOTIFY snapshot "$CAPTION" ;;
    esac && SENT_AT=$NOW
done

#!/bin/sh

# 0.4.5
#
# Save Web UI configuration (system.conf / camera.conf / mqttv4.conf).
#
# The previous version ran several sed forks per key plus a sed -i
# temp-file write to the SD card for every key (~0.8 s per key, ~40 s
# for a full 50-key Configurations save), so the browser gave up
# before the script finished. This version builds one KEY<TAB>VALUE
# list and rewrites the config file in a single awk pass, then one
# rename. Keys missing from the file are appended instead of silently
# dropped.

YI_HACK_PREFIX="/tmp/sd/yi-hack-v5"

validateDT()
{
    for x in 1 2 3 4 5 6 10 15 20 30 60 120 180 240 360 1440; do
        if [ "$x" == "$1" ]; then
            return 0
        fi
    done
    if [ "${1:0:5}" == "1440+" ]; then
        OFF="${1:5:10}"
        if [ ! -z $OFF ]; then
            case $OFF in
                ''|*[!0-9]* )
                    OFF_OK=0;;
                * )
                    OFF_OK=1;;
            esac
            if [ "$OFF_OK" == "1" ] && [ $OFF -le 1440 ]; then
                return 0
            fi
        fi
    fi

    return 1
}

get_conf_type()
{
    CONF="$(echo $QUERY_STRING | cut -d'=' -f1)"
    VAL="$(echo $QUERY_STRING | cut -d'=' -f2)"
    if [ $CONF == "conf" ] ; then
        echo $VAL
    fi
}

. $YI_HACK_PREFIX/www/cgi-bin/validate.sh

if ! $(validateQueryString $QUERY_STRING); then
    printf "Content-type: application/json\r\n\r\n"
    printf "{\n"
    printf "\"%s\":\"%s\"\n" "error" "true"
    printf "}"
    exit
fi

CONF_TYPE="$(get_conf_type)"
CONF_FILE=""

if [ "$CONF_TYPE" == "mqtt" ] ; then
    CONF_FILE="$YI_HACK_PREFIX/etc/mqttv4.conf"
else
    CONF_FILE="$YI_HACK_PREFIX/etc/$CONF_TYPE.conf"
fi

read -r POST_DATA
# Validate json
VALID=$(echo "$POST_DATA" | jq -e . >/dev/null 2>&1; echo $?)
if [ "$VALID" != "0" ]; then
    printf "Content-type: application/json\r\n\r\n"
    printf "{\n"
    printf "\"%s\":\"%s\"\n" "error" "true"
    printf "}"
    exit
fi

# Special cases that mutate live state or the whole file, handled before
# the generic pass. Their keys are dropped from the pairs list below.
HOSTNAME_VAL=$(echo "$POST_DATA" | jq -r '.HOSTNAME // empty')
if echo "$POST_DATA" | jq -e 'has("HOSTNAME")' >/dev/null 2>&1; then
    if [ -z "$HOSTNAME_VAL" ]; then
        MAC=$(cat /sys/class/net/wlan0/address|cut -d ':' -f 5,6|sed 's/://g')
        if [ "$MAC" != "" ]; then
            hostname yi-$MAC
        else
            hostname yi-hack-v5
        fi
        hostname > $YI_HACK_PREFIX/etc/hostname
    else
        hostname "$HOSTNAME_VAL"
        echo "$HOSTNAME_VAL" > $YI_HACK_PREFIX/etc/hostname
    fi
fi

PROXYCHAINS_VAL=$(echo "$POST_DATA" | jq -r '.PROXYCHAINS_SERVERS // empty')
if [ -n "$PROXYCHAINS_VAL" ] && [ "$PROXYCHAINS_VAL" != "null" ]; then
    PROXYCHAINS_VAL=$(echo "$PROXYCHAINS_VAL" | sed 's/^"//g' | sed 's/"$//g' | sed 's/;/\n/g')
    cat $CONF_FILE.template > $CONF_FILE
    echo -e $PROXYCHAINS_VAL >> $CONF_FILE
fi

# One KEY<TAB>VALUE line per key. Newlines and tabs inside values are
# escaped to \n / \t literals so the pairs file stays line-based.
PAIRS=/tmp/set_configs.$$.pairs
echo "$POST_DATA" | jq -r '. | to_entries[] | select(.key != "HOSTNAME" and .key != "PROXYCHAINS_SERVERS") | "\(.key)\t\(.value | gsub("\n"; "\\n") | gsub("\t"; "\\t"))"' > "$PAIRS"

# MOTION_IMAGE_DELAY (mqttv4.conf) keeps its validation: numeric, <= 5.0,
# comma decimal separator accepted.
MID_VAL=$(awk 'BEGIN{FS="\t"} $1 == "MOTION_IMAGE_DELAY" {print $2; exit}' "$PAIRS")
if [ -n "$MID_VAL" ]; then
    MID_OK=$(awk -v v="$MID_VAL" 'BEGIN{ gsub(/,/, ".", v); if (v+0 == v && v <= 5.0) print "ok" }')
    if [ "$MID_OK" != "ok" ]; then
        grep -v '^MOTION_IMAGE_DELAY' "$PAIRS" > "$PAIRS.tmp" || true
        mv "$PAIRS.tmp" "$PAIRS"
    else
        MID_NORM=$(echo "$MID_VAL" | sed 's/,/./g')
        sed -i "s/^MOTION_IMAGE_DELAY\t.*\$/MOTION_IMAGE_DELAY\t$MID_NORM/" "$PAIRS"
    fi
fi

# TIMELAPSE_DT keeps its validation: drop the key if the value is bogus.
DT_VAL=$(awk 'BEGIN{FS="\t"} $1 == "TIMELAPSE_DT" {print $2; exit}' "$PAIRS")
if [ -n "$DT_VAL" ] && ! validateDT "$DT_VAL"; then
    grep -v '^TIMELAPSE_DT' "$PAIRS" > "$PAIRS.tmp" || true
        mv "$PAIRS.tmp" "$PAIRS"
fi

TMPF="$CONF_FILE.tmp.$$"
awk 'BEGIN{FS="\t"}
    function unesc(s,    out, i, c) {
        out = ""; i = 1
        while (i <= length(s)) {
            c = substr(s, i, 1)
            if (c == "\\" && i < length(s)) {
                if (substr(s, i+1, 1) == "n") { out = out "\n"; i += 2; continue }
                if (substr(s, i+1, 1) == "t") { out = out "\t"; i += 2; continue }
            }
            out = out c; i++
        }
        return out
    }
    NR == FNR { val[$1] = unesc($2); order[++n] = $1; next }
    {
        line = $0
        if (match(line, /^[^#=]+=/)) {
            k = substr(line, 1, RSTART + RLENGTH - 2)
            gsub(/ /, "", k)
            if (k in seen) next
            seen[k] = 1
            if (k in val) {
                print k "=" val[k]
                done[k] = 1
                next
            }
        }
        print line
    }
    END {
        for (i = 1; i <= n; i++)
            if (!(order[i] in done))
                print order[i] "=" val[order[i]]
    }' "$PAIRS" "$CONF_FILE" > "$TMPF"
if [ $? -ne 0 ] || [ ! -s "$TMPF" ]; then
    rm -f "$PAIRS" "$TMPF"
    printf "Content-type: application/json\r\n\r\n"
    printf "{\n"
    printf "\"%s\":\"%s\"\n" "error" "true"
    printf "}"
    exit
fi

# TIMEZONE also lives in /etc/TZ
TZ_VAL=$(awk 'BEGIN{FS="\t"} $1 == "TIMEZONE" {print $2; exit}' "$PAIRS")
if [ -n "$TZ_VAL" ]; then
    echo "$TZ_VAL" > /etc/TZ
fi

rm -f "$PAIRS"
mv "$TMPF" "$CONF_FILE"

printf "Content-type: application/json\r\n\r\n"
printf "{\n"
printf "\"%s\":\"%s\"\n" "error" "false"
printf "}"

#!/bin/sh

# 0.4.5
#
# Snapshot CGI - three capture modes, selected by the SNAPSHOT config key
# (camera.conf):
#   SNAPSHOT=yes  (default) : legacy software capture (imggrabber: H.264
#                             decode + re-encode, ~22s at 1080p)
#   SNAPSHOT=no             : disabled
#   SNAPSHOT=hw             : hardware capture (hwsnap: grabs the JPEG
#                             straight from the chip's VENC encoder,
#                             ~50-150ms)
#
# A timestamp watermark (watermark=yes) is burned into the frame by hwsnap
# itself via an RGN overlay in hw mode, and by imggrabber (-w flag) in
# legacy mode, as before.
#
# Query parsing and config reads use shell builtins only (no per-request
# forks), so the hardware path stays in the sub-200ms range.

YI_HACK_PREFIX="/tmp/sd/yi-hack-v5"
CONF_FILE="$YI_HACK_PREFIX/etc/camera.conf"

validateFile()
{
    case $1 in
        *[\'!\"@\#\$%\&^*\(\),:\;]* )
            echo "invalid" ;;
        *)
            echo $1 ;;
    esac
}

# ---------------------------------------------------------------------------
# Config: one pass over camera.conf (SWITCH_ON), then system.conf for the
# SNAPSHOT keys - that is where check_conf.sh and the Web UI keep them.
# ---------------------------------------------------------------------------
SWITCH_ON="yes"
SNAPSHOT="yes"
SNAPSHOT_LOW="no"

if [ -r "$CONF_FILE" ]; then
    while IFS='=' read -r key val; do
        case $key in
            SWITCH_ON) SWITCH_ON=$val ;;
        esac
    done < "$CONF_FILE"
fi

# SNAPSHOT / SNAPSHOT_LOW live in system.conf (check_conf.sh PARMS1 and
# the Web UI Configurations page). They used to be read from
# camera.conf too, but a stale copy there silently overrode the
# authoritative value - system.conf only now.
SYS_CONF_FILE="$YI_HACK_PREFIX/etc/system.conf"
if [ -r "$SYS_CONF_FILE" ]; then
    while IFS='=' read -r key val; do
        case $key in
            SNAPSHOT) SNAPSHOT=$val ;;
            SNAPSHOT_LOW) SNAPSHOT_LOW=$val ;;
        esac
    done < "$SYS_CONF_FILE"
fi

# ---------------------------------------------------------------------------
# Query string: builtins only.
# ---------------------------------------------------------------------------
BASE64="no"
RES="high"
WATERMARK="no"
OUTPUT_FILE="none"

QS=$QUERY_STRING
while [ -n "$QS" ]; do
    P="${QS%%&*}"
    case $QS in
        *"&"*) QS="${QS#*&}" ;;
        *)     QS="" ;;
    esac
    K="${P%%=*}"
    V="${P#*=}"
    case $K in
        res) RES=$V ;;
        watermark) WATERMARK=$V ;;
        base64) BASE64=$V ;;
        file) OUTPUT_FILE=$V ;;
    esac
done

MODEL_SUFFIX=$(cat /home/app/.camver)

# ---------------------------------------------------------------------------
# Snapshot disabled?
# ---------------------------------------------------------------------------
if [ "$SWITCH_ON" = "no" ] || [ "$SNAPSHOT" = "no" ]; then
    printf "Status: 503 Service Unavailable\r\n"
    printf "Content-type: application/json\r\n\r\n"
    printf "{\n"
    printf "\"%s\":\"%s\"\n" "error" "true"
    printf "}"
    exit 0
fi

# ---------------------------------------------------------------------------
# Output file handling (event snapshots stored on /tmp/sd/record)
# ---------------------------------------------------------------------------
REDIRECT=""
if [ "$OUTPUT_FILE" != "none" ]; then
    OUTPUT_FILE=$(validateFile "$OUTPUT_FILE")
    if [ "$OUTPUT_FILE" != "invalid" ]; then
        OUTPUT_DIR=$(cd "$(dirname "/tmp/sd/record/$OUTPUT_FILE")"; pwd)
        OUTPUT_DIR=$(echo "$OUTPUT_DIR" | cut -c1-14)
        if [ "$OUTPUT_DIR" = "/tmp/sd/record" ]; then
            REDIRECT="yes"
        fi
    fi
fi

if [ "$SNAPSHOT" = "hw" ]; then
    # -----------------------------------------------------------------------
    # Hardware path: ask the chip's VENC for a ready-made JPEG.
    # Channel layout is model dependent (see CHN/ALT below). The channel
    # is shared with rmm (cloud/app snapshots); a concurrent request can
    # steal the frame, so retry once.
    # -----------------------------------------------------------------------
    # With WATERMARK=yes the timestamp is burned into the frame by hwsnap
    # itself (RGN overlay, -s) - no separate watermark binary is needed.
    HW_FLAGS=""
    if [ "$WATERMARK" = "yes" ]; then
        HW_FLAGS="-s"
    fi

    # Channel layout is model dependent: yi_home_1080p configures chn 2
    # (1920x1080) and chn 3 (320x192), but yi_dome only configures chn 2
    # (320x192) - chn 3 is not initialised there. Fall back to the other
    # channel when the requested one fails, so low-res requests still
    # return the only frame the chip exposes.
    if [ "$RES" = "low" ] || [ "$SNAPSHOT_LOW" = "yes" ]; then
        CHN=3
        ALT=2
    else
        CHN=2
        ALT=3
    fi

    # Binary lives with the rest of the hack (SD card): install.hwsnap
    # puts it in bin/, fall back to the prefix top level, then PATH.
    HW="$YI_HACK_PREFIX/bin/hwsnap"
    [ -x "$HW" ] || HW="$YI_HACK_PREFIX/hwsnap"
    [ -x "$HW" ] || HW="/home/yi-hack-v5/hwsnap"
    [ -x "$HW" ] || HW=hwsnap

    grab()
    {
        "$HW" $HW_FLAGS -c "$CHN" 2>/dev/null && return 0
        "$HW" $HW_FLAGS -c "$ALT" 2>/dev/null && return 0
        "$HW" $HW_FLAGS -c "$CHN" 2>/dev/null
    }

    if [ "$REDIRECT" = "yes" ]; then
        TMPF=/tmp/.hwsnap.$$
        OK="false"
        if grab > "$TMPF" 2>/dev/null; then
            # Timestamp is already burned in when HW_FLAGS=-s; only use the
            # software watermark pass when hwsnap was run without -s.
            if [ "$WATERMARK" = "yes" ] && [ -z "$HW_FLAGS" ]; then
                if watermark -i "$TMPF" -o "$TMPF.wm" 2>/dev/null; then
                    mv "$TMPF.wm" "$TMPF"
                else
                    OK="true"
                fi
            fi
            if [ "$OK" = "false" ] && [ "$BASE64" = "yes" ]; then
                base64 "$TMPF" > "$TMPF.b64" && mv "$TMPF.b64" "$TMPF" || OK="true"
            fi
            [ "$OK" = "false" ] && cat "$TMPF" > "/tmp/sd/record/$OUTPUT_FILE"
        else
            OK="true"
        fi
        rm -f "$TMPF" "$TMPF.wm" "$TMPF.b64"
        printf "Content-type: application/json\r\n\r\n"
        printf "{\n"
        printf "\"%s\":\"%s\"\n" "error" "$OK"
        printf "}"
    elif [ "$WATERMARK" = "yes" ] && [ "$BASE64" = "yes" ] && [ -z "$HW_FLAGS" ]; then
        printf "Content-type: image/jpeg;base64\r\n\r\n"
        grab | watermark | base64
    elif [ "$WATERMARK" = "yes" ] && [ -z "$HW_FLAGS" ]; then
        printf "Content-type: image/jpeg\r\n\r\n"
        grab | watermark
    elif [ "$BASE64" = "yes" ]; then
        printf "Content-type: image/jpeg;base64\r\n\r\n"
        grab | base64
    else
        printf "Content-type: image/jpeg\r\n\r\n"
        grab
    fi
else
    # -----------------------------------------------------------------------
    # Legacy path: software capture (imggrabber), unchanged behaviour.
    # -----------------------------------------------------------------------
    if [ "$RES" = "low" ]; then
        RES_FLAG="-r low"
    else
        RES_FLAG="-r high"
    fi

    if [ "$WATERMARK" = "yes" ]; then
        WM_FLAG="-w"
    else
        WM_FLAG=""
    fi

    # Capture to a temp file first: only emit the header once the grab has
    # succeeded. The old code printed the header before imggrabber ran, so
    # a failed grab returned 200 with an empty body (#520).
    TMPF=/tmp/.imggrabber.$$
    if ! imggrabber -m $MODEL_SUFFIX $RES_FLAG $WM_FLAG > "$TMPF" 2>/dev/null; then
        rm -f "$TMPF"
        printf "Status: 503 Service Unavailable\r\n"
        printf "Content-type: application/json\r\n\r\n"
        printf "{\n"
        printf "\"%s\":\"%s\"\n" "error" "true"
        printf "}"
        exit 0
    fi
    if [ ! -s "$TMPF" ]; then
        rm -f "$TMPF"
        printf "Status: 503 Service Unavailable\r\n"
        printf "Content-type: application/json\r\n\r\n"
        printf "{\n"
        printf "\"%s\":\"%s\"\n" "error" "true"
        printf "}"
        exit 0
    fi

    if [ "$REDIRECT" = "yes" ]; then
        if [ "$BASE64" = "yes" ]; then
            base64 "$TMPF" > "/tmp/sd/record/$OUTPUT_FILE"
        else
            cat "$TMPF" > "/tmp/sd/record/$OUTPUT_FILE"
        fi
        rm -f "$TMPF"
        printf "Content-type: application/json\r\n\r\n"
        printf "{\n"
        printf "\"%s\":\"%s\"\n" "error" "false"
        printf "}"
    elif [ "$BASE64" = "yes" ]; then
        printf "Content-type: image/jpeg;base64\r\n\r\n"
        base64 "$TMPF"
        rm -f "$TMPF"
    else
        printf "Content-type: image/jpeg\r\n\r\n"
        cat "$TMPF"
        rm -f "$TMPF"
    fi
fi

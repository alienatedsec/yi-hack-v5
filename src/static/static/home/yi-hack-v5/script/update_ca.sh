#!/bin/sh
# update_ca.sh - refresh the CA bundle used by Telegram HTTPS calls (#165)
#
# Downloads the current Mozilla bundle from curl.se, sanity-checks it
# (must contain at least 100 certificates), and atomically replaces
# $YI_HACK_PREFIX/etc/ca-certificates.crt. The download itself uses
# -k because the old bundle is what is being replaced (bootstrap only);
# the new bundle is validated structurally before it goes live, and
# Telegram sends use --cacert with the new bundle afterwards.
#
# Run on the camera after a reboot is not needed: telegram_notify.sh
# and telegram_bot.sh read the file per request. Re-run
# telegram_notify.sh test afterwards to confirm.
YI_HACK_PREFIX=${YI_HACK_PREFIX:-/tmp/sd/yi-hack-v5}
DEST="$YI_HACK_PREFIX/etc/ca-certificates.crt"
export LD_LIBRARY_PATH="$YI_HACK_PREFIX/lib:/home/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

TMP="$DEST.new.$$"
if ! curl -ks --max-time 60 -o "$TMP" https://curl.se/ca/cacert.pem; then
    echo "update_ca: download failed" >&2
    rm -f "$TMP"
    exit 1
fi

COUNT=$(grep -c 'BEGIN CERTIFICATE' "$TMP" 2>/dev/null)
if [ -z "$COUNT" ] || [ "$COUNT" -lt 100 ]; then
    echo "update_ca: bundle looks invalid ($COUNT certificates)" >&2
    rm -f "$TMP"
    exit 1
fi

mv "$TMP" "$DEST"
echo "update_ca: installed $COUNT certificates in $DEST"

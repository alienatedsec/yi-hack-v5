#!/bin/sh

# Refresh the CA bundle used by Telegram HTTPS calls.

printf "Content-type: application/json\r\n\r\n"

if /tmp/sd/yi-hack-v5/script/update_ca.sh >/dev/null 2>&1; then
    printf "{\n"
    printf "\"%s\": \"%s\"\n" "error" "false"
    printf "}\n"
else
    printf "{\n"
    printf "\"%s\": \"%s\"\n" "error" "true"
    printf "}\n"
fi

#!/bin/sh

# Send a Telegram test message using the saved configuration.
# The bot and motion daemons only start at boot (system.sh), so a
# test is only meaningful after the settings are saved and the
# camera has restarted.

printf "Content-type: application/json\r\n\r\n"

if /tmp/sd/yi-hack-v5/script/telegram_notify.sh test >/dev/null 2>&1; then
    printf "{\n"
    printf "\"%s\": \"%s\"\n" "error" "false"
    printf "}\n"
else
    printf "{\n"
    printf "\"%s\": \"%s\"\n" "error" "true"
    printf "}\n"
fi

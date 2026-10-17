#!/usr/bin/env bash
# homelab-notify.sh - send a message to Telegram
#
# Usage:
#   homelab-notify "some text"        plain message
#   homelab-notify --unit <unit>      failure report with the unit's last log lines
#                                     (used by homelab-notify@.service via OnFailure=)
#
# Install : sudo install -m 700 homelab-notify.sh /usr/local/sbin/homelab-notify
# Config  : /etc/homelab/telegram.env (bot token + chat id, mode 600, NOT in git)

set -euo pipefail

ENV_FILE=/etc/homelab/telegram.env

# shellcheck source=/dev/null
source "$ENV_FILE"

host=$(hostname -s)

if [ "${1:-}" = "--unit" ]; then
  if [ -z "${2:-}" ]; then
    echo "usage: $0 --unit <unit-name>" >&2
    exit 2
  fi
  unit=$2
  # Telegram messages are limited to 4096 characters; keep the tail of the log.
  logs=$(journalctl -u "$unit" -n 20 --no-pager -o cat 2>&1 | tail -c 3000)
  text="[FAIL] ${host}: ${unit} failed

${logs}"
else
  if [ $# -eq 0 ]; then
    echo "usage: $0 \"message\"  |  $0 --unit <unit-name>" >&2
    exit 2
  fi
  text="[INFO] ${host}: $*"
fi

# The bot token is part of the URL. Passing the URL through a curl config read
# from stdin (-K -) keeps the token out of the process list (ps).
printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TELEGRAM_BOT_TOKEN" \
  | curl --silent --show-error --fail --max-time 20 \
      --config - \
      --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
      --data-urlencode "text=${text}" \
      --output /dev/null

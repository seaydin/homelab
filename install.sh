#!/usr/bin/env bash
# install.sh - install the files in this repository onto the server
#
# Usage   : sudo ./install.sh
# Re-run  : safe to run again after every change; files are overwritten
#           with the version in the repository.
# Secrets : NOT in git. The script only checks that they exist:
#             /root/restic-password        restic repository password
#             /etc/homelab/telegram.env    Telegram bot token and chat id

set -euo pipefail

# Must run as root: it writes to /etc and /usr/local/sbin.
if [ "$(id -u)" -ne 0 ]; then
  echo "run as root: sudo $0" >&2
  exit 1
fi

# Go to the folder this script is in (the repository root), so the relative
# paths below (restic/..., notify/...) work no matter where it is called from.
cd "$(dirname "$0")"

echo "== restic backup"
install -d -m 700 /etc/restic
install -m 600 restic/env                    /etc/restic/env
install -m 600 restic/excludes               /etc/restic/excludes.txt
install -m 700 restic/homelab-backup.sh      /usr/local/sbin/homelab-backup
install -m 644 restic/homelab-backup.service /etc/systemd/system/homelab-backup.service
install -m 644 restic/homelab-backup.timer   /etc/systemd/system/homelab-backup.timer

echo "== Telegram notifications"
install -d -m 700 /etc/homelab
install -m 700 notify/homelab-notify.sh      /usr/local/sbin/homelab-notify
install -m 644 notify/homelab-notify@.service /etc/systemd/system/homelab-notify@.service

echo "== systemd reload and timer"
systemctl daemon-reload
systemctl enable --now homelab-backup.timer

echo "== secrets (must exist on the server, never in git)"
missing=0
for f in /root/restic-password /etc/homelab/telegram.env; do
  if [ -f "$f" ]; then
    echo "ok       $f"
  else
    echo "MISSING  $f"
    missing=1
  fi
done

if [ "$missing" -ne 0 ]; then
  echo "Some secrets are missing; see the comments at the top of this script." >&2
  exit 1
fi
echo "Done."

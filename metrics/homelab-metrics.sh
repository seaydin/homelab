#!/usr/bin/env bash
# homelab-metrics - write host health metrics for node_exporter's textfile collector
#
# Usage   : homelab-metrics           periodic checks (homelab-metrics.timer, every 5 minutes)
#           homelab-metrics backup    record a successful backup
#                                     (ExecStartPost of homelab-backup.service)
# Output  : /var/lib/node_exporter/textfile/homelab.prom and homelab_backup.prom
# Install : Ansible copies this file to /usr/local/sbin/homelab-metrics

set -euo pipefail

DIR=/var/lib/node_exporter/textfile
BACKUP_UUID=efcaeb99-f057-4b0c-9d38-c0c593104085
BACKUP_MOUNT=/mnt/backup_ssd

# Write stdin to $DIR/<name> through a temporary file, so node_exporter
# never reads a half-written file.
write_prom() {
  local tmp
  tmp=$(mktemp "$DIR/.$1.XXXXXX")
  cat > "$tmp"
  chmod 644 "$tmp"
  mv "$tmp" "$DIR/$1"
}

# Print 1 if smartctl reports the disk as healthy, 0 otherwise.
# Usage: smart_healthy <disk> [extra smartctl options]
smart_healthy() {
  local disk=$1 out
  shift
  out=$(smartctl -H "$@" "$disk" 2>/dev/null || true)
  if grep -qE 'PASSED|: OK' <<< "$out"; then
    echo 1
  else
    echo 0
  fi
}

# --- Called after a successful backup ---
if [ "${1:-}" = "backup" ]; then
  used=$(df --output=pcent "$BACKUP_MOUNT" 2>/dev/null | tail -n 1 | tr -dc '0-9' || true)
  {
    echo "# HELP homelab_backup_last_success_timestamp_seconds When the last backup finished successfully."
    echo "# TYPE homelab_backup_last_success_timestamp_seconds gauge"
    echo "homelab_backup_last_success_timestamp_seconds $(date +%s)"
    if [ -n "$used" ]; then
      echo "# HELP homelab_backup_disk_used_percent Backup disk usage after the last backup."
      echo "# TYPE homelab_backup_disk_used_percent gauge"
      echo "homelab_backup_disk_used_percent $used"
    fi
  } | write_prom homelab_backup.prom
  exit 0
fi

# --- Periodic checks ---

# 1. Reboot needed: is a newer kernel installed than the one running?
running=$(uname -r)
newest=$(find /boot -maxdepth 1 -name 'vmlinuz-*' -printf '%f\n' | sed 's/^vmlinuz-//' | sort -V | tail -n 1)
reboot_required=0
if [ -n "$newest" ] && [ "$newest" != "$running" ]; then
  reboot_required=1
fi

# 2. Backup disk connected? Found by UUID, so it works whatever sdX name it gets.
backup_part=$(readlink -f "/dev/disk/by-uuid/$BACKUP_UUID" || true)
backup_present=0
backup_disk=""
if [ -b "$backup_part" ]; then
  backup_present=1
  backup_disk=/dev/$(lsblk -no pkname "$backup_part")
fi

# 3. USB disconnects since boot (the backup disk's enclosure is known to drop).
usb_disconnects=$(journalctl -k -b --no-pager -o cat | grep -c 'USB disconnect' || true)

# 4. SMART health of the root disk.
root_disk=/dev/$(lsblk -no pkname "$(findmnt -no SOURCE /)")
root_smart=$(smart_healthy "$root_disk")

{
  echo "# HELP homelab_reboot_required 1 if a newer kernel is installed than the one running."
  echo "# TYPE homelab_reboot_required gauge"
  echo "homelab_reboot_required $reboot_required"
  echo "# HELP homelab_backup_disk_present 1 if the backup disk is connected."
  echo "# TYPE homelab_backup_disk_present gauge"
  echo "homelab_backup_disk_present $backup_present"
  echo "# HELP homelab_usb_disconnects_since_boot USB disconnect messages in the kernel log since boot."
  echo "# TYPE homelab_usb_disconnects_since_boot gauge"
  echo "homelab_usb_disconnects_since_boot $usb_disconnects"
  echo "# HELP homelab_smart_healthy 1 if smartctl reports the disk as healthy."
  echo "# TYPE homelab_smart_healthy gauge"
  echo "homelab_smart_healthy{disk=\"root\"} $root_smart"
  if [ -n "$backup_disk" ]; then
    # The USB enclosure's bridge chip needs -d sat for SMART.
    echo "homelab_smart_healthy{disk=\"backup\"} $(smart_healthy "$backup_disk" -d sat)"
  fi
} | write_prom homelab.prom

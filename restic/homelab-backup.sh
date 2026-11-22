#!/usr/bin/env bash
# backup.sh - nightly backup for the home server
#
#   1. Make sure the backup disk is mounted
#   2. Take consistent database dumps (services keep running)
#   3. Back up /home/seaydin, /var/backups/db and /etc with restic
#   4. Prune old snapshots according to the retention policy
#   5. Verify the repository on Sundays, and part of the data on the 1st
#   6. On Sundays, restore the dumps and compare them with the originals
#   7. Fail if the backup disk is more than 80% full
# Install : ansible-playbook site.yml -K (from the ansible directory)
# Config  : /etc/restic/env (repository path, password file path)
# Manual  : sudo homelab-backup

set -Eeuo pipefail   # stop on errors, forbid unset variables, catch failures inside pipes
umask 077            # files created by this script are readable by root only

ENV_FILE=/etc/restic/env
EXCLUDE_FILE=/etc/restic/excludes.txt
DUMP_DIR=/var/backups/db
BACKUP_MOUNT=/mnt/backup_ssd
BACKUP_PATHS=(/home/seaydin "$DUMP_DIR" /etc)
RESTORE_DIR=/tmp/homelab-restore-test

MAX_USAGE_PERCENT=80
ERRORS=0

log()   { echo "[$(date '+%F %T')] $*"; }
error() { log "ERROR: $*"; ERRORS=$((ERRORS + 1)); }

# --- Load config -------------------------------------------------------------
# shellcheck source=/dev/null
source "$ENV_FILE"
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RESTIC_CACHE_DIR

# --- 1. Is the backup disk mounted? -----------------------------------------
# With systemd automount, "mountpoint -q" is true even when the disk is missing
# (the autofs placeholder is mounted there). Listing the directory triggers the
# real mount; findmnt then checks that the ext4 disk itself is mounted.
ls "$BACKUP_MOUNT/" > /dev/null 2>&1 || true
if ! findmnt --types ext4 --mountpoint "$BACKUP_MOUNT" > /dev/null; then
  log "ERROR: $BACKUP_MOUNT is not mounted, no backup taken"
  exit 1
fi

# --- 2. Database dumps ------------------------------------------------------
# dump <name> <command...>
# Writes to a .tmp file first and only replaces the real file on success,
# so a failed dump never overwrites the last good one.
dump() {
  local name=$1; shift
  local target="$DUMP_DIR/$name.sql"
  log "dump: $name"
  if "$@" > "$target.tmp"; then
    mv "$target.tmp" "$target"
  else
    rm -f "$target.tmp"
    return 1
  fi
}

mkdir -p "$DUMP_DIR"

dump nextcloud docker exec nextcloud_db pg_dump -U nextcloud nextcloud \
  || error "nextcloud dump failed"

dump immich docker exec immich_postgres pg_dumpall --clean --if-exists -U postgres \
  || error "immich dump failed"

# The password comes from the container's own environment: thanks to the
# single quotes, $MYSQL_ROOT_PASSWORD is expanded inside the container, not here.
# shellcheck disable=SC2016
dump ghost docker exec ghost_db sh -c \
  'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump --single-transaction --no-tablespaces -uroot ghost' \
  || error "ghost dump failed"

# --- 3. restic backup -------------------------------------------------------
log "restic backup starting"
if restic backup "${BACKUP_PATHS[@]}" \
	--host srv01 \
     --exclude-file "$EXCLUDE_FILE" \
     --exclude-caches \
     --tag nightly \
     --quiet; then
  log "restic backup done"
else
  rc=$?
  if [ "$rc" -eq 3 ]; then
    # 3 = snapshot was created, but some files could not be read
    error "restic backup: some files could not be read (exit 3)"
  else
    log "ERROR: restic backup failed (exit $rc)"
    exit 1
  fi
fi

# --- 4. Retention -----------------------------------------------------------
log "pruning old snapshots"
restic forget --host srv01 --group-by host \
  --keep-daily 7 --keep-weekly 4 --keep-monthly 6 \
  --prune --quiet \
  || error "restic forget/prune failed"

# --- 5. Verification --------------------------------------------------------
# On the 1st only the monthly check runs, even on a Sunday:
# a data check also performs the full structure check.
if [ "$(date +%d)" = "01" ]; then
  log "monthly check: reading 5% of the data"
  restic check --read-data-subset=5% || error "restic check (data) failed"
elif [ "$(date +%u)" = "7" ]; then
  log "weekly check: repository structure"
  restic check || error "restic check failed"
fi

# --- 6. Restore test (Sundays) ----------------------------------------------
# Restore the dumps from the snapshot just taken and compare them with the
# originals. Only this script writes the dumps, so they must be identical.
if [ "$(date +%u)" = "7" ]; then
  log "restore test: dumps"
  rm -rf "$RESTORE_DIR"
  if restic restore latest --host srv01 --target "$RESTORE_DIR" --include "$DUMP_DIR" --quiet; then
    for f in "$DUMP_DIR"/*.sql; do
      diff -q "$f" "$RESTORE_DIR$f" || error "restore test: $f differs from the backup"
    done
  else
    error "restore test: restic restore failed"
  fi
  rm -rf "$RESTORE_DIR"
fi

# --- 7. Disk usage warning --------------------------------------------------
USAGE_PERCENT=$(df --output=pcent "$BACKUP_MOUNT" | tail -n 1 | tr -d ' %')
if [ "$USAGE_PERCENT" -gt "$MAX_USAGE_PERCENT" ]; then
  error "disk usage of $BACKUP_MOUNT is $USAGE_PERCENT%, more than max allowed $MAX_USAGE_PERCENT%"
fi

# --- Result -----------------------------------------------------------------
if [ "$ERRORS" -gt 0 ]; then
  log "FINISHED with $ERRORS error(s)"
  exit 1
fi
log "FINISHED successfully"

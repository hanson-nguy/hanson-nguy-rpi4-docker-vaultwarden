#!/usr/bin/env bash
# Back up Vaultwarden + Nginx Proxy Manager data and copy it to the RPi5.
# Run as root (the data dirs are root-owned):  sudo ./scripts/backup.sh
# Scheduled by the systemd timer: sudo ./scripts/install-backup-timer.sh
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BACKUP_DIR="${BACKUP_DIR:-$REPO_DIR/backups}"
KEEP_DAYS="${KEEP_DAYS:-14}"
# Remote target, e.g. rpi5-backup:.  (see scripts/backup.env.example)
REMOTE="${REMOTE:-}"
# Local user whose SSH key can reach the RPi5
SSH_USER="${SSH_USER:-hansonng}"

STAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="$BACKUP_DIR/rpi4-docker-$STAMP.tar.gz"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
# rsync below runs as $SSH_USER, so it must be able to read the folder
chown "$SSH_USER": "$BACKUP_DIR"

# Stop Vaultwarden briefly so the SQLite DB (+WAL) is consistent.
cd "$REPO_DIR/vaultwarden"
docker compose stop vaultwarden
trap 'cd "$REPO_DIR/vaultwarden" && docker compose start vaultwarden' EXIT

tar -C "$REPO_DIR" -czf "$ARCHIVE" \
  --exclude='vaultwarden/vw-data/icon_cache' \
  --exclude='nginx/data/npm_logs' \
  --exclude='nginx/data/npm_data/logs' \
  vaultwarden/vw-data vaultwarden/.env \
  nginx/data $( [ -f "$REPO_DIR/nginx/.env" ] && echo nginx/.env )

docker compose start vaultwarden
trap - EXIT

chmod 600 "$ARCHIVE"
chown "$SSH_USER": "$ARCHIVE"
echo "Created $ARCHIVE ($(du -h "$ARCHIVE" | cut -f1))"

# Local retention
find "$BACKUP_DIR" -name 'rpi4-docker-*.tar.gz' -mtime +"$KEEP_DAYS" -delete

# Off-device copy (mirrors local retention on the remote too)
if [ -n "$REMOTE" ]; then
  sudo -u "$SSH_USER" rsync -e "ssh -o BatchMode=yes -o ConnectTimeout=20" -a --delete --chmod=F600,D700 "$BACKUP_DIR"/ "$REMOTE"/
  echo "Synced to $REMOTE"
fi

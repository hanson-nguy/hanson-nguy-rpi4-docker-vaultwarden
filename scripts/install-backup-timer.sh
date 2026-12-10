#!/usr/bin/env bash
# Install the systemd timer that runs scripts/backup.sh daily.
# Usage: sudo ./scripts/install-backup-timer.sh
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
for unit in rpi4-docker-backup.service rpi4-docker-backup.timer; do
  sed "s|@REPO_DIR@|$REPO_DIR|g" "$REPO_DIR/scripts/systemd/$unit" > "/etc/systemd/system/$unit"
done

if [ ! -f "$REPO_DIR/scripts/backup.env" ]; then
  echo "NOTE: $REPO_DIR/scripts/backup.env not found -- backups will stay local only."
  echo "      cp scripts/backup.env.example scripts/backup.env and set REMOTE."
fi

systemctl daemon-reload
systemctl enable --now rpi4-docker-backup.timer
systemctl list-timers rpi4-docker-backup.timer --no-pager
echo
echo "Run a backup now:   sudo systemctl start rpi4-docker-backup.service"
echo "See its output:     journalctl -u rpi4-docker-backup.service -n 50"

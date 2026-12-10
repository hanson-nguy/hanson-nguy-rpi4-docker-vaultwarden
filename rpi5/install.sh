#!/usr/bin/env bash
# Run ON THE RPi5:  sudo ./install.sh "<contents of rpi4's ~/.ssh/rpi5_backup.pub>"
# - creates the landing folder the RPi4 rsyncs into
# - authorizes the RPi4's backup key for rsync INTO that folder only (rrsync -wo)
# - installs the daily snapshot timer
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
BACKUP_USER="${BACKUP_USER:-${SUDO_USER:-hansonng}}"
LANDING=/srv/backups/rpi4-docker
PUBKEY="${1:-}"

install -d -m 755 /srv/backups
install -d -m 700 -o "$BACKUP_USER" -g "$BACKUP_USER" "$LANDING"
install -d -m 700 -o root -g root /srv/backups/rpi4-docker-snapshots

if [ -n "$PUBKEY" ]; then
  RRSYNC="$(command -v rrsync)" || { echo "rrsync not found (apt install rsync)" >&2; exit 1; }
  AK="$(getent passwd "$BACKUP_USER" | cut -d: -f6)/.ssh/authorized_keys"
  install -d -m 700 -o "$BACKUP_USER" -g "$BACKUP_USER" "$(dirname "$AK")"
  touch "$AK"; chown "$BACKUP_USER": "$AK"; chmod 600 "$AK"
  keybody="$(echo "$PUBKEY" | awk '{print $2}')"
  sed -i "\|$keybody|d" "$AK"   # replace any previous entry for this key
  echo "command=\"$RRSYNC -wo $LANDING\",restrict $PUBKEY" >> "$AK"
  echo "Authorized backup key (write-only rsync into $LANDING)"
fi

install -m 755 "$HERE/snapshot.sh" /usr/local/sbin/rpi4-backup-snapshot.sh
install -m 644 "$HERE"/systemd/rpi4-backup-snapshot.{service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now rpi4-backup-snapshot.timer
systemctl list-timers rpi4-backup-snapshot.timer --no-pager

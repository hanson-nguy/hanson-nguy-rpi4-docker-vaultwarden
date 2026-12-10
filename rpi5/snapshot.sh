#!/usr/bin/env bash
# Runs on the RPi5 as root. Copies new backup archives that the RPi4 pushed
# into a root-only snapshot folder the RPi4 cannot modify or delete.
set -euo pipefail

SRC="${SRC:-/srv/backups/rpi4-docker}"                  # RPi4 writes here
DST="${DST:-/srv/backups/rpi4-docker-snapshots}"        # root-only
KEEP_DAYS="${KEEP_DAYS:-90}"     # delete snapshots older than this...
MIN_KEEP="${MIN_KEEP:-14}"       # ...but always keep at least this many
MAX_AGE_DAYS="${MAX_AGE_DAYS:-3}" # fail (visible in systemctl) if newest is older

install -d -m 700 -o root -g root "$DST"

new=0
shopt -s nullglob
for f in "$SRC"/rpi4-docker-*.tar.gz; do
  name="$(basename "$f")"
  [ -e "$DST/$name" ] && continue            # never overwrite an existing snapshot
  if ! gzip -t "$f" 2>/dev/null; then
    echo "WARN: $name is not a valid gzip archive, skipping" >&2
    continue
  fi
  cp --preserve=timestamps "$f" "$DST/.$name.tmp"
  chmod 400 "$DST/.$name.tmp"
  mv "$DST/.$name.tmp" "$DST/$name"
  echo "Snapshotted $name"
  new=$((new + 1))
done
echo "$new new snapshot(s)"

# Retention: newest MIN_KEEP are always kept; others go after KEEP_DAYS.
mapfile -t snaps < <(ls -1t "$DST"/rpi4-docker-*.tar.gz 2>/dev/null || true)
for ((i = MIN_KEEP; i < ${#snaps[@]}; i++)); do
  if [ -n "$(find "${snaps[$i]}" -mtime +"$KEEP_DAYS")" ]; then
    rm -f "${snaps[$i]}" && echo "Pruned $(basename "${snaps[$i]}")"
  fi
done

# Health check: complain if the RPi4 has stopped sending backups.
if [ ${#snaps[@]} -eq 0 ]; then
  echo "No snapshots yet."
  exit 0
fi
newest="$(ls -1t "$DST"/rpi4-docker-*.tar.gz | head -1)"
if [ -n "$(find "$newest" -mtime +"$MAX_AGE_DAYS")" ]; then
  echo "ERROR: newest snapshot $(basename "$newest") is older than $MAX_AGE_DAYS days" >&2
  exit 1
fi
echo "Newest: $(basename "$newest"); total: $(ls -1 "$DST"/rpi4-docker-*.tar.gz | wc -l) ($(du -sh "$DST" | cut -f1))"

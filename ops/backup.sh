#!/bin/bash
# Nightly Postgres dump (all databases, restorable with psql) -> /backups (= backups/family-photos on the drive). Keeps 14.
# On failure: Telegram alert via monitoring/alerts. Restore: see docs / MEMORY.md.
set -uo pipefail
source /run/ops.env
alertx() { python3 /alerts/alert.py "$@" >/dev/null 2>&1 || true; }
ts=$(date +%Y%m%d_%H%M%S); out=/backups/immich-db_$ts.sql.gz; tmp=$out.part
echo "$(date '+%F %T') backup start"
if pg_dumpall -h "$DB_HOST" -U "$PGUSER" --clean --if-exists 2>/tmp/dump.err | gzip > "$tmp" \
   && [ "${PIPESTATUS[0]}" = 0 ] && [ "$(stat -c %s "$tmp")" -gt 10000 ] && gzip -t "$tmp"; then
  mv "$tmp" "$out"; ls -1t /backups/immich-db_*.sql.gz | tail -n +15 | xargs -r rm -f
  echo "$(date '+%F %T') backup ok $(basename "$out") $(stat -c %s "$out") bytes"
  echo "$(date '+%F %T') family-photos backup ok $(basename "$out")" >> /heartbeat/family-photos-backup.log
else
  rm -f "$tmp"; echo "$(date '+%F %T') backup FAILED: $(head -c 300 /tmp/dump.err)"
  echo "$(date '+%F %T') family-photos backup FAILED" >> /heartbeat/family-photos-backup.log
  alertx --key fp-backup-fail --ttl 21600 "family-photos: nightly DB backup FAILED. See logs/apps/family-photos/ops.log"
  exit 1
fi

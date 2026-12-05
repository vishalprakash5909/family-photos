#!/bin/bash
# Every 2 min: health of the family-photos containers + the app's ping through localhost. One line per run in
# logs/heartbeat/family-photos.log (read by humans/dashboard), Telegram alert when something is unhealthy or the backup is stale.
set -uo pipefail
source /run/ops.env
alertx() { python3 /alerts/alert.py "$@" >/dev/null 2>&1 || true; }
bad=""
for c in family-photos family-photos-ml family-photos-redis family-photos-db; do
  st=$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}nohealth{{end}}' "$c" 2>/dev/null || echo "missing")
  case "$st" in "running healthy"|"running nohealth"|"running starting") ;; *) bad="$bad $c($st)";; esac
done
ping=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://host.docker.internal:8303/api/server/ping 2>/dev/null || echo 000)
[ "$ping" = 200 ] || bad="$bad ping($ping)"
# backup older than 30h?
last=$(ls -1t /backups/immich-db_*.sql.gz 2>/dev/null | head -1)
if [ -z "$last" ] || [ $(( $(date +%s) - $(stat -c %Y "$last") )) -gt 108000 ]; then
  # only complain once the stack has been up > 26h-ish: no dump yet on day 1 is fine
  up=$(stat -c %Y /run/ops.env 2>/dev/null || echo 0)   # written at container start
  [ $(( $(date +%s) - up )) -gt 108000 ] && bad="$bad backup-stale"
fi
if [ -z "$bad" ]; then
  echo "$(date '+%F %T') family-photos up ping=$ping" >> /heartbeat/family-photos.log
else
  echo "$(date '+%F %T') family-photos DOWN$bad" >> /heartbeat/family-photos.log
  alertx --key fp-unhealthy --ttl 3600 "family-photos: problem:$bad"
fi

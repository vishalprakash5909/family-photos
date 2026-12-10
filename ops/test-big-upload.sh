#!/bin/bash
# Prove a route accepts a big upload: uploads a random N MB "video" to Immich, then force-deletes it.
#   ops/test-big-upload.sh <base-url> [size-mb=120] [--device-headers]
# --device-headers adds the Cloudflare Access service-token headers of Vi's phone (vault apps/family-photos DEVICE_VI_PHONE_*),
# needed for https://upload.vedas-family.com and https://memories.vedas-family.com. Secrets are never printed.
set -euo pipefail
DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
if [ -z "${IMMICH_ADMIN_API_KEY:-}" ]; then exec "$DIR/vault/bin/with-secrets" apps/family-photos -- "$0" "$@"; fi
BASE="${1:?base url}"; MB="${2:-120}"; DEV="${3:-}"
umask 077; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
: > "$T/h"; echo "x-api-key: $IMMICH_ADMIN_API_KEY" >> "$T/h"
[ "$DEV" = "--device-headers" ] && { echo "CF-Access-Client-Id: $DEVICE_VI_PHONE_ID" >> "$T/h"; echo "CF-Access-Client-Secret: $DEVICE_VI_PHONE_SECRET" >> "$T/h"; }
head -c $((MB*1024*1024)) /dev/urandom > "$T/t.mp4"
ID="route-test-$(date +%s)"; NOW=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
echo "uploading $MB MB to $BASE ..."
OUT=$(curl -sS -m 1800 -w '\nHTTP %{http_code} %{size_upload}B in %{time_total}s (%{speed_upload} B/s)\n' -H @"$T/h" \
  -F deviceAssetId="$ID" -F deviceId=route-test -F fileCreatedAt="$NOW" -F fileModifiedAt="$NOW" -F assetData=@"$T/t.mp4" "$BASE/api/assets") || { echo "curl failed"; exit 1; }
echo "$OUT" | tail -2
AID=$(echo "$OUT" | head -1 | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)
[ -n "$AID" ] || { echo "no asset id returned"; exit 1; }
curl -sS -m 60 -o /dev/null -w 'cleanup delete: HTTP %{http_code}\n' -X DELETE -H @"$T/h" -H 'Content-Type: application/json' -d "{\"ids\":[\"$AID\"],\"force\":true}" "$BASE/api/assets"

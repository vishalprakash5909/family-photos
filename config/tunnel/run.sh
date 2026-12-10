#!/bin/sh
# Reverse SSH tunnel: VM 127.0.0.1:12283 -> Immich (app:2283) on the Mac. User phototun can do nothing else (restricted key).
set -eu
apk add --no-cache openssh-client autossh >/dev/null
umask 077
printf '%s' "$RELAY_SSH_KEY" | base64 -d > /keys/id; unset RELAY_SSH_KEY
cp /cfg/known_hosts /keys/known_hosts
export AUTOSSH_GATETIME=0
exec autossh -M 0 -N -i /keys/id -o UserKnownHostsFile=/keys/known_hosts -o StrictHostKeyChecking=yes \
  -o ServerAliveInterval=20 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes \
  -R 127.0.0.1:12283:app:2283 phototun@"$RELAY_HOST"

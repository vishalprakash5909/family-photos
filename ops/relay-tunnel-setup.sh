#!/bin/bash
# One-time: create the dedicated tunnel key (stored only in the vault), create VM user `phototun` (no shell) and authorize the key
# restricted to ONE reverse port (127.0.0.1:12283). Does not touch user ubuntu / tinyproxy / the Upstox relay key.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; DIR="$HERE/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; umask 077
ssh-keygen -q -t ed25519 -N "" -C photos-relay-tunnel -f "$T/k"
"$DIR/vault/bin/put-file" apps/family-photos RELAY_SSH_KEY "$T/k"
PUB=$(cat "$T/k.pub")
ssh -i ~/.ssh/oracle_relay -o BatchMode=yes ubuntu@161.118.180.49 "set -e
 id phototun >/dev/null 2>&1 || sudo useradd -m -s /usr/sbin/nologin phototun
 sudo install -d -m 700 -o phototun -g phototun /home/phototun/.ssh
 echo 'restrict,port-forwarding,permitlisten=\"127.0.0.1:12283\",command=\"/bin/false\" $PUB' | sudo tee /home/phototun/.ssh/authorized_keys >/dev/null
 sudo chown phototun:phototun /home/phototun/.ssh/authorized_keys; sudo chmod 600 /home/phototun/.ssh/authorized_keys"
echo "tunnel key installed. Start: cd $HERE && $DIR/vault/bin/with-secrets apps/family-photos -- docker compose -p family-photos-remote -f compose.remote.yaml up -d"

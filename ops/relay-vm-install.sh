#!/bin/bash
# Install/refresh the public upload route on the Oracle VM (idempotent). Run from the Mac:  apps/8303-family-photos/ops/relay-vm-install.sh [web|tunnel-user]
# Never touches user `ubuntu`, tinyproxy or port 22 rules. Needs ~/.ssh/oracle_relay (admin key of the VM).
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; VM=ubuntu@161.118.180.49; SSH="ssh -i $HOME/.ssh/oracle_relay -o BatchMode=yes"
case "${1:-web}" in
web)
  scp -i ~/.ssh/oracle_relay -q "$HERE/config/relay/upload.conf" "$HERE/config/relay/fail2ban-photos.conf" "$HERE/config/relay/fail2ban-filter-photos-403.conf" $VM:/tmp/
  $SSH $VM 'set -e
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q nginx certbot >/dev/null
    sudo install -d /var/www/html /dev/shm/photos_auth; sudo rm -f /etc/nginx/sites-enabled/default
    # firewall: 80/443 only (insert before the final REJECT), persisted
    for p in 80 443; do sudo iptables -C INPUT -p tcp -m state --state NEW --dport $p -j ACCEPT 2>/dev/null || sudo iptables -I INPUT 5 -p tcp -m state --state NEW --dport $p -j ACCEPT; done
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q iptables-persistent >/dev/null; sudo netfilter-persistent save >/dev/null
    sudo install -m 644 /tmp/fail2ban-photos.conf /etc/fail2ban/jail.d/photos.local
    sudo install -m 644 /tmp/fail2ban-filter-photos-403.conf /etc/fail2ban/filter.d/photos-403.conf
    sudo install -m 644 /tmp/upload.conf /etc/nginx/conf.d/upload.conf.pending   # activated after the certificate exists
    sudo iptables -S INPUT'
  ;;
esac

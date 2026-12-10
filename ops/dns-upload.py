#!/usr/bin/env python3
"""Create/refresh the DNS-only (grey cloud) A record upload.vedas-family.com -> Oracle relay VM.
Run: /Volumes/Expansion/vault/bin/with-secrets shared/cloudflare -- python3 ops/dns-upload.py   (token never printed)"""
import json, os, urllib.request
HOST, IP, ZONE = "upload.vedas-family.com", "161.118.180.49", "vedas-family.com"
def cf(m, p, b=None):
    r = urllib.request.Request("https://api.cloudflare.com/client/v4" + p, method=m, data=json.dumps(b).encode() if b else None,
        headers={"Authorization": "Bearer " + os.environ["CF_API_TOKEN"], "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=30))
zid = cf("GET", f"/zones?name={ZONE}")["result"][0]["id"]
want = {"type": "A", "name": HOST, "content": IP, "proxied": False, "ttl": 300, "comment": "Immich big-upload route via Oracle relay VM (DNS only)"}
have = cf("GET", f"/zones/{zid}/dns_records?name={HOST}")["result"]
if have: print("updated", cf("PUT", f"/zones/{zid}/dns_records/{have[0]['id']}", want)["success"])
else: print("created", cf("POST", f"/zones/{zid}/dns_records", want)["success"])

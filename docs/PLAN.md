# Family Photos & Docs: plan (2026-12-04, status: PLAN ONLY, nothing built)

Goal: a free, private replacement for Google Photos for the whole family. Android app backs up
photos to the home server (HDD), the server does the heavy work in the background, everything
is searchable, docs have their own folders, albums share by reference (no copies).
Proposed name/host: `family-photos` -> `photos.vedassync.in`, docs at `docs.vedassync.in`. Port 8303 (docs 8304).

## 1. Recommendation in one paragraph
Do not write the Android app, ML search, face grouping, albums and sharing from scratch.
Use **Immich** (open source, AGPL, self-hosted) as the photo engine and its official Android app
as the APK. Immich already does: background backup, multi-user with separate libraries, EXIF + GPS
+ reverse geocoding, CLIP "search by what's in the picture", face recognition, OCR text search,
albums and sharing that are references (no duplicate files), duplicate detection, timeline/map.
We build around it the pieces Immich does not do: (a) a **Docs** app with user-defined folders,
(b) a **backup ledger/ETA dashboard**, (c) a **lossless optimizer** worker (optional, see 6),
(d) **family onboarding + Cloudflare auth glue**, (e) drive-portable layout and bootstrap.
Building native Android + all of the above ourselves is months of work for a worse result.

## 2. App flow (what each family member experiences)
1. Vi creates the account (script reads `security/access/users.yaml`, creates the Immich user, sets a storage quota).
2. Member installs the Immich APK/Play app, enters `https://photos.vedassync.in`, logs in, grants photo permission, picks which device albums to back up (Camera, Screenshots, WhatsApp Images...). Videos are skipped (see open item A).
3. Phone uploads originals in the background (needs Wi-Fi/charging if chosen). The phone's only job is upload. Once a file is on the server, it is done from the phone's side.
4. Server pipeline runs afterwards, at its own pace, until complete: checksum/dedupe -> EXIF/GPS -> reverse geocode -> thumbnails -> CLIP embedding -> faces -> OCR -> (optional) AI caption/tags -> lossless optimize -> XMP sidecar.
5. Member opens web or app: timeline, map, people, search ("beach 2019", "PAN card", "birthday cake", a place, a year, a person).
6. Albums: pick many photos, create album, share to a person or "whole family". Album = list of IDs.
7. Docs: separate app (section 7). Manual video upload: pick videos in the app any time, they are stored but never auto-synced.
8. Old photos (the "very very old" ones): bulk import from a laptop/old drive using `immich-cli` or the web uploader, or an "external library" that just indexes a folder in place. Metadata search works the same.

## 3. Architecture
```
Android (Immich app) ──HTTPS──> Cloudflare (Access) ──cloudflared──> Mac (OrbStack)
                                                           ├─ immich-server (API/web)  :8303
                                                           ├─ immich-machine-learning (CLIP, faces, OCR)
                                                           ├─ postgres (VectorChord/pgvector) + redis
                                                           ├─ family-docs (API+PWA)    :8304   [custom]
                                                           ├─ ledger (backup status/ETA)       [custom]
                                                           └─ optimizer worker (nightly, nice'd) [custom]
Drive: /mnt/vol1/media/family-photos/{library,upload,external,docs}   DB dumps -> backups/
```
- Compose project at `apps/8303-family-photos/`, localhost-only, routed via `infra/tunnel/routes.txt`, app registered via `scripts/new-app.sh 8303 family-photos`.
- Secrets (DB password, API keys, Access service tokens) live in OpenBao; compose started via `with-secrets`. Claude never sees values.
- Heartbeat + alerts hook into existing monitoring (container health, queue stuck, disk > 85%).

## 4. Dependencies
Runtime: OrbStack/Docker (have), cloudflared (have), Immich server + ML images, Postgres with vector extension (Immich ships its own), Redis.
Custom: Python 3.12 + FastAPI (ledger, docs API), SQLite or the same Postgres, `exiftool`, `jpegtran`/`mozjpeg`, `jxl` tools (optional), `ocrmypdf` + Tesseract (docs OCR), `ffmpeg` (Immich bundles).
Optional ML: small vision-language model (e.g. Moondream/Qwen-VL class via llama.cpp or Ollama) for captions.
Android: Immich app (Play Store or APK from GitHub). Device-change bootstrap re-pulls all images by pinned tag.
Resources (M5, 16 GB): idle ~1.5-2 GB; during backfill ML peaks ~3-4 GB. Fine. OrbStack has no GPU passthrough, so ML runs on CPU: expect roughly 0.2-0.5 s/photo for CLIP, slower for faces/OCR. A 50k-photo import is a few hours to a day of background work, then trivial for new photos. Cap ML concurrency to 2 so the other apps stay responsive.

## 5. Storage layout (family accounts and dirs)
Each person has their own account and their own tree; the admin (Vi) can't browse members' private libraries in the UI unless added, but the disk is of course readable by Vi.
```
/mnt/vol1/media/family-photos/
  library/<user-label>/<YYYY>/<YYYY-MM>/<YYYYMMDD_HHMMSS>_<orig-name>.jpg   (Immich storage template)
  library/<user-label>/<YYYY>/<YYYY-MM>/<same-name>.xmp                      (sidecar: tags, GPS, captions)
  external/<user-label>/old-archive/...        (read-only indexed folders for ancient photos)
  upload/ , thumbs/ , encoded-video/           (Immich internals)
  docs/<user-label>/<folder>/...               (Docs app)
  docs/_shared/<folder>/...                    (family shared docs)
```
- Rename pattern: **date-time + original name** (date is known at upload, stable). Place and tags are NOT put in the filename: geocoding/AI happen later and names would keep changing; they live in the DB and in the XMP sidecar instead.
- Why sidecars matter: if the app ever dies, the HDD is still a self-describing archive (date folders + XMP with GPS/tags) that any tool can read. This is the exit strategy.
- Per-user quota (e.g. 200 GB) so one person can't fill the drive. Roles: admin = Vi, others = user.

## 6. Metadata + search pipeline (server side, background)
Stage | What | Notes
- Ingest | SHA-1 checksum, dedupe against library | stops WhatsApp/forwarded duplicates and re-uploads
- EXIF | date/time (with timezone fallback), camera, lens, GPS, orientation | missing date -> file mtime, then folder/filename hints (for old scans)
- Geocode | offline reverse geocode GPS -> city/state/country | no external API, privacy-safe
- Thumbs | small/preview WebP | ~5-8% of library size
- Embeddings | CLIP vectors for "search by description" (Immich Smart Search) | multilingual model option for Hindi/Tamil queries
- Faces | detect, cluster, Vi names the clusters ("Amma", "Dad") | per user, not shared across accounts unless partner-shared
- OCR | text inside images (screenshots, receipts, ID cards) | makes "PAN number", "invoice" searchable
- Captions/tags (optional) | local VLM writes a one-line caption + keywords into XMP + DB | nightly, low priority, off by default until we judge quality
- Optimize | see below
Search = text query -> CLIP + metadata filters (date range, place, person, camera, type, album).

**Lossless compression: the honest numbers.**
- Phone JPEGs are already well compressed. `jpegtran`/mozjpeg lossless re-encode saves ~2-8%. Pixels are bit-identical.
- JPEG-XL "lossless JPEG transcode" saves ~15-22% and is reversible byte-for-byte, but browser/Android support is uneven, so the server would have to decode on the fly. Worth it only if the drive gets tight.
- HEIC/HEIF and AVIF are already efficient: ~0% to gain losslessly.
- Real savings come from **dedupe** and from not storing videos. Lossy "compress" (re-encode at 85%) would save 40-60% but you said no quality loss, so I won't do it.
- Complication: Immich identifies uploads by checksum of the original. If the optimizer rewrites a file, the phone may think it was never uploaded. So v1 stores originals untouched; the optimizer is a v2 feature that keeps a checksum map in the ledger. My advice: skip it until we actually need space.

## 7. Documents (manual, categorised by directory)
Separate small app (FastAPI + PWA) because Immich is not a document manager.
- User creates folders freely: `work-experience`, `pii`, `education`, `medical`, `vehicle`, `property`...
- Upload from phone via the installed PWA. On Android it registers as a **Share target**, so you can "Share > Family Docs" from Files, WhatsApp, Gmail, camera scanner.
- Files stored as plain files under `docs/<user>/<folder>/`, so the drive stays readable without the app.
- OCR on upload (ocrmypdf/Tesseract) -> full-text search across all docs, plus tags, expiry date (passport/DL/insurance renewal reminders through Telegram).
- Folder flags: private to me / share with person / share with family; **PII folders encrypted at rest** (see risk 1), and require a re-login or PIN to open.
- Alternative: Paperless-ngx as the engine (mature OCR/tags). I lean custom because user-defined folder tree + per-folder encryption is the core of what you described; say if you'd rather save the build time.

## 8. Albums and sharing (no duplicate storage)
Immich albums are rows pointing at asset IDs: adding a photo to ten albums costs zero extra bytes. Share album with a user (viewer/editor) or an "all family" group, or with a public link (expiring, optional password) for non-family people. Partner sharing lets two accounts see each other's whole timeline. Docs folders follow the same reference model.

## 9. Backup progress, ETA and "last backup"
- On the phone the Immich app shows backed-up/total and a live progress bar for the current upload.
- The **ledger** service adds what the app doesn't: per device and per person it records last successful backup time, total assets, bytes, and "backed up vs still on phone only" (via Immich API). 
- Server-side processing progress: reads Immich job queue counts (thumbs, metadata, CLIP, faces, OCR) and computes % and ETA from rolling throughput. Shown on the dashboard (8300) and in a family-friendly status page: "Ananya's phone: last backup 2h ago, 18,240 of 18,310. Processing: 63%, ETA 3h 10m".
- Telegram alert if a phone hasn't backed up in N days or the queue is stuck.

## 10. Auth: Cloudflare Access vs the APK
Email-OTP Access can't be completed by a background uploader. Options:
1. **Recommended: keep Access in front, and give each phone a Cloudflare Service Token.** The Immich mobile app supports custom HTTP headers, so each phone sends `CF-Access-Client-Id/Secret`. Browsers keep email-OTP. One token per device, revocable individually. Immich has its own login on top (two layers).
2. Fallback: Access bypass for `/api/*` + `/socket.io` only, relying on Immich accounts + strong passwords + rate limiting, while web UI pages stay behind OTP.
3. VPN-only (Tailscale/WireGuard on every phone): most private, but every family member needs the VPN on; fine for Vi, bad for family.
Note Cloudflare free proxying caps a single request body at **100 MB**: photos fine, big videos fail over the tunnel. Manual video upload for large files should go over the VPN/LAN or be skipped. Heavy video streaming through a free Cloudflare tunnel is also against their terms, so I won't make video playback a primary path.

## 11. Phased build (each phase usable on its own)
- P0 Decisions below, 0.5 day.
- P1 Immich up on 8303, Access + tunnel route, 2 test accounts (Vi + one family), service-token headers working, storage template, DB dump job. Phone backup working end to end.
- P2 Old-photo import (external library), search tuning, face naming, geocode, ledger + ETA dashboard + alerts.
- P3 Docs app + PWA share target + OCR + encrypted PII folders + expiry reminders.
- P4 Family onboarding script from users.yaml, quotas, shared albums, bootstrap/restore test (move to a second machine), heartbeat, VAPT pass.
- P5 Optional: AI captions, optimizer, duplicate cleanup UI, video-manual flow.

## 12. Open items to verify while building
A. **Photos-only backup:** Immich selects device albums, not media type. I'm not certain there's a "skip videos" switch in the current app. If not, either (i) pick albums that contain only photos (not reliable) or (ii) a small patched fork of the mobile app (Flutter, AGPL, we rebuild the APK ourselves; adds maintenance on every Immich release) or (iii) server rejects video uploads from auto-backup via a proxy rule. I'll test first.
B. Immich ships fast and has had breaking releases: pin versions, read release notes before upgrading, test upgrades on a copy.
C. Custom HTTP headers in the current Immich Android app, confirm on a real phone.

## 13. Risks you should decide on
1. **The drive is one HDD, with family IDs and years of photos, and (as far as I can see) unencrypted.** If it's lost, stolen, or dies, everything is gone. Recommend: encrypt the volume (APFS encrypted) or at least encrypt `pii`; and a second copy. Cheapest real option: a second USB drive with a weekly sync (`rsync`/restic), kept elsewhere; or a free/cheap off-site (Backblaze B2 is ~$6/TB/month, optional). This is the one thing Google Photos did for you that we must not skip.
2. **HDD speed:** random IO is slow for Postgres and thumbnails. Suggest DB + thumbnails on the Mac's internal SSD (a few GB to ~25 GB), nightly dump to `backups/`, originals on the HDD. Breaks "everything on the drive" a bit, but DB is rebuildable from the dump and the bootstrap script restores it. Your call.
3. Capacity: 932 GB free. Rule of thumb ~3 MB/photo -> 300k photos. Check how big the family's photo roll really is before importing.
4. Privacy of faces/IDs: all processing local, no cloud ML calls. Keep it that way.
5. Maintenance: Immich upgrades, ML model changes, tokens rotation: handled by scripts + alerts, but it is a living system.

## 14. Extra feature ideas (pick any)
- "On this day" memories + weekly family highlight email/Telegram.
- Free-up-space: after confirmed backup (checksums matched), app offers to delete local copies from the phone.
- Duplicate/similar-photo cleaner; blurry/screenshot detector.
- Map view and trip auto-albums (by date+place clusters).
- Face-based family albums per person; "photos of Amma and me".
- Shared "Family inbox" folder for forms, school circulars.
- Doc expiry reminders (passport, DL, insurance, vehicle PUC) via Telegram.
- Receipt/invoice extraction into a table (feeds finance-planner).
- Emergency-access sheet: PII folder unlock for a nominated person with a delay.
- Lock/hidden folder inside the app requiring biometrics.
- Print/export: yearly photobook PDF.
- Per-member storage dashboard and quota alerts.
- Voice search later through the voice assistant ("show me Diwali 2019").

## 15. Decisions I need from Vi (recommended default in bold)
1. Engine: **Immich + custom Docs/ledger** vs build everything custom.
2. Docs client: **PWA with Android share-target** vs fork Immich app to add a Docs tab.
3. Phone auth: **Access service token per device (headers)** vs bypass for /api.
4. DB/thumbs location: **internal SSD with nightly dumps** vs all on HDD.
5. Backup of the backup: **second drive weekly sync now, off-site later** vs defer.
6. Disk encryption: **encrypt the volume (or at least PII)** vs leave as is.
7. Family size and rough photo count, to set quotas and import order.
8. Name/host: **family-photos / photos.vedassync.in** + docs.vedassync.in.

---
# ADDENDUM v2 (2026-12-04, from Vi's second input). Still PLAN ONLY.
NOTE: the copy on the drive (ideas/family-photos/PLAN.md) has v1 only; this addendum is in the project-files copy until the drive is reachable again.

## 16. Medical records (new)
- A Docs folder type `medical` with its own fields: person (which family member), record type (prescription, lab report, scan, vaccination, bill, insurance), doctor/hospital, date, tags. OCR makes lab values and drug names searchable.
- Sharing: per-record or per-folder, to chosen people, to "whole family", or private. Sharing is a reference (no copy), revocable, with an access log ("Dad opened X on ...").
- Treated as sensitive: encrypted at rest, optional PIN/biometric re-prompt in the app, excluded from shared public links and from AI captioning/cloud anything.
- Extras: vaccination and prescription-refill reminders (Telegram), one-tap "Emergency card" (blood group, allergies, conditions, insurance no.) per person, shareable as a PDF.

## 17. Mobile app, APK download and in-app updates (new)
Problem: the official Immich app has no burger-menu "download APK" or self-update screen, and Android never updates sideloaded apps silently. To get what you described we must own the app build.
Options:
A. Official Immich app unmodified + a web portal page "Downloads" (APK links, release notes). No in-app update prompt (updates by hand or Obtainium). Least work.
B. **Recommended: our fork/patch-set of the Immich Android app (Flutter, AGPL).** Small patches re-applied on each upstream release: (1) burger menu "Download latest app", (2) update checker, (3) "What's new" screen, (4) photos-only backup toggle (solves open item A), (5) Docs/Medical tab or deep link to the Docs PWA, (6) per-device header support. We build and sign the APK ourselves on the Mac.
C. Own thin Android app (launcher + updater + docs) next to stock Immich. More code, two apps to maintain.
Release flow for B:
- `releases/` on the drive holds `app-<ver>.apk` (keep last 3 for rollback) and `latest.json`:
  `{version, build, channel: stable|beta, released, min_supported, force: bool, sha256, size, notes:{security:[],fixed:[],added:[],changed:[]}}`.
- App checks on launch and daily. If newer: banner "Version X available (Beta/Stable)" with the changelog (Security / Fixed / Added), then downloads over HTTPS, verifies sha256, and hands off to the Android installer (user taps Install; one-time "allow from this app" permission). Same signing key is mandatory, so a tampered APK cannot install over it.
- `force: true` (security fixes) blocks the app until updated; `min_supported` cuts off dangerously old versions server-side too.
- Channels: **beta** (Vi and testers) and **stable** (family). Each build is labelled in the app: "Beta" badge, "Stable".
- Download endpoint sits behind Cloudflare Access (browser OTP; app uses its device token), so strangers cannot grab the APK.
- Signing key is generated once, stored in OpenBao (you type the passphrase), plus an offline backup. Losing it means every family phone must uninstall/reinstall, so the backup matters.
- Build tooling (Flutter, Android SDK, JDK) installs under `runtime/` on the drive; a full build takes roughly 10-20 min on the M5.

## 18. Security scanning and patching (new, timely and automatic)
Schedule | What | Tool (free)
- On every build/deploy | container image CVEs | Trivy (or Grype)
- On every build | secrets in code | gitleaks
- On every build | SBOM (what's inside) | Syft
- On every build | Android APK static analysis (permissions, insecure storage, hardcoded keys) | MobSF in Docker
- On every build | Java/Gradle and Dart dependency CVEs | OWASP Dependency-Check, osv-scanner
- Weekly | Python/Node deps of Docs/ledger | pip-audit, npm audit
- Weekly | web VAPT of our public hosts | Nuclei, ZAP baseline, TLS config via testssl.sh
- Daily | upstream security advisories (Immich, cloudflared, Postgres, Redis, Flutter) | advisory/RSS watcher
- Monthly | restore drill + checksum scrub of the library (bit-rot) | script
Patch SLA: critical within 48 h, high within 7 days, medium/low monthly batch.
Flow: scanner finds issue -> Telegram alert with severity -> fix is built and tested on a **staging copy** -> you approve in Telegram (button) -> production deploy -> new APK released with the "Security" note in the changelog if the app is affected. Nothing is deployed to production without your approval; low-risk image bumps can be set to auto later if you wish. Results feed into the planned VAPT dashboard.

## 19. Encryption in transit (answer: yes, always)
- Phone -> Cloudflare: TLS 1.2+ with HSTS, HTTP redirected to HTTPS, no cleartext allowed in the Android app (`usesCleartextTraffic=false`).
- Cloudflare -> your Mac: encrypted tunnel. Additionally the origin leg gets a **Let's Encrypt cert from your existing renewal system** with Cloudflare "Full (strict)", so traffic is encrypted end to end even inside the Mac (cloudflared -> nginx/Caddy -> app).
- Certificate pinning in the app: I'd skip pinning to the Cloudflare edge cert (rotates, would lock phones out); the signed-APK + HTTPS + Access combo covers the threat.
- At rest: encrypted APFS volume or per-folder encryption for pii/medical (see decision 6).

## 20. More improvements I propose (all optional)
1. Audit log for docs/medical/albums (who viewed/shared what), visible to you.
2. Two-factor everywhere: Cloudflare email OTP in front plus Immich login = two factors already; add passkeys later.
3. Per-device management page: list phones, last seen, app version, revoke token with one tap.
4. Cloudflare WAF rate-limit + bot rules on login, auto-block after repeated failures; Telegram alert on new device login.
5. "Simple mode" for parents/kids: big buttons, only Backup, Search, Docs.
6. Drive health: SMART monitoring and free-space forecast ("drive full in ~14 months").
7. Storage scrub + monthly restore test, and a "what would I lose" report.
8. Per-user data export (zip) and account deletion, so family members own their data.
9. Strip location from shared links/albums option; expiring public links.
10. Staging environment (second compose project on another port) used for upgrades and APK testing.
11. Crash/error reporting self-hosted (GlitchTip) so app bugs reach you without third-party SDKs.
12. WhatsApp/Telegram media auto-sorting into "Shared with me" instead of mixing with camera shots.
13. Offline-friendly app: queue uploads, retry with backoff, resume large files, Wi-Fi/charging-only toggles.
14. Free-up-space button once backup is checksum-verified.

## 21. New decisions (add to the original 8)
9. App route: **B fork/patch-set** vs A stock app + web downloads vs C own thin app.
10. Updates: **prompted install with optional forced update for security fixes** (silent updates are not possible on Android for sideloaded apps).
11. Channels: **beta for you, stable for family**.
12. Medical sharing: **per-record/folder sharing + access log + PIN re-prompt + emergency card**.
13. Patching: **auto-scan + staging + your Telegram approval before production** (vs auto-deploy low-risk patches).
14. Signing key: **generate on server, in vault, offline backup you hold**.
15. Origin TLS: **Let's Encrypt on the origin + Cloudflare Full (strict)**.
16. Which of the improvements in section 20 to include (default: 1,3,4,6,7,13,14 in v1; rest later).
Also: phases shift. P1 stays; P2.5 = app fork + update server; P3 Docs+Medical; P4 security pipeline + staging; P5 extras.

# ADDENDUM v3 (2026-12-10): big-video uploads without a VPN (BUILT, see CHANGELOG 2026-12-10)

Problem: Cloudflare's free plan caps request bodies at 100 MB, so videos above that fail on `memories.vedas-family.com` (413). The Immich app can pick the server URL by itself ("automatic URL switching"), so the family gets three routes and the app chooses:

| # | Route | When the app uses it | Path | Limit |
|---|-------|----------------------|------|-------|
| 1 | Home Wi-Fi (local endpoint) | phone is on the home Wi-Fi name | phone -> `http://192.168.68.60:8313` (nginx container `family-photos-lan`) -> Immich | none (LAN speed) |
| 2 | Anywhere else (external endpoint #1) | internet, big files | phone -> `https://upload.vedas-family.com` (grey cloud DNS -> Oracle VM `order-relay` 161.118.180.49) -> nginx -> reverse SSH tunnel -> Mac -> Immich | none (no Cloudflare in the path) |
| 3 | Fallback (external endpoint #2) | route 2 down | `https://memories.vedas-family.com` (Cloudflare tunnel + Access) | 100 MB per request |

Immich checks the external endpoints in order and keeps the first that answers its ping, so route 2 must be listed first and route 3 last.

## Design decisions
- **No Tailscale on the VM.** The brief suggested nginx over Tailscale. A tailnet node on the VM could also reach the Mac's :22 and :8307 (serve.json), and ACLs are in Vi's admin console. Instead a dedicated container on the Mac (`family-photos-relay-tunnel`) opens an outbound SSH connection to a new locked-down VM user `phototun` and publishes one reverse port: `127.0.0.1:12283` on the VM -> `family-photos:2283` on the Mac. The key is restricted (`permitlisten="127.0.0.1:12283"`, no shell, no other forwards), so a stolen VM can reach exactly the Immich web port and nothing else on the Mac. Nothing for the Upstox relay (`ubuntu`, tinyproxy) is touched.
- **Gate = Cloudflare Access service tokens, validated by Cloudflare itself.** Family phones get their tokens from the self-service page, the secret is shown once and is NOT in the vault, so the VM cannot compare against stored values. nginx therefore sends each request's `CF-Access-Client-Id/Secret` to `auth_request`, which asks `https://memories.vedas-family.com/api/server/ping` with those two headers; Cloudflare Access answers 200 (valid, same policy as the normal route) or 401/403/302 (refuse). Results are cached 5 min (good) / 1 min (bad). Result: the same token list as route 3, revocation works within minutes, and **no secret is stored on the VM**. If Cloudflare is unreachable the route fails closed.
- **Second layer:** Immich still needs its own login (Access for SaaS OIDC, passwords off), so a bypassed gate alone gives nothing.
- **Rate limiting (nginx, built in, no plugins):** per-IP `limit_req` and `limit_conn`; fail2ban jail bans IPs that collect repeated 403s. Unknown hostnames/IP-only requests get `444`.
- **TLS:** certbot (Ubuntu package) HTTP-01 on the VM, auto-renew timer (twice daily; Let's Encrypt renews at 30 days left).
- **Firewall:** OCI security list adds TCP 80/443 only; the VM's iptables gets the same two accepts (persisted). SSH 22 stays as is.
- **LAN listener:** nginx container publishes `0.0.0.0:8313` on the Mac, proxies only to the Immich container (no other app is reachable through it), allow-list for private ranges, unlimited body size, no buffering. Immich itself stays on 127.0.0.1:8303. macOS firewall is off; the Mac is behind the Deco NAT and nothing is port-forwarded (verified from the VM: WAN :8313 closed).
- **Stable LAN address:** DHCP reservation on the TP-Link Deco (Vi, by hand). Mac Wi-Fi uses a *private* Wi-Fi address, so the reservation must use that MAC.

## Costs and limits (Always Free only)
- Oracle: 10 TB/month outbound free; uploads are inbound (free). VM is the existing Always Free micro (1/8 OCPU, 1 GB): nginx streams uploads without buffering, so memory is fine; expect SSH-tunnel speed of tens of MB/s at best. ZERO new spend, no new OCI resources besides two security-list rules.
- Cloudflare: DNS-only record (free). Let's Encrypt: free.

## Phone settings (Immich app > Settings > Networking)
Automatic URL switching ON, Wi-Fi name = home SSID, Local endpoint `http://192.168.68.60:8313`, External endpoints: `https://upload.vedas-family.com` then `https://memories.vedas-family.com`. Keep the custom proxy headers (Settings > Advanced) as they are; log in once via the normal address (OAuth), the session then works on every route.

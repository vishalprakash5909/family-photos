# Setup guide: Family Photos (Immich deployment)

## 1. Prerequisites
- Docker with Compose v2 (OrbStack on macOS recommended, or Docker Desktop), git.
- A data drive or folder; this guide calls it `<DRIVE>` (set `VOL1=<DRIVE>` in `.env`).
- On macOS use the real path (for example `/Volumes/Expansion`) in bind mounts, not a symlink alias that exists only on the host.

## Home-server layout

These apps are designed for a single always-on home server (Docker via OrbStack or Docker Desktop, Cloudflare tunnel in front). Each app lives at `<DRIVE>/apps/<port>-<name>/` and all its persistent data is bind-mounted from the drive (`${VOL1}` in `.env`). Ports bind to `127.0.0.1` only; the tunnel is the way in.

## 2. Get the code
```bash
git clone https://github.com/vishalprakash5909/family-photos.git <DRIVE>/apps/8303-family-photos
cd <DRIVE>/apps/8303-family-photos
```

## 3. Install dependencies
Docker (OrbStack or Docker Desktop) with Compose v2. No language runtime needed; images are pulled.

## 4. Configure
```bash
cp .env.example .env
```
Edit `.env` (it is git-ignored). Settings: IMMICH_VERSION, PHOTOS_DIR, DB_DIR, THUMBS_DIR, BACKUP_DIR, TZ, and DB_PASSWORD (secret, required, injected at start).

## 5. Database / state
PostgreSQL with the VectorChord/pgvecto.rs extensions (image `ghcr.io/immich-app/postgres`). Immich runs its own migrations on first start; nothing to create by hand. `ops/backup.sh` writes nightly `pg_dumpall` dumps (keeps 14). Restore: `gunzip -c dump.sql.gz | psql`.

Setup: Create the `DB_DIR` folder (keep it on fast local storage, not a network share), export `DB_PASSWORD`, then `docker compose up -d`. Apply `config/desired-settings.json` through the Immich admin UI/API.

## 6. Run
```bash
export DB_PASSWORD=... && docker compose up -d
docker compose ps
curl -s http://127.0.0.1:8303/api/server/ping
```

## 7. Test
After start: `curl 127.0.0.1:8303/api/server/ping` returns pong; run `ops/backup.sh` once and check the dump file.

## 8. Put it on the internet (optional)
Bind stays on `127.0.0.1:8303`. Add a Cloudflare tunnel route to `http://localhost:8303` and protect it with Cloudflare Access (login) before sharing. Never publish a private app without a login in front.

## Troubleshooting
- `docker compose logs -f` for the app's output.
- Container restarts on a blank `.env` value: compare with `.env.example`.
- Port already in use: pick another port and update `PORT` plus the compose folder name.

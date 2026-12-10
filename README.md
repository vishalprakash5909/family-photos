# Family Photos (Immich deployment)

Self-hosted family photo library: a hardened Immich deployment (compose, settings, nightly backup and health watcher scripts) for a home server behind Cloudflare Access.

- **Port:** 8303 (localhost only) &nbsp; **Health:** `http://127.0.0.1:8303/api/server/ping`
- **Stack:** Immich server + machine-learning, PostgreSQL (VectorChord), Valkey (Redis). Pinned image versions in `compose.yaml`; ops scripts in Bash.

## Quick start

```bash
git clone https://github.com/vishalprakash5909/family-photos.git <DRIVE>/apps/8303-family-photos
cd <DRIVE>/apps/8303-family-photos
cp .env.example .env      # fill the placeholders (no secrets in this file)
export DB_PASSWORD=... && docker compose up -d
```

Full steps, dependencies and database setup: [docs/SETUP.md](docs/SETUP.md).

## Configuration

IMMICH_VERSION, PHOTOS_DIR, DB_DIR, THUMBS_DIR, BACKUP_DIR, TZ, and DB_PASSWORD (secret, required, injected at start).

Secrets are never stored in this repository. Inject them at start time from a vault or your shell environment.

## Database

PostgreSQL with the VectorChord/pgvecto.rs extensions (image `ghcr.io/immich-app/postgres`). Immich runs its own migrations on first start; nothing to create by hand. `ops/backup.sh` writes nightly `pg_dumpall` dumps (keeps 14). Restore: `gunzip -c dump.sql.gz | psql`.

## Tests

After start: `curl 127.0.0.1:8303/api/server/ping` returns pong; run `ops/backup.sh` once and check the dump file.

## Using this repo with Claude

Open the folder in Claude Code. [CLAUDE.md](CLAUDE.md) tells it how the app is built, how to run and test it, and what it must never commit.

Detailed guide PDF(s) are in [`docs/`](docs/).

> Photos, thumbnails and DB are never part of this repo.

## Big-video routes (large uploads without a VPN)
Cloudflare's free plan caps request bodies at 100 MB. `compose.remote.yaml` adds a LAN nginx (`:8313`, home Wi-Fi) and a reverse SSH tunnel to a small public nginx (`upload.example.com`, gate = Cloudflare Access service token validated via `auth_request`). Configs in `config/lan`; deployment-specific relay/tunnel configs and helper scripts stay local; `ops/test-big-upload.sh` tests a route. The phone app picks the route with Settings > Networking > automatic URL switching. Details: `docs/PLAN.md` addendum v3.

## Video compression (nightly)
A nightly job re-encodes large videos to H.265 (CRF 26; 4K videos have their own `--crf-4k` setting, currently also 26) after verifying frame count and duration, and only keeps a result that is at least 15% smaller. The checksum stays the same so phones do not re-upload.

# CLAUDE.md: Family Photos (Immich deployment)

Guidance for Claude (or any AI/code assistant) working in this repo.

## What this is
Self-hosted family photo library: a hardened Immich deployment (compose, settings, nightly backup and health watcher scripts) for a home server behind Cloudflare Access.

## Stack and layout
Immich server + machine-learning, PostgreSQL (VectorChord), Valkey (Redis). Pinned image versions in `compose.yaml`; ops scripts in Bash.
- `compose.yaml` runs it (port 8303, bound to 127.0.0.1). `src/` holds the code. `docs/` holds guides (PDFs, plans).
- `.env.example` lists every setting; the real `.env` is git-ignored.

## Commands
- Run: `export DB_PASSWORD=... && docker compose up -d`
- Health: `http://127.0.0.1:8303/api/server/ping`
- Tests: After start: `curl 127.0.0.1:8303/api/server/ping` returns pong; run `ops/backup.sh` once and check the dump file.
- Install: Docker (OrbStack or Docker Desktop) with Compose v2. No language runtime needed; images are pulled.

## Data and database
PostgreSQL with the VectorChord/pgvecto.rs extensions (image `ghcr.io/immich-app/postgres`). Immich runs its own migrations on first start; nothing to create by hand. `ops/backup.sh` writes nightly `pg_dumpall` dumps (keeps 14). Restore: `gunzip -c dump.sql.gz | psql`.

## Rules (this repo is public or may become public)
1. Never commit secrets, tokens, `.env`, databases, dumps, media, personal documents, real emails or phone numbers. Use `example.com` placeholders.
2. Secrets are injected at runtime from a vault or the shell; never echo, log or hard-code them.
3. Keep ports bound to `127.0.0.1`; public access goes through a tunnel with a login (Cloudflare Access).
4. Docker bind mounts use the real drive path via `${VOL1}`.
5. When you change behaviour, update this file, `README.md`, `docs/SETUP.md` and `.env.example` in the same change.
6. Run a secret scan (for example `gitleaks git --staged`) before every commit.
7. Photos, thumbnails and DB are never part of this repo.

## Big-video routes (large uploads without a VPN)
Cloudflare's free plan caps request bodies at 100 MB. `compose.remote.yaml` adds a LAN nginx (`:8313`, home Wi-Fi) and a reverse SSH tunnel to a small public nginx (`upload.example.com`, gate = Cloudflare Access service token validated via `auth_request`). Configs in `config/lan`; deployment-specific relay/tunnel configs and helper scripts stay local; `ops/test-big-upload.sh` tests a route. The phone app picks the route with Settings > Networking > automatic URL switching. Details: `docs/PLAN.md` addendum v3.

## Video compression (nightly)
A nightly job re-encodes large videos to H.265 (CRF 26; 4K videos have their own `--crf-4k` setting, currently also 26) after verifying frame count and duration, and only keeps a result that is at least 15% smaller. The checksum stays the same so phones do not re-upload.

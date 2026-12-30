# portainer-stacks

GitOps-managed Docker Compose stacks for a Portainer CE instance running on macOS.

## Structure

```
stacks/         One folder per stack, each with docker-compose.yml and .env.example
scripts/        Host setup scripts
.github/        GitHub Actions workflow and CODEOWNERS
```

## Stack

- Portainer CE (Community Edition) on macOS
- Docker Compose (no Swarm, no Kubernetes)
- GitHub Actions for compose validation on push/PR
- Watchtower for nightly image auto-updates
- GitOps via Portainer polling (24h) — webhooks don't work with LAN-hosted Portainer

## Key URLs

- Repo: https://github.com/longieirl/portainer-stacks
- Portainer: https://portainer.longie.net (LAN only — proxied via Caddy)
- n8n: https://n8n.longie.net (via Cloudflare Tunnel)

## Git Conventions

Commit format: `type: description`

Types: `feat` | `fix` | `perf` | `chore` | `docs` | `refactor` | `test`

Branch naming: `type/short-description` (e.g. `fix/gluetun-subnet`, `feat/new-stack`)

If working on a GitHub issue, include the issue ID: `type/123-short-description`

Never push directly to `main`. Always work on a branch. PRs required — `main` protection needs 1 approving code-owner review. The author cannot approve their own PR, so merge via an admin bypass in the GitHub UI or have another code owner approve.

## Safety Rules

- Flag security issues before any other recommendation
- Never commit secrets, credentials, or private keys
- Before making any change, verify it will work — check current docs if uncertain
- Never modify production stacks without explicit instruction

## Domain Rules

- Stack folder name must exactly match the Portainer stack name
- `image:` tags use `:latest` — Watchtower handles updates, no pinning. Exception: `n8n` uses `stable` tag (internet-facing service).
- No secrets in git — real values set in Portainer's Environment Variables UI per stack
- `.env.example` per stack documents all required vars
- `DOCKER_DATA_HOME` and `DOCKER_SHARED_HOME` must be set in Portainer UI for every stack at creation/redeploy time (CE has no global env var injection)
- `stack.env` files must not be committed — they would expose host paths when repo goes public
- Portainer is started manually via `docker run` (see README) — it is not a managed stack
- Never use `privileged: true` unless strictly required and documented why
- Every service using `network_mode: container:gluetun` (qbittorrent, deluge, prowlarr, flaresolverr, shelfmark) lives in the gluetun stack (Portainer name `vpn-surfshark`) with `depends_on: gluetun: condition: service_healthy`. A dependent in another stack keeps the dead namespace when gluetun is recreated. A `container_name` must be unique across stacks. CI enforces both (`.github/scripts/compose-guard.sh`).
- GitOps-managed stacks have **no compose editor** in Portainer CE UI — compose is locked to git; all changes go through git + PR. To force-redeploy immediately (e.g. after port mapping changes): Stacks → stack name → "Pull and redeploy"
- caddy must publish ports as `0.0.0.0:80`/`0.0.0.0:443` (IPv4 wildcard) — serves LAN **and** the mini's Tailscale interface. Do **not** use a bare `443:443` (Docker binds IPv4+IPv6 and can come back IPv6-only after a host sleep, breaking LAN) or a single pinned IP like `192.168.1.6:443` (drops Tailscale clients). Requires Docker Desktop → Settings → Advanced → "Allow privileged port forwarding to external machines". See `stacks/caddy/README.md`.
- Host (macOS mini) **must not sleep** — sleep wedges Docker Desktop networking: Caddy ports flip IPv6-only (LAN resets) and container DNS breaks (`Timeout while contacting DNS servers`, e.g. Home Assistant alerts / Tuya cloud). Keep it awake: `sudo pmset -a sleep 0 womp 1`.

## Secrets reference

| Stack | Secret vars (Portainer UI only) |
|---|---|
| gluetun | `WIREGUARD_PRIVATE_KEY` |
| n8n | `POSTGRES_PASSWORD`, `N8N_ENCRYPTION_KEY`, `CLOUDFLARE_TUNNEL_TOKEN` |
| caddy | `CLOUDFLARE_API_TOKEN` |

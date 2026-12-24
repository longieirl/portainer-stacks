# portainer-stacks

GitOps-managed Docker Compose stacks for Portainer.

> Inspired by [self-hosted-cookbook](https://github.com/tborychowski/self-hosted-cookbook) — a great reference for discovering and configuring self-hosted Docker Compose services.

## How it works

- Each stack lives in `stacks/<stack-name>/docker-compose.yml`
- Push to `main` → GitHub Actions validates compose syntax for changed stacks
- Portainer polls this repo every 24h and redeploys any stack whose compose file changed
- Watchtower pulls updated images nightly at 4am

> **Why polling, not webhooks?**
> Portainer runs on a private LAN (`192.168.1.6`). GitHub Actions runners are hosted externally (Azure) and cannot reach private IP addresses directly. Although Portainer is now accessible via Cloudflare Tunnel (`portainer.longie.net`), it is protected by Cloudflare Access (GitHub OAuth) — automated webhook calls from GitHub Actions cannot authenticate through Access, so they would still fail. Polling every 24h is the correct approach for this setup. A self-hosted GitHub Actions runner on the same LAN would enable instant webhook-based deploys if needed later.

---

## Architecture

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full network diagram and service access summary.

---

## New developer setup checklist

### 1. Host machine env vars

Add to `~/.zshrc` (or run `bash scripts/setup-env.sh`):

```bash
export DOCKER_DATA_HOME="${HOME}/Documents/docker/data"
export DOCKER_SHARED_HOME="${HOME}/Documents/docker/shared"
```

Create directories:

```bash
mkdir -p "${DOCKER_DATA_HOME}" "${DOCKER_SHARED_HOME}"
```

### 2. Start Portainer

Portainer is not managed as a GitOps stack — run it directly via Compose:

```bash
DOCKER_DATA_HOME="${HOME}/Documents/docker/data" \
  docker compose -f stacks/portainer/docker-compose.yml up -d
```

Access at `https://portainer.longie.net` (LAN only — routed via Caddy reverse proxy).

> **To upgrade Portainer:** see `stacks/portainer/README.md` — Upgrading Portainer.

### 3. Wire each stack to GitOps in Portainer

Delete the existing stack, then Stacks → **+ Add stack** → **Repository**:

| Field | Value |
|---|---|
| Repository URL | `https://github.com/longieirl/portainer-stacks.git` |
| Branch | `main` |
| Compose path | `stacks/<stack-name>/docker-compose.yml` |
| Authentication | Username + PAT |
| Username | `longieirl` |
| Token | Fine-grained PAT: Contents=Read-only, this repo only (do NOT use `repo` scope) |
| GitOps updates mechanism | **Polling** (NOT Webhook — see note above) |
| Polling interval | `24h` |
| Re-pull image | OFF (Watchtower handles image updates) |

After saving, confirm the stack shows "GitOps updates: Polling" on the stack page.

### 4. Set environment variables per stack in Portainer UI

Portainer CE has no global env var injection — vars must be set **per stack at creation time** in the UI (or when triggering "Pull and redeploy").

> **Note:** GitOps-managed stacks have no compose editor in Portainer CE — the compose is locked to git and cannot be edited via the UI. To force-redeploy immediately (e.g. after port mapping changes), use Stacks → stack name → **"Pull and redeploy"**.

When creating or redeploying each stack, add the following environment variables:

| Variable | Value |
|---|---|
| `DOCKER_DATA_HOME` | Your `$DOCKER_DATA_HOME` from `~/.zshrc` |
| `DOCKER_SHARED_HOME` | Your `$DOCKER_SHARED_HOME` from `~/.zshrc` |

Stacks that also need secrets:

| Stack | Additional vars |
|---|---|
| `gluetun` | `WIREGUARD_PRIVATE_KEY` |
| `n8n` | `POSTGRES_PASSWORD`, `N8N_ENCRYPTION_KEY`, `CLOUDFLARE_TUNNEL_TOKEN` |
| `caddy` | `CLOUDFLARE_API_TOKEN` |
| `plex` | `PUID`, `PGID` |

### 5. Verify end-to-end

- [ ] All 9 stacks running in Portainer: gluetun (qbittorrent, deluge, prowlarr, flaresolverr), sonarr, n8n, caddy, watchtower, plex, homepage, homeassistant, uptime-kuma
- [ ] Each stack shows GitOps source pointing to this repo
- [ ] Each stack has polling set to 24h
- [ ] `DOCKER_DATA_HOME` and `DOCKER_SHARED_HOME` set in each stack's Environment Variables tab
- [ ] gluetun, n8n, caddy have their secret vars set (see table above)
- [ ] `https://n8n.longie.net` loads — Cloudflare Tunnel active
- [ ] `https://portainer.longie.net` loads from LAN — Caddy DNS-01 cert valid, no browser warning
- [ ] Push a trivial change to any stack → GitHub Actions "Validate changed stacks" passes (green)
- [ ] Wait for or manually trigger a Portainer poll → stack redeploys from git
- [ ] Verify Watchtower nightly run (runs 04:00 UTC): `docker logs watchtower --since 24h` — check `Session done` line shows `Failed=0` and no API errors

---

## Stack dependency order

Every service that uses `network_mode: container:gluetun` (qbittorrent, deluge, prowlarr, flaresolverr) is defined in the gluetun stack and waits for gluetun to be healthy via `depends_on`. Never put such a service in another stack: CI (`compose-guard`) rejects it. See `stacks/gluetun/README.md`.

plex (tautulli + overseerr) requires caddy to be running — both containers join `proxy_net` which caddy creates.

---

## Adding a new Caddy-proxied service

Every service accessible via a `*.longie.net` subdomain requires three steps:

**1. Cloudflare DNS** — add an A record for the subdomain pointing to `192.168.1.6`. Without this the hostname won't resolve for LAN clients.

**2. Caddyfile entry** — add a hostname block to `stacks/caddy/docker-compose.yml`:

```
yourservice.longie.net {
    import block_scanners
    import security_headers
    import body_limit
    reverse_proxy <container-name>:<port>
}
```

Use the container name (not the host IP) — the container must be on `proxy_net`.

**3. Caddy redeploy** — after merging the caddy compose change: Stacks → caddy → Pull and redeploy.

Caddy handles TLS cert issuance automatically via DNS-01 challenge using `CLOUDFLARE_API_TOKEN`. No manual cert steps needed.

---

## Known host port conflicts (macOS)

| Port | Conflict | Resolution |
|---|---|---|
| `49152` | macOS `rapportd` (Handoff/iPhone mirroring) owns this port permanently | gluetun maps host `49153` → container `49152`; set Deluge incoming port to `49153` in Deluge Preferences → Network |

---

## macOS host fix: Caddy not accepting external traffic after reboot

**Symptom:** After a macOS reboot, all `*.longie.net` domains are inaccessible. Services work when hitting container IPs directly, and container-to-container traffic works. `curl -v https://sonarr.longie.net` shows TLS reset on `192.168.1.6:443` but succeeds on `127.0.0.1:443`. Manually restarting the Caddy container fixes it.

**Root cause:** Docker Desktop 4.98.0 (released ~Nov 2026) changed the port forwarding architecture. A one-shot privileged daemon (`com.docker.socket`, `RunAtLoad=true`) sets up the port proxy infrastructure at boot, but runs before Docker Desktop's Linux VM is ready. The proxy ends up accepting TCP on all interfaces but only forwarding connections from `127.0.0.1`. Restarting Caddy after Docker is fully initialized re-registers the port mapping correctly.

**Diagnosis:**
```bash
# Confirm loopback works but LAN doesn't
curl -v https://sonarr.longie.net --connect-to sonarr.longie.net:443:127.0.0.1:443 2>&1 | head -10  # succeeds
curl -v https://sonarr.longie.net --connect-to sonarr.longie.net:443:192.168.1.6:443 2>&1 | head -10  # TLS reset

# Confirm com.docker.socket is a one-shot daemon
sudo launchctl print system/com.docker.socket 2>&1 | grep -E "state|RunAtLoad"
```

**Fix:** Install a macOS LaunchAgent that restarts Caddy after Docker is fully ready:

```bash
cat > ~/Library/LaunchAgents/net.longie.docker-caddy-fix.plist << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>net.longie.docker-caddy-fix</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/sh</string>
        <string>-c</string>
        <string>until /usr/local/bin/docker info >/dev/null 2>/dev/null; do sleep 2; done; sleep 10; /usr/local/bin/docker restart caddy</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>StandardOutPath</key>
    <string>/tmp/docker-caddy-fix.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/docker-caddy-fix.log</string>
</dict>
</plist>
EOF

launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/net.longie.docker-caddy-fix.plist
```

**Verify:** After reboot, `cat /tmp/docker-caddy-fix.log` should show `caddy`. If empty after 2 minutes, re-run the `launchctl bootstrap` command.

> This is a Docker Desktop regression — file at https://github.com/docker/for-mac/issues if the issue persists across Docker Desktop versions.

---

## Secrets

Never commit `.env` files. Real values live in Portainer's Environment Variables UI only.
See `.env.example` in each stack folder for required variables.

---

## Environment variables (host machine)

All volume paths in compose files use two env vars. Add both to `~/.zshrc`:

```bash
export DOCKER_DATA_HOME="${HOME}/Documents/docker/data"
export DOCKER_SHARED_HOME="${HOME}/Documents/docker/shared"
```

Or run the setup script: `bash scripts/setup-env.sh`

---

## License

[MIT](LICENSE)

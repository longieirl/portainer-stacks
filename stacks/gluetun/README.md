# gluetun

WireGuard VPN gateway, plus every service that routes through it. Portainer stack name: `vpn-surfshark`.

| Service | Purpose | Access |
|---|---|---|
| gluetun | WireGuard VPN (Surfshark) | none (gateway) |
| qbittorrent | Torrent client | `https://qbt.longie.net` (Caddy) or `http://192.168.1.6:8080` |
| deluge | Torrent client | `http://192.168.1.6:8112` (LAN direct only) |
| prowlarr | Indexer manager, syncs indexers to Sonarr | `https://prowlarr.longie.net` (Caddy) or `http://192.168.1.6:9696` |
| shelfmark | Ebook search and download, writes to CWA ingest | `https://shelfmark.longie.net` (Caddy) or `http://192.168.1.6:8084` |
| flaresolverr | Cloudflare bypass proxy for Prowlarr and Shelfmark | `localhost:8191` inside the namespace only |

## Why one stack

A container started with `network_mode: container:gluetun` joins one specific gluetun container. When gluetun is recreated (redeploy, Watchtower update), a dependent in **another** stack keeps pointing at the old, dead namespace and has no network until it is recreated too.

Keeping every VPN service in this stack means a redeploy recreates them together, and `depends_on: condition: service_healthy` starts them only after gluetun is healthy. No manual restarts.

**Rule:** any service with `network_mode: container:gluetun` lives in this stack. CI enforces it (`.github/scripts/compose-guard.sh`): a `network_mode: container:X` in a stack that does not define `X` fails, and so does a `container_name` used in more than one stack.

## Architecture

Containers using `network_mode: container:gluetun` share gluetun's network namespace. They have no independent network stack:

- No container DNS entry on `proxy_net` (unreachable by name from Homepage, Caddy, etc.)
- Communicate with each other via `localhost` (same namespace)
- All internet traffic routed through WireGuard VPN; if gluetun is down they have no network (kill switch by design)
- Accessible from the host LAN **only** via port mappings declared on the gluetun container

```
Host LAN     → 192.168.1.6:<port> → gluetun → container
Browser      → Caddy :443 → 192.168.1.6:8080 → qbittorrent
Browser      → Caddy :443 → 192.168.1.6:9696 → prowlarr
Sonarr sync  → 192.168.1.6:9696 → prowlarr
Prowlarr     → localhost:8191 → flaresolverr
Shelfmark    → localhost:8191 → flaresolverr
Shelfmark    → localhost:8080 → qbittorrent
```

### Current port mappings

| Port | Service | Used by |
|---|---|---|
| 8080 | qBittorrent WebUI | Homepage widget, Caddy (qbt.longie.net), LAN direct |
| 8112 | Deluge WebUI | Homepage widget, LAN direct |
| 9696 | Prowlarr WebUI | Homepage widget, Caddy (prowlarr.longie.net), Sonarr sync |
| 8084 | Shelfmark WebUI | Caddy (shelfmark.longie.net), LAN direct |

### Adding a new VPN-routed service

1. Add the service to `stacks/gluetun/docker-compose.yml` with `network_mode: "container:gluetun"` and `depends_on: gluetun: condition: service_healthy`. **Do not** declare `ports:` on it.
2. If it needs LAN access, add `- 192.168.1.6:<host-port>:<container-port>` to gluetun's `ports:`.
3. Add the port to `FIREWALL_INPUT_PORTS` in gluetun's env vars (opens the VPN firewall, separate from host port binding).
4. Merge, then Portainer → Stacks → `vpn-surfshark` → **Pull and redeploy**.

> `FIREWALL_INPUT_PORTS` alone is not enough: it only opens the VPN-side firewall. The host port binding in `ports:` is required for LAN/Caddy access.

### Moving a service between stacks

Portainer removes the containers it just created when a deploy fails, and a deploy fails if a `container_name` is still owned by another stack. So remove the old owner first:

1. Merge the PR that moves the service (it deletes the old stack folder).
2. Portainer → Stacks → old stack → **Delete** (removes its containers; config volumes on the host are kept).
3. Portainer → Stacks → target stack → **Pull and redeploy**.
4. Check: `docker ps --format '{{.Names}}\t{{.Label "com.docker.compose.project"}}'` shows the service under the target stack.

If step 3 fails with `Conflict. The container name "/<name>" is already in use`, run `docker rm -f <name>` and redeploy. If it fails with `cannot join network namespace of a non running container`, gluetun was removed by the failed deploy: just redeploy the stack.

## Required environment variables

Set in Portainer UI → stack → Environment variables:

| Variable | Notes |
|---|---|
| `WIREGUARD_PRIVATE_KEY` | Secret, never commit |
| `DOCKER_DATA_HOME` | Host path for config volumes |
| `DOCKER_SHARED_HOME` | Host path for download folders |

## Verify after deploy

**1. VPN connected:**
```bash
docker logs gluetun 2>&1 | grep -E "VPN|connected|wireguard setup|error" | tail -20
```
Expected: `wireguard setup is complete`

**2. Traffic routes through VPN (not home IP):**
```bash
docker exec gluetun wget -qO- https://ipinfo.io/ip
```
Expected: a Surfshark IP in New York, not your home IP.

If the private key is wrong or missing, gluetun logs an auth error and every service in the stack has no network.

**3. All services up:**
```bash
docker ps --filter label=com.docker.compose.project=vpn-surfshark --format '{{.Names}}\t{{.Status}}'
```
Expected: gluetun, qbittorrent, deluge, prowlarr, flaresolverr all `Up`.

**4. WebUIs reachable:**
```bash
for p in 8080 8112 9696; do curl -s -o /dev/null -w "$p %{http_code}\n" http://192.168.1.6:$p; done
```
Expected: `200` or a redirect for each.

## Kill switch verification

Run after any gluetun config changes or monthly:

```bash
bash scripts/test-gluetun-killswitch.sh
```

Stops gluetun, confirms qbittorrent has no internet access, then restarts and confirms VPN restored. Last verified: 2026-08-03 (PASS).

## qBittorrent

### First-time login

linuxserver/qbittorrent generates a random password on first start. Get it from the logs:

```bash
docker logs qbittorrent 2>&1 | grep -i password
```

Look for:
```
A temporary password is provided for this session: XXXXXXXX
```

Log in with username `admin` and that temporary password. **Immediately after login:** Settings → Web UI → Password → set a permanent password → Save.

Settings → Downloads → Default save path should be `/downloads` (maps to `${DOCKER_SHARED_HOME}/qtorrents` on the host).

### Troubleshooting: WebUI returns `401 Unauthorized`

Symptom: the Homepage qBittorrent widget shows
`API Error: Unexpected token 'U', "Unauthorized" is not valid JSON`, or the login
API returns `HTTP 401`:

```bash
curl -s --data-urlencode "username=admin" --data-urlencode "password=PASS" \
  http://192.168.1.6:8080/api/v2/auth/login -w "\nHTTP:%{http_code}\n"
```

Diagnose by the response:

| Response | Meaning |
|---|---|
| `HTTP 401` + `Unauthorized` | **Host-header validation** rejecting the request (below) |
| `HTTP 200` + `Fails.` | Wrong password |
| `HTTP 403` | Client IP banned: restart the container to clear |

#### Cause: host-header validation

qBittorrent's WebUI validates the HTTP `Host` header against `ServerDomains`. Homepage
(and any direct call) reaches qBittorrent by raw IP `192.168.1.6:8080`, so the `Host` is
`192.168.1.6:8080`. If `ServerDomains` only lists `qbt.longie.net`, that request is
rejected with `401` **before** credentials are checked.

#### Fix (persisted config, NOT in git)

This setting lives in the persisted config volume, not in `docker-compose.yml`, so it is
**not tracked in git** and must be reapplied if `/config` is ever wiped.

Config file: `/config/qBittorrent/qBittorrent.conf` (host:
`${DOCKER_DATA_HOME}/torrent/config/qBittorrent/qBittorrent.conf`).

**Format gotcha:** WebUI keys live under a `[WebUI]` section with **bare** key names
(e.g. `HostHeaderValidation=false`). Do **not** use the `[Preferences]`-style
`WebUI\HostHeaderValidation` prefix here: qBittorrent ignores it in this section.

Via Portainer → `qbittorrent` → Console:

```sh
# disable host-header validation (bare keys under [WebUI])
sed -i '/^AuthSubnetWhitelistEnabled/a HostHeaderValidation=false' /config/qBittorrent/qBittorrent.conf
sed -i '/^AuthSubnetWhitelistEnabled/a CSRFProtection=false' /config/qBittorrent/qBittorrent.conf
# verify (expect bare keys, no WebUI\ prefix)
grep -nE '^(HostHeaderValidation|CSRFProtection)' /config/qBittorrent/qBittorrent.conf
```

Alternative (one existing line, more robust across sed builds): widen the allowlist with
`sed -i 's|^ServerDomains=.*|ServerDomains=*|' /config/qBittorrent/qBittorrent.conf`.

**Apply with Kill, not Stop:** qBittorrent rewrites its config on graceful shutdown, which
overwrites your edit. In Portainer use **Kill** (SIGKILL) then **Start** so the edit
survives.

`AuthSubnetWhitelist` (`172.16.0.0/12, 192.168.1.0/24`) + `AuthSubnetWhitelistEnabled=true`
already bypass the password for clients in those subnets (including the Homepage
container), so once host-header validation is off the widget works regardless of password
sync.

## Deluge

First login uses default credentials (`admin` / `deluge`). Change immediately: Preferences → Interface → Password.

Check Preferences → Network: the IP shown should be the VPN exit IP, not your home IP.

## Prowlarr and FlareSolverr

### 1. FlareSolverr proxy (Cloudflare bypass)

FlareSolverr runs in the same namespace and is reachable at `localhost:8191`. Port 8191 is not published on the host.

Prowlarr → Settings → Indexer Proxies → Add → FlareSolverr:

| Field | Value |
|---|---|
| Name | FlareSolverr |
| Host | `http://localhost:8191` |
| Tags | `flaresolverr` |

Test should show green.

### 2. Add indexers

Prowlarr → Indexers → Add Indexer. For each indexer blocked by Cloudflare (e.g. EZTV), add the `flaresolverr` tag so its requests go through the proxy.

Recommended indexers: EZTV, TorrentGalaxy, 1337x.

TV category settings per indexer: `5000` (TV), `5030` (TV/SD), `5040` (TV/HD), `5045` (TV/UHD).

### 3. Sync to Sonarr

Prowlarr → Settings → Apps → Add → Sonarr:

| Field | Value |
|---|---|
| Prowlarr URL | `http://192.168.1.6:9696` |
| Sonarr URL | `http://192.168.1.6:8989` |
| API Key | Sonarr API key (Sonarr → Settings → General) |

Save → Sync Now. All Prowlarr indexers are pushed to Sonarr as Torznab feeds, and later changes sync automatically. Check Sonarr → Settings → Indexers.

> **Note:** Sonarr is on `proxy_net` and cannot resolve `prowlarr` by container name: always use the LAN IP `192.168.1.6:9696`.

### 4. Homepage widget

Set `PROWLARR_API_KEY` in Portainer UI for the homepage stack (Prowlarr → Settings → General → API Key), then redeploy homepage.

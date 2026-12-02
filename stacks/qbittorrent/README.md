# qbittorrent

Torrent client. Routes all traffic through gluetun VPN (`network_mode: container:gluetun`). **gluetun must be running first.**

WebUI at `https://qbt.longie.net` (LAN/Tailscale via Caddy) or directly at `http://192.168.1.6:8080`.

## Architecture

qBittorrent shares gluetun's network namespace (`network_mode: container:gluetun`). It has no independent network interface. Gluetun publishes port `192.168.1.6:8080` on the host; Caddy proxies `qbt.longie.net` to that port.

```
Browser → Caddy :443 (HTTPS) → 192.168.1.6:8080 → gluetun:8080 → qbittorrent:8080
```

## First-time login

linuxserver/qbittorrent generates a random password on first start. Get it from the logs:

```bash
docker logs qbittorrent 2>&1 | grep -i password
```

Look for:
```
A temporary password is provided for this session: XXXXXXXX
```

Log in with username `admin` and that temporary password.

**Immediately after login:** Settings → Web UI → Password → set a permanent password → Save.

## Verify after deploy

**1. gluetun running:**
```bash
docker ps | grep gluetun
```
qbittorrent has no network without it.

**2. WebUI accessible:**

Open `https://qbt.longie.net` or `http://192.168.1.6:8080` — should reach the qBittorrent login screen.

**3. Direct HTTP access works (LAN only):**
```bash
curl -s -o /dev/null -w "%{http_code}" http://192.168.1.6:8080
```
Expected: `200` or redirect — port 8080 is published on the host via gluetun.

**4. Downloads path:**

Settings → Downloads → Default save path should be `/downloads` (maps to `${DOCKER_SHARED_HOME}/qtorrents` on the host).

## Troubleshooting: WebUI returns `401 Unauthorized`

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
| `HTTP 403` | Client IP banned — restart the container to clear |

### Cause: host-header validation

qBittorrent's WebUI validates the HTTP `Host` header against `ServerDomains`. Homepage
(and any direct call) reaches qBittorrent by raw IP `192.168.1.6:8080`, so the `Host` is
`192.168.1.6:8080`. If `ServerDomains` only lists `qbt.longie.net`, that request is
rejected with `401` **before** credentials are checked.

### Fix (persisted config — NOT in git)

This setting lives in the persisted config volume, not in `docker-compose.yml`, so it is
**not tracked in git** and must be reapplied if `/config` is ever wiped.

Config file: `/config/qBittorrent/qBittorrent.conf` (host:
`${DOCKER_DATA_HOME}/torrent/config/qBittorrent/qBittorrent.conf`).

**Format gotcha:** WebUI keys live under a `[WebUI]` section with **bare** key names
(e.g. `HostHeaderValidation=false`). Do **not** use the `[Preferences]`-style
`WebUI\HostHeaderValidation` prefix here — qBittorrent ignores it in this section.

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

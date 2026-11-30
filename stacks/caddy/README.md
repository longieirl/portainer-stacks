# Caddy

Reverse proxy and TLS termination for all HTTPS-exposed services. Uses DNS-01 challenge via Cloudflare to issue real Let's Encrypt certificates — no local CA, no browser warnings.

Also hosts the `cloudflared` container for Cloudflare Tunnel remote access.

## Services proxied

| URL | Backend | Access | DNS record |
|---|---|---|---|
| `https://portainer.longie.net` | `192.168.1.6:9443` (TLS) | LAN | A → `192.168.1.6`, proxy off |
| `https://sonarr.longie.net` | `192.168.1.6:8989` | LAN | A → `192.168.1.6`, proxy off |
| `https://qbt.longie.net` | `192.168.1.6:8080` | LAN | A → `192.168.1.6`, proxy off |
| `https://tautulli.longie.net` | `tautulli:8181` (proxy_net) | LAN | A → `192.168.1.6`, proxy off |
| `https://seerr.longie.net` | `seerr:5055` (proxy_net) | LAN | A → `192.168.1.6`, proxy off |
| `https://home.longie.net` | `homepage:3000` (proxy_net) | LAN | A → `192.168.1.6`, proxy off |
| `https://prowlarr.longie.net` | `192.168.1.6:9696` | LAN | A → `192.168.1.6`, proxy off |
| `https://uptime.longie.net` | `uptime-kuma:3001` (proxy_net) | LAN | A → `192.168.1.6`, proxy off |
| `https://n8n.longie.net` | `n8n:5678` (remote-access net) | Internet — Cloudflare Tunnel + Access | A → `192.168.1.6`, proxy off |

Jackett (`192.168.1.6:9117`) and Deluge (`192.168.1.6:8112`) are **not** proxied by Caddy — access directly on LAN.

## Networks

- `proxy_net` — connects Caddy to Sonarr; LAN IP routing for portainer/qbt via gluetun host ports
- `remote-access` — connects Caddy to n8n container by name; external network, pre-created

## Port binding (LAN + Tailscale) and host requirements

Caddy publishes `0.0.0.0:80` and `0.0.0.0:443` (IPv4 wildcard). **Do not** change these to a bare `443:443` or a single pinned IP:

- **Bare `443:443`** makes Docker bind both IPv4 and IPv6 (`[::]`). After the mini sleeps, Docker Desktop can bring the mapping back **IPv6-only**, so LAN (IPv4) clients get instant TLS/connection resets while `curl https://127.0.0.1` on the host still returns 200. Symptom: every `*.longie.net` LAN service dead; HA (pinned `192.168.1.6:8123`) unaffected.
- **A single pinned IP** (e.g. `192.168.1.6:443`) serves only the LAN interface and **drops the Tailscale interface** (the mini's `100.x` address), so remote Tailscale clients get connection resets even though LAN works.

`0.0.0.0` requests IPv4 only (no IPv6 half to lose) on every interface — LAN `192.168.1.6`, Tailscale `100.103.88.27`, localhost — which is what both LAN and remote (Tailscale split-DNS → mini Tailscale IP) access need.

### Required Docker Desktop setting (macOS host, not in git)

Binding privileged ports (<1024) on external interfaces requires **Docker Desktop → Settings → Advanced → "Allow privileged port forwarding to external machines"** (enabled). Without it, the caddy container stays stuck in `Created` with `Cannot bind privileged port 443 on <ip>`.

### Host sleep wedges Docker networking

The mini sleeping is the root trigger for a cluster of failures: Caddy ports flip IPv6-only (LAN resets), and container DNS breaks (`Timeout while contacting DNS servers` → HA `homeassistant_alerts` errors, Tuya cloud integration fails). Keep the host awake:

```bash
sudo pmset -a sleep 0 womp 1
```

### Diagnosing a "service won't load" report

```bash
# Caddy healthy locally? (isolates Caddy from the LAN/Tailscale network path)
curl -sko /dev/null -w "%{http_code}\n" --resolve qbt.longie.net:443:127.0.0.1 https://qbt.longie.net/
# What is actually listening on 443, and is it IPv4 (not just IPv6)?
sudo lsof -nP -iTCP:443 -sTCP:LISTEN
# Over Tailscale, LAN-only hosts resolve to the mini's Tailscale IP — confirm it matches:
tailscale ip -4
```

If a qbittorrent URL loads but shows **Unauthorized**, that is qBittorrent host-header validation — add the hostname (e.g. `qbt.longie.net`) under Web UI → Host header validation, or set it to `*`.

## Required environment variables

Set in Portainer UI → stack → Environment variables (never commit real values):

| Variable | Notes |
|---|---|
| `DOCKER_DATA_HOME` | Host path for persistent Caddy data — must be under a Docker Desktop shared path (Preferences → Resources → File Sharing). Example: `/Users/yourname/docker-data` |
| `CLOUDFLARE_API_TOKEN` | DNS Edit token for `longie.net` zone — used for DNS-01 cert issuance |
| `CLOUDFLARE_TUNNEL_TOKEN` | Cloudflare Tunnel token for `longie-caddy` tunnel |

## Deploy order

1. Pre-create `remote-access` network if not already present:
   ```bash
   docker network create remote-access
   ```
2. Set all three env vars in Portainer UI for this stack
3. Deploy caddy stack — Caddy will issue certs on first start (~60s)
4. Deploy n8n stack (joins `remote-access`)

## Verify after deploy

```bash
# Caddy and cloudflared running
docker ps | grep -E "caddy|cloudflared"

# Caddy can reach n8n
docker exec caddy wget -q -O- http://n8n:5678 | head -3

# cloudflared tunnel healthy
docker logs cloudflared-caddy --tail 5
```

## Portainer CSRF "origin invalid" — resolved

`--trusted-origins https://portainer.longie.net` set in `stacks/portainer/docker-compose.yml` since Portainer 2.45.0.

Ref: https://github.com/portainer/portainer/issues/12748

## Known issue: "Pull and redeploy" fails with `Failure [object Object]`

**Symptom:** Portainer CE → caddy stack → Pull and redeploy → instant failure with no useful error message.

**Cause:** This stack uses the `configs:` top-level block with an inline `content:` key — valid Docker Compose spec, but Portainer CE's strict parser (used by the manual redeploy button) chokes on it. The 24h GitOps polling path uses a more lenient parser and works fine.

**Workaround:** Normal config changes deploy automatically via 24h polling — no manual action needed. If you need to force an immediate redeploy (e.g. after port mapping changes), clone the repo on the host and run:

```bash
export DOCKER_DATA_HOME=/your/docker/data/path
export CLOUDFLARE_API_TOKEN=<token>
export CLOUDFLARE_TUNNEL_TOKEN=<token>
docker compose -f stacks/caddy/docker-compose.yml up -d --pull always
```

**Why `configs: content:` is used:** It avoids requiring the Caddyfile to exist as a bind-mounted file on the host, keeping the stack fully self-contained in git. Portainer GitOps bind mounts resolve relative to the `docker compose` runtime path (not the Portainer internal git cache), so a bind mount would require the repo to be cloned on the host anyway.

## Picking up Caddyfile changes immediately

Adding or editing a `*.longie.net` block in git does **not** take effect until the
24h GitOps poll re-renders the stack. Until then the running Caddy serves the old
config — a brand-new hostname returns `ERR_CONNECTION_CLOSED` (Caddy drops the TLS
handshake because it has no site block or cert for it).

After the stack has re-rendered (or to apply a mounted-config change now), reload Caddy
without downtime:

```bash
docker exec caddy caddy reload --config /etc/caddy/Caddyfile
```

If the running Caddyfile itself is stale (not yet re-rendered by GitOps), reload alone
won't help — confirm what's actually mounted, then force-redeploy via the host-clone
workaround above:

```bash
docker exec caddy sh -c 'grep -c <hostname> /etc/caddy/Caddyfile'   # 0 = stale, needs redeploy
```

## Rate limiting

Rate limiting is enforced at the Cloudflare WAF layer — not in Caddy. Blocks brute-force attempts at the edge before traffic reaches the tunnel.

### Cloudflare free tier limitation

The free plan allows **1 rate limiting rule**. To cover multiple login endpoints, use the expression editor to combine them into a single rule:

Navigate to: **Cloudflare Dashboard → your-domain → Security → WAF → Rate limiting rules → Create rule**

| Setting | Value |
|---|---|
| Name | `login-ratelimit` |
| Expression | Use "Edit expression" toggle: `(http.request.uri.path eq "/api/auth") or (http.request.uri.path eq "/rest/login") or (http.request.uri.path eq "/api/v2/auth/login")` |
| Requests | 5 |
| Period | 10 seconds (free tier minimum — no minute-level granularity) |
| Action | Block |
| Duration | 10 seconds |

This single rule covers:
- `/api/auth` — Portainer login
- `/rest/login` — n8n login
- `/api/v2/auth/login` — qBittorrent WebUI login

**What is not covered on free tier:** webhook flood protection and global catch-all rate limiting. This is acceptable because Cloudflare Access OAuth blocks unauthenticated users before they reach any login endpoint.

**Paid tier:** Upgrade to Pro for up to 5 rules with 1-minute windows — allows per-service rules and webhook protection.

### Verify the rule works

```bash
# Should return 429 after 5 rapid attempts
for i in $(seq 1 8); do
  curl -s -o /dev/null -w "%{http_code}\n" \
    -X POST https://your-portainer-domain/api/auth \
    -H "Content-Type: application/json" \
    -d '{"username":"admin","password":"wrong"}'
done
```

Expected: first 5 lines `302` (Portainer redirects unauthenticated requests), subsequent lines `429 Too Many Requests`.

Or run the script to hit all three login endpoints at once:

```bash
bash scripts/test-waf-ratelimit.sh
```

## Verifying Cloudflare Access policies

Confirm CF Access gates every protected hostname (rejects unauthenticated requests). **Run from outside the LAN** — on-LAN traffic bypasses CF Access by design:

```bash
bash scripts/verify-cf-access.sh
```

Also verify manually in Cloudflare Zero Trust → Access → Applications that each hostname has an active policy scoped to your account.

## Adding more services via tunnel

1. Create Cloudflare Access application for the new hostname — **do this first**
2. Connect the service container to `remote-access` network
3. Add Caddyfile block routing to the container by name
4. Add hostname route in Cloudflare Tunnel dashboard → `http://caddy:80`

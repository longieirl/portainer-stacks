# Security Policy

## Scope

This repository contains Docker Compose configuration files for self-hosted services
running on a private home network. It does not contain application code or handle
public user data.

## Reporting a vulnerability

If you find a security issue in this repository — for example, a committed secret,
an insecure default in a compose file, or a workflow that could be exploited — please
report it privately rather than opening a public GitHub issue.

**Report via:** [GitHub Security Advisory](https://github.com/longieirl/portainer-stacks/security/advisories/new)
via the Security tab of this repository.

Include:
- What you found
- Which file or configuration is affected
- Why it is a risk
- A suggested fix if you have one

You will receive a response within 5 business days. There is no bug bounty program.

## Host dependency advisories

Services here are reached over a Tailscale overlay, and the Docker host runs
Tailscale directly. Tailscale is **not** managed by this repo or CI, so host-level
advisories must be tracked manually — Dependabot/Scorecard/image scanning cannot see it.

### Tailscale SSH — "Tailworm" (disclosed 2026-10-25, unpatched at time of writing)

Post-authorization privilege-escalation and SSH-forwarding flaws in the **Tailscale SSH**
feature. Requires (a) Tailscale SSH server running on a node, and (b) an attacker
foothold on an already-trusted tailnet device. Not an unauthenticated-access bug.
Vendor (Tailscale) is **not** advising disabling Tailscale SSH; the primary mitigation
is disabling SSH forwarding.

**Our posture:** this host does **not** run the Tailscale SSH server — Tailscale is used
only as transport to Caddy, and host login is plain OS `sshd`. Verified on the Docker
host (`192.168.1.6`):

```bash
tailscale debug prefs | grep RunSSH      # → "RunSSH": false
```

While `RunSSH: false`, this host is **not affected**.

**Invariant — do not enable Tailscale SSH casually.** `tailscale up --ssh` makes the
feature live instantly (the tailnet ACL already grants this node `cap/ssh`). Before ever
enabling it: read the Tailscale security advisory, and if enabled, set
`TS_SSH_DISABLE_FORWARDING=1` in the `tailscaled` environment and scope the ssh ACL to
named source→destination pairs.

**Per-node check** (run on every Tailscale device, not just this host — exposure is per-node):

```bash
bash scripts/check-tailscale-ssh.sh
```

Advisory: https://tailscale.com/security-bulletins (watch for the Tailworm advisory + patch)

## Supported versions

Only the `main` branch is actively maintained.

## Push protection bypass policy

Secret scanning push protection can be bypassed by users with write access. This is not
permitted unless the detected secret is a confirmed false positive. Any bypass must be
reviewed by the repository owner. Bypass events are logged in the repository audit log.

## TLS strategy

All services run on a private LAN. The threat model is credential interception by another device on the same network, not external attack. The following decisions reflect that:

### Decision table

| Service | Approach | Reason |
|---|---|---|
| **n8n** | HTTPS via Caddy reverse proxy | Stores OAuth tokens and API keys; `N8N_SECURE_COOKIE=true` requires HTTPS |
| **Sonarr** | HTTPS via Caddy reverse proxy | No native TLS; co-located with n8n behind the same Caddy instance — zero extra overhead |
| **qBittorrent** | HTTPS via Caddy reverse proxy | Uses `network_mode: container:gluetun` — no independent network; Caddy reaches it via gluetun on `proxy_net`; port 8080 removed from host |
| **Deluge** | Plain HTTP, accepted risk | No native TLS; WebUI accessed infrequently; acceptable on trusted LAN |
| **FlareSolverr** | Plain HTTP, accepted risk | Container-to-container only; not user-facing; TLS adds no practical benefit |
| **Portainer** | HTTPS by default (port 9443) | Ships with self-signed cert out of the box |
| **PostgreSQL (n8n)** | Plain TCP, accepted risk | Internal container network only; not reachable from host or LAN |

### Caddy reverse proxy

Caddy in `stacks/caddy/` uses DNS-01 ACME challenge via Cloudflare to issue real Let's Encrypt certificates for `*.longie.net` subdomains. All LAN services are proxied via named subdomains. n8n is exposed publicly via Cloudflare Tunnel — no inbound router ports required.

### If the homelab grows

Once three or more web applications are running, routing all of them through Caddy is simpler than managing per-service TLS. To add a new service: add a block to the Caddyfile in `stacks/caddy/docker-compose.yml` and redeploy the caddy stack.

### What is intentionally out of scope

- Database encryption in transit (Postgres): internal network, single-user, not worth the operational cost
- Docker daemon TLS: out of scope for this repository
- mTLS between containers: not warranted for a single-user homelab

## Known accepted risks

The following patterns exist intentionally and are documented here:

| Pattern | File | Reason |
|---|---|---|
| `/var/run/docker.sock` mount | `stacks/watchtower/docker-compose.yml`, `stacks/portainer/docker-compose.yml` | Watchtower requires Docker socket to manage containers; Portainer requires it to manage all stacks |
| `cap_add: NET_ADMIN` | `stacks/gluetun/docker-compose.yml` | Required for WireGuard VPN tunnel |
| `/dev/net/tun` device | `stacks/gluetun/docker-compose.yml` | Required for WireGuard VPN tunnel |
| `:latest` image tags | all stacks except n8n and cloudflared | Intentional — Watchtower manages updates |
| `cloudflared` pinned image tag | `stacks/caddy/docker-compose.yml` | Security-sensitive tunnel infra — upgrade deliberately after reviewing release notes |
| `TUNNEL_TOKEN` env var | `stacks/caddy/docker-compose.yml` | Visible via `docker inspect` and Portainer UI to any authenticated Portainer user. Blast radius: stolen token allows connecting a rogue cloudflared connector to the same tunnel. Mitigated by MFA on Cloudflare account. If compromised: revoke in Cloudflare Zero Trust dashboard and verify only one connector active. |
| `CLOUDFLARE_API_TOKEN` env var | `stacks/caddy/docker-compose.yml` | Visible via `docker inspect` and Portainer UI to any authenticated Portainer user. Blast radius: stolen token allows DNS record manipulation for `longie.net` (token is scoped to DNS Edit on one zone only — no other Cloudflare permissions). Mitigated by token scope minimisation and MFA on Cloudflare account. If compromised: rotate in Cloudflare dashboard immediately. |
| Cloudflare WAF rate limiting — 1 rule only | Cloudflare dashboard (not in repo) | Free tier allows 1 rate limiting rule with 10-second minimum window. All three login endpoints (Portainer, n8n, qBittorrent) are consolidated into one rule via expression editor (5 req/10s → block). Webhook flood protection and global catch-all are not implemented. Acceptable because Cloudflare Access OAuth blocks unauthenticated users before reaching any login endpoint. Upgrade to Pro for per-service rules and 1-minute windows. |
| `configs: content:` inline block | `stacks/caddy/docker-compose.yml` | Portainer CE's manual "Pull and redeploy" button fails with `Failure [object Object]` for this stack. The 24h GitOps polling path works correctly. Workaround: force redeploy by cloning the repo on the host and running `docker compose up -d --pull always`. See `stacks/caddy/README.md` for full details. |
| `tls_insecure_skip_verify` | `stacks/caddy/docker-compose.yml` | Portainer upstream uses self-signed cert on `192.168.1.6:9443`; LAN-only path; WAN inbound on 9443 should be firewall-blocked |
| `trusted_proxies static private_ranges` | `stacks/caddy/docker-compose.yml` | Trusts `X-Forwarded-For` from all RFC1918 IPs. Accepted for single-user homelab with no untrusted containers on the network |
| `proxy_net` membership | `stacks/*/docker-compose.yml` | `proxy_net` is shared by `caddy`, `cloudflared` and most app stacks (sonarr, tautulli, seerr, homepage, uptime-kuma, homeassistant, zigbee2mqtt). Any container on this network can reach `http://caddy:80` and sibling services directly, bypassing Cloudflare Access and Caddy security headers. Accepted for single-user homelab; a compromised or malicious auto-updated image is the main exposure. Per-group network segmentation is a planned improvement |
| Hostnames and LAN IP in compose files | `stacks/caddy/docker-compose.yml`, `stacks/n8n/docker-compose.yml` | `longie.net` subdomains and `192.168.1.6` are visible in this public repo. Accepted risk: the domain is publicly queryable via WHOIS and DNS regardless; `192.168.1.6` is an RFC1918 private address unreachable from the internet. This is information disclosure (reveals which services are running) but not exploitable for this threat model. |
| `cap_add: NET_BIND_SERVICE` | `stacks/caddy/docker-compose.yml` | Required for Caddy to bind ports 80/443 as non-root |
| `containrrr/watchtower:1.7.1` pinned version | `stacks/watchtower/docker-compose.yml` | Pinned to prevent supply chain auto-update risk; upgrade deliberately — check release notes before bumping |
| Direct published ports on `192.168.1.6` | `stacks/*/docker-compose.yml` | qbittorrent 8080, deluge 8112, prowlarr 9696, homeassistant 8123, homepage 3000, tautulli 8181, seerr 5055, portainer 9443 and sonarr 8989 are reachable on the LAN without passing through Caddy, so `block_scanners`, `deny_tunnel` and `access_log` do not apply to them. Kept for direct `IP:port` access. Mitigations: the router forwards only Plex (WAN 32401 to 32400; UPnP off, DMZ empty, remote management off), verified from a cellular network; each service has its own login. Docker Desktop for macOS NATs published-port traffic, so Caddy sees `192.168.65.1` for every LAN client and cannot allowlist by source IP. Rebinding to `127.0.0.1` was considered and declined. |
| Cloudflare Access `Bypass` on `n8n.longie.net/webhook` | Cloudflare Zero Trust dashboard (not in repo) | Policy `n8nhook` (Include: Everyone, Bypass) lets external services call n8n webhooks without a Cloudflare login. The rest of `n8n.longie.net` requires the `GitHub only` policy. Protection on the bypassed path is the unguessable webhook URL plus any auth set on the webhook node. Webhook nodes that trigger sensitive workflows should use Header Auth or Basic Auth. `/webhook-test` and `/webhook-waiting` must stay behind Access. |

# calibre

Ebook library for the PocketBook. Calibre-Web-Automated (CWA) at `https://books.longie.net` (LAN/Tailscale via Caddy). Portainer stack name: `calibre`.

Books are searched and downloaded manually in Shelfmark (`https://shelfmark.longie.net`, gluetun stack), which writes to the shared ingest folder. CWA imports each file, converts it to EPUB, adds it to the library and deletes it from the ingest folder.

```
Shelfmark → ${DOCKER_SHARED_HOME}/books-ingest → CWA ingest → ${DOCKER_SHARED_HOME}/calibre-library
Browser   → Caddy :443 → calibre-web-automated:8083
PocketBook → email (Send-to-PocketBook) or OPDS (https://books.longie.net/opds)
```

> **Deploy Caddy first.** The `proxy_net` network is owned by the caddy stack.

## Required environment variables

Set in Portainer UI → stack → Environment variables:

| Variable | Notes |
|---|---|
| `DOCKER_DATA_HOME` | Host path for CWA config |
| `DOCKER_SHARED_HOME` | Host path for the library and the `books-ingest` folder |

## Security (do first)

1. **CWA default login is `admin` / `admin123`.** Change the password on first login.
2. **Shelfmark auth is off by default.** Shelfmark → Settings → Authentication → enable a login (single user, or the Calibre-Web database). Do not use proxy auth: Caddy does not strip `X-Auth-User`.
3. Both sites import `deny_tunnel`, so they are not reachable through Cloudflare.

## Post-deploy configuration

### Shelfmark

- Settings → Downloads: destination `/books` (CWA ingest).
- Torrent client (optional): qBittorrent at `http://localhost:8080`, download path `/downloads` (same as qBittorrent's).
- Prowlarr (optional): `http://localhost:9696` with the Prowlarr API key.

### PocketBook delivery

**Email (works on any PocketBook with Wi-Fi):**
1. Register the device's Send-to-PocketBook address (`...@pbsync.com`) in the PocketBook account.
2. CWA → Admin → Edit Email Server Settings: set an SMTP server (for example a Gmail app password).
3. CWA → your user profile → eReader email: the `@pbsync.com` address. Add the sender address to the PocketBook allowed senders list.
4. On a book page: **Send to eReader**.

**OPDS (if the firmware has Network Libraries):** add `https://books.longie.net/opds` with your CWA login. LAN/Tailscale only.

## Verify after deploy

```bash
docker ps | grep -E 'calibre-web-automated|shelfmark'
curl -s -o /dev/null -w "%{http_code}\n" http://192.168.1.6:8083
curl -s -o /dev/null -w "%{http_code}\n" http://192.168.1.6:8084/api/health
```

Expected: both containers `Up`, `200` or `302` from CWA, `200` from Shelfmark.

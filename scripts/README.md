# Host Scripts

Scripts and configuration files that run natively on the macOS host (not in Docker).

---

## Glances — System Resource Monitor

Provides CPU, memory, and disk metrics to the Homepage dashboard via REST API on port 61208.

### Prerequisites

```bash
brew install glances
```

### Install as login item (auto-start)

```bash
cp net.longie.glances.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/net.longie.glances.plist
```

### Verify

```bash
curl http://localhost:61208/api/4/cpu
```

### Manage

```bash
# Stop
launchctl unload ~/Library/LaunchAgents/net.longie.glances.plist

# Start
launchctl load ~/Library/LaunchAgents/net.longie.glances.plist

# Check logs
tail -f /tmp/glances.log
tail -f /tmp/glances.err
```

### Homepage widget

Configured in `stacks/homepage/docker-compose.yml` under the System group.
Homepage reaches Glances via `http://host.docker.internal:61208`.

---

## Tailscale SSH check — `check-tailscale-ssh.sh`

Reports whether the Tailscale SSH server is running on this node. Context: the
"Tailworm" advisory (2026-10-25) — post-auth privilege escalation in Tailscale SSH.
See `SECURITY.md` → Host dependency advisories.

```bash
bash scripts/check-tailscale-ssh.sh
```

- `RunSSH: false` → OK, not affected (exit 0)
- `RunSSH: true` → warning + mitigation steps (exit 1)

Run on **every** Tailscale device — exposure is per-node, not per-tailnet.

---

## Portainer upgrade — `portainer-check.sh` + `portainer-deploy.sh`

Portainer is version-pinned and **not** GitOps-managed (it manages the other
stacks, and a GitOps stack cannot cleanly recreate itself). Upgrades use a
two-stage model: automated detection/staging, manual deployment.

1. **Detect:** Dependabot (`docker-compose` ecosystem) opens a PR bumping the
   pinned tag in `stacks/portainer/docker-compose.yml`. Review + merge.
2. **Prepare (`portainer-check.sh`, launchd):** pulls `main`; if the pinned tag
   differs from the running container, pre-pulls the image and writes a marker
   at `/tmp/portainer-upgrade-pending`. Never recreates Portainer.
3. **Deploy (`portainer-deploy.sh`, manual):** recreates Portainer to apply the
   staged version, with a confirmation prompt. Refuses if nothing is staged.

Merging accepts the version into git; it does not certify the release is safe to
deploy to the container managing the fleet. Deploy is deliberately human-triggered.

### Install the check job (auto-staging)

The committed file is a template with a placeholder — launchd needs an absolute
script path, which must not be committed (it would leak the host username when
this repo is public). Substitute it at install time, from the repo root:

```bash
sed "s#__SCRIPT_PATH__#$PWD/scripts/portainer-check.sh#" \
  scripts/net.longie.portainer-check.plist.template \
  > ~/Library/LaunchAgents/net.longie.portainer-check.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/net.longie.portainer-check.plist
launchctl list | grep portainer-check   # confirm loaded
```

Runs daily at 04:17. Pulls `main` over HTTPS (public repo, read-only) so the
launchd environment needs no SSH key.

> Recent macOS (Darwin 25+) rejects the legacy `launchctl load`/`unload` with
> `Input/output error`. Use `bootstrap`/`bootout` (shown here) instead.

### Deploy a staged upgrade

```bash
bash scripts/portainer-deploy.sh
```

### Verify / manage

```bash
cat /tmp/portainer-upgrade-pending   # staged target version, if any
tail -f /tmp/portainer-check.log
tail -f /tmp/portainer-check.err

launchctl bootout gui/$(id -u)/net.longie.portainer-check                  # stop
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/net.longie.portainer-check.plist   # start
```


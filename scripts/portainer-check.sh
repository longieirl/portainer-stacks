#!/bin/bash
set -euo pipefail

# Stage 2a (PREPARE) of the Portainer two-stage upgrade model.
# Runs under launchd (net.longie.portainer-check.plist).
#
# Pulls main, and IF the pinned Portainer tag in compose differs from the
# running container, pre-pulls the new image and stages a pending-upgrade
# marker. It NEVER recreates Portainer.
#
# Applying the upgrade is a separate, explicit, human-triggered step:
#   scripts/portainer-deploy.sh
#
# Rationale: merging a Dependabot PR accepts the version into git; it does
# not certify the release is safe to deploy to the container that manages
# the rest of the Docker fleet. Deploy stays manual on purpose.

export PATH="/usr/local/bin:/usr/bin:/bin"
export DOCKER_DATA_HOME="${DOCKER_DATA_HOME:-${HOME}/Documents/docker/data}"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
COMPOSE="${REPO}/stacks/portainer/docker-compose.yml"
MARKER="/tmp/portainer-upgrade-pending"
# Public repo: pull read-only over HTTPS so launchd's minimal env needs no SSH key.
REMOTE_HTTPS="https://github.com/longieirl/portainer-stacks.git"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

git -C "$REPO" pull --ff-only "$REMOTE_HTTPS" main

running_tag="$(docker ps --filter name=portainer --format '{{.Image}}' | sed 's#.*:##')"
pinned_tag="$(grep -E 'image:[[:space:]]*portainer/portainer-ce:' "$COMPOSE" | sed -E 's#.*portainer-ce:([^[:space:]]+).*#\1#')"

if [ -z "$pinned_tag" ]; then
  log "ERROR: could not parse pinned portainer tag from $COMPOSE"
  exit 1
fi

if [ "$running_tag" = "$pinned_tag" ]; then
  log "up to date (running=$running_tag)"
  rm -f "$MARKER"
  exit 0
fi

log "upgrade available: running=$running_tag pinned=$pinned_tag — pre-pulling image"
docker compose -f "$COMPOSE" pull
echo "$pinned_tag" > "$MARKER"
log "staged $pinned_tag. Run scripts/portainer-deploy.sh on the host to apply."

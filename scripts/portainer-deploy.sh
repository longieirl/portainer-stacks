#!/bin/bash
set -euo pipefail

# Stage 2b (DEPLOY) of the Portainer two-stage upgrade model.
# Explicit, human-triggered. Applies a staged Portainer upgrade by
# recreating the container. Refuses if nothing is staged.
#
# Run manually on the host AFTER reviewing the staged version:
#   bash scripts/portainer-deploy.sh
#
# Staging is done automatically by scripts/portainer-check.sh (launchd).

export PATH="/usr/local/bin:/usr/bin:/bin"
export DOCKER_DATA_HOME="${DOCKER_DATA_HOME:-${HOME}/Documents/docker/data}"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
COMPOSE="${REPO}/stacks/portainer/docker-compose.yml"
MARKER="/tmp/portainer-upgrade-pending"

if [ ! -f "$MARKER" ]; then
  echo "No staged upgrade (marker $MARKER not found). Nothing to deploy."
  echo "portainer-check.sh stages upgrades automatically when a PR is merged."
  exit 0
fi

target="$(cat "$MARKER")"
running="$(docker ps --filter name=portainer --format '{{.Image}}' | sed 's#.*:##')"

echo "Staged Portainer upgrade:"
echo "  running: $running"
echo "  target:  $target"
echo
echo "This recreates the Portainer container — the UI will briefly drop."
read -r -p "Deploy $target now? [y/N] " ans
case "$ans" in
  y|Y) ;;
  *) echo "Aborted. Marker left in place."; exit 0 ;;
esac

docker compose -f "$COMPOSE" up -d
sleep 3
now="$(docker ps --filter name=portainer --format '{{.Image}}' | sed 's#.*:##')"
if [ "$now" = "$target" ]; then
  echo "Deployed. Portainer now running $now"
  rm -f "$MARKER"
  docker logs portainer --tail 5
else
  echo "WARNING: expected $target but running $now — check 'docker logs portainer'"
  exit 1
fi

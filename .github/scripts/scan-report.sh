#!/usr/bin/env bash
# Render the tracking issue body from findings-*.json files.
# Prints nothing when there is nothing to act on.
# Usage: scan-report.sh <findings-dir> <trivyignore> <alerts-json> <run-url>
#   alerts-json: [{id, cat, created}] from the code scanning API (may be empty).
set -euo pipefail
dir=$1 ignore=$2 alerts=$3 run_url=$4
today=${TODAY:-$(date -u +%F)}
soon=$(date -u -d "$today +14 days" +%F)
stale=$(date -u -d "$today -14 days" +%F)

shopt -s nullglob
files=("$dir"/findings-*.json)
if [ ${#files[@]} -eq 0 ]; then scans='[]'; else scans=$(jq -sc '.' "${files[@]}"); fi
if [ ! -s "$alerts" ]; then alerts=$(mktemp); echo '[]' > "$alerts"; fi

rows=$(jq -c --slurpfile a "$alerts" '
  [.[] | .label as $l | .image as $i | .findings[] | .id as $id
   | . + {label: $l, image: $i,
          since: ([$a[0][] | select(.id == $id and .cat == ("trivy-" + $l)) | .created[0:10]] | min)}]
  | sort_by(.sev, .label, .id)' <<<"$scans")
# Keep one noisy image from pushing every other service out of the size-limited issue body.
cap=40
capped=$(jq -r --argjson c "$cap" 'group_by(.label) | map(select(length > $c)
  | "- \(.[0].label): showing \($c) of \(length) findings. See the Security tab for the rest.") | .[]' <<<"$rows")
rows=$(jq -c --argjson c "$cap" 'group_by(.label) | map(.[:$c]) | add // [] | sort_by(.sev, .label, .id)' <<<"$rows")
errors=$(jq -r '.[] | select(.error) | "- \(.label) (`\(.image)`): scan failed, check the run log."' <<<"$scans")
expiring=$(awk -v t="$today" -v s="$soon" \
  '$1 !~ /^#/ && $2 ~ /^exp:/ { d = substr($2, 5); if (d >= t && d <= s) print "| " $1 " | " d " |" }' "$ignore")

fixable=$(jq '[.[] | select(.fix != "")] | length' <<<"$rows")
unfixable=$(jq '[.[] | select(.fix == "")] | length' <<<"$rows")

if [ "$fixable" -eq 0 ] && [ "$unfixable" -eq 0 ] && [ -z "$errors" ] && [ -z "$expiring" ]; then
  exit 0
fi

# shellcheck disable=SC2016  # jq expression, not shell
since='(.since // "new") + (if .since != null and .since <= $stale then " **stale**" else "" end)'

echo "The image scan found HIGH/CRITICAL vulnerabilities that are not in \`.trivyignore\`."
echo
echo "Run: $run_url"
echo
if [ -n "$capped" ]; then
  echo "$capped"
  echo
fi
if [ "$fixable" -gt 0 ]; then
  echo "## Fix available ($fixable)"
  echo
  echo "A fixed package version exists upstream. \`:latest\` images pick it up when Watchtower pulls a"
  echo "rebuilt image; pinned tags get it through a Dependabot PR. Rows marked **stale** have been open"
  echo "14+ days, so the upstream image has not been rebuilt: ask its maintainer for a rebuild."
  echo
  echo '| Service | ID | Severity | Package | Installed | Fixed | Open since |'
  echo '|---|---|---|---|---|---|---|'
  jq -r --arg stale "$stale" ".[] | select(.fix != \"\")
    | \"| \(.label) | \(.id) | \(.sev) | \(.pkg) | \(.ver) | \(.fix) | \($since) |\"" <<<"$rows"
  echo
fi
if [ "$unfixable" -gt 0 ]; then
  echo "## No fix upstream ($unfixable)"
  echo
  echo "No fixed version exists yet. Accept the risk with a justified \`.trivyignore\` entry that has an"
  echo "\`exp:YYYY-MM-DD\` expiry, or replace the image."
  echo
  echo '| Service | ID | Severity | Package | Installed | Open since |'
  echo '|---|---|---|---|---|---|'
  jq -r --arg stale "$stale" ".[] | select(.fix == \"\")
    | \"| \(.label) | \(.id) | \(.sev) | \(.pkg) | \(.ver) | \($since) |\"" <<<"$rows"
  echo
fi
if [ -n "$expiring" ]; then
  echo "## Ignore entries expiring by $soon"
  echo
  echo "Re-review these before they expire, or they come back as findings."
  echo
  echo '| ID | Expires |'
  echo '|---|---|'
  echo "$expiring"
  echo
fi
if [ -n "$errors" ]; then
  echo "## Scan errors"
  echo
  echo "$errors"
  echo
fi

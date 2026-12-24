#!/usr/bin/env bash
# Evaluate one image scan: write findings-<label>.json and a step summary.
# On pull requests, fail when the new image has findings the base image did not.
# Env: LABEL, IMAGE, EVENT_NAME, BASE_IMAGE (empty for a new service).
set -euo pipefail
: "${LABEL:?}" "${IMAGE:?}" "${EVENT_NAME:?}"
BASE_IMAGE=${BASE_IMAGE:-}
summary=${GITHUB_STEP_SUMMARY:-/dev/stdout}
here=$(dirname "$0")
head_sarif="trivy-${LABEL}.sarif"
base_sarif="trivy-base-${LABEL}.sarif"
out="findings-${LABEL}.json"

fail_scan() {
  jq -n --arg l "$LABEL" --arg i "$IMAGE" '{label: $l, image: $i, error: true, findings: [], new: []}' > "$out"
  printf '### %s (%s)\n\n%s\n\n' "$LABEL" "\`$1\`" "Scan failed before producing results. Check the job log." >> "$summary"
  echo "::error::Trivy produced no results for $1"
  exit 1
}

[ -s "$head_sarif" ] || fail_scan "$IMAGE"
# Findings go through files: large images exceed the argument size limit for --argjson.
tmp=$(mktemp -d)
jq -c -f "$here/sarif-summary.jq" "$head_sarif" > "$tmp/head.json"
echo '[]' > "$tmp/new.json"
note=""
if [ "$EVENT_NAME" = "pull_request" ]; then
  if [ -z "$BASE_IMAGE" ]; then
    cp "$tmp/head.json" "$tmp/new.json"
    note="New service: every unignored finding must be fixed or ignored with an expiry."
  elif [ "$BASE_IMAGE" = "$IMAGE" ]; then
    note="Image unchanged by this PR: findings are tracked in the security issue, not gated here."
  else
    [ -s "$base_sarif" ] || fail_scan "$BASE_IMAGE"
    jq -c -f "$here/sarif-summary.jq" "$base_sarif" > "$tmp/base.json"
    jq -c --slurpfile b "$tmp/base.json" \
      'map(. as $h | select(any($b[0][]; .id == $h.id and .pkg == $h.pkg) | not))' "$tmp/head.json" > "$tmp/new.json"
    note="Compared with base image \`$BASE_IMAGE\`: findings marked **new** are regressions."
  fi
fi

jq -n --arg l "$LABEL" --arg i "$IMAGE" --arg b "$BASE_IMAGE" \
  --slurpfile f "$tmp/head.json" --slurpfile n "$tmp/new.json" \
  '{label: $l, image: $i, base_image: $b, error: false, findings: $f[0], new: $n[0]}' > "$out"

{
  printf '### %s (%s)\n\n' "$LABEL" "\`$IMAGE\`"
  [ -n "$note" ] && printf '%s\n\n' "$note"
  if [ "$(jq length "$tmp/head.json")" -eq 0 ]; then
    echo "No unignored HIGH/CRITICAL findings."
  else
    echo '| ID | Severity | Package | Installed | Fixed | |'
    echo '|---|---|---|---|---|---|'
    jq -r --slurpfile n "$tmp/new.json" '.[] | . as $h
      | "| \(.id) | \(.sev) | \(.pkg) | \(.ver) | \(if .fix == "" then "none" else .fix end) | \(
          if any($n[0][]; .id == $h.id and .pkg == $h.pkg) then "**new**" else "" end) |"' "$tmp/head.json"
  fi
  echo
} >> "$summary"

count=$(jq length "$tmp/new.json")
if [ "$count" -gt 0 ]; then
  echo "::error::$IMAGE adds $count unignored HIGH/CRITICAL finding(s). Fix them or add a justified .trivyignore entry with an exp: date."
  exit 1
fi

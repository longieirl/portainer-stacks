#!/usr/bin/env bash
# Fail when stacks would conflict at deploy time:
#   1. the same container_name is defined in more than one stack, or
#   2. a service uses network_mode "container:X" and X is not defined in its own stack.
# Rule 2 keeps VPN-routed services in the gluetun stack, so they are recreated with it.
# Usage: compose-guard.sh [stacks-dir]   (default: stacks)
set -euo pipefail

stacks_dir="${1:-stacks}"
fail=0
all_names=""

shopt -s nullglob
for file in "$stacks_dir"/*/docker-compose.yml "$stacks_dir"/*/compose.yaml; do
  stack="$(basename "$(dirname "$file")")"

  # Names defined in this stack: service keys and container_name values.
  local_names="$(yq -r '.services | to_entries[] | (.key, .value.container_name) | select(. != null)' "$file")"

  while read -r name; do
    [ -z "$name" ] && continue
    all_names+="$name $stack $file"$'\n'
  done < <(yq -r '.services[].container_name | select(. != null)' "$file")

  while IFS=$'\t' read -r service target; do
    [ -z "$service" ] && continue
    if ! grep -qxF -- "$target" <<<"$local_names"; then
      echo "::error file=$file::service '$service' uses network_mode container:$target, but '$target' is not in stack '$stack'. Move '$service' into the stack that defines '$target'."
      fail=1
    fi
  done < <(yq -r '.services | to_entries[] | select((.value.network_mode // "") | test("^container:")) | [.key, (.value.network_mode | sub("^container:"; ""))] | @tsv' "$file")
done

# A container_name seen in a second stack is a deploy-time name conflict.
dupes="$(awk 'NF { if ($1 in seen && seen[$1] != $2) printf "::error file=%s::container_name '\''%s'\'' is also defined in stack '\''%s'\''\n", $3, $1, seen[$1]; else seen[$1] = $2 }' <<<"$all_names")"
if [ -n "$dupes" ]; then
  echo "$dupes"
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "compose-guard: OK"
fi
exit "$fail"

#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Creates the four hosts of the platform comparison on Vultr, same plan, region
# and OS: cmp-temps, cmp-coolify, cmp-dokploy and cmp-loadgen, plus a throwaway
# SSH key. State lives in .state-compare/ (git-ignored), apart from the
# two-host harness's .state/, so neither can delete the other's machines.
# Needs VULTR_API_KEY. Undo with compare/destroy.sh.
export BENCH_STATE=${BENCH_STATE:-$(cd "$(dirname "$0")/.." && pwd)/.state-compare}
. "$(dirname "$0")/../scripts/lib.sh"
: "${VULTR_API_KEY:?set VULTR_API_KEY}"
ROLES=(temps coolify dokploy loadgen)

api() { # api METHOD PATH [JSON]
  local args=(-fsS -m 60 -X "$1" -H "Authorization: Bearer $VULTR_API_KEY" -H "Content-Type: application/json")
  [[ -n "${3:-}" ]] && args+=(--data "$3")
  curl "${args[@]}" "https://api.vultr.com/v2$2"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

[[ -f "$STATE/instances" ]] && die "$STATE/instances exists: destroy those hosts first (compare/destroy.sh)"
[[ -f "$SSH_KEY" ]] || ssh-keygen -q -t ed25519 -N '' -C temps-bench-compare -f "$SSH_KEY"
suffix=$(date -u +%Y%m%d%H%M%S)
key_id=$(api POST /ssh-keys "$(python3 -c 'import json,sys; print(json.dumps({"name": sys.argv[1], "ssh_key": open(sys.argv[2]).read().strip()}))' "cmp-bench-$suffix" "$SSH_KEY.pub")" | json 'd["ssh_key"]["id"]')
echo "$key_id" > "$STATE/ssh_key_id"
log "uploaded SSH key $key_id"

os_id=$(api GET '/os?per_page=500' | python3 -c '
import json, sys
ids = [o["id"] for o in json.load(sys.stdin)["os"] if o["name"] == sys.argv[1]]
print(ids[0] if ids else "")' "$VULTR_OS")
[[ -n "$os_id" ]] || die "no Vultr OS named '$VULTR_OS'"

touch "$STATE/instances"
for role in "${ROLES[@]}"; do
  body=$(python3 -c 'import json,sys; print(json.dumps({"region": sys.argv[1], "plan": sys.argv[2], "os_id": int(sys.argv[3]), "label": sys.argv[4], "hostname": sys.argv[4], "sshkey_id": [sys.argv[5]], "tags": ["temps-bench-compare"], "backups": "disabled"}))' \
    "$VULTR_REGION" "$VULTR_PLAN" "$os_id" "cmp-$role" "$key_id")
  id=$(api POST /instances "$body" | json 'd["instance"]["id"]')
  echo "$role $id" >> "$STATE/instances"
  log "created cmp-$role ($id): $VULTR_PLAN in $VULTR_REGION, os $os_id"
done

: > "$STATE/hosts.tmp"
while read -r role id; do
  for _ in $(seq 1 90); do
    read -r status power ip < <(api GET "/instances/$id" | json 'd["instance"]["status"]+" "+d["instance"]["power_status"]+" "+d["instance"]["main_ip"]')
    [[ "$status" == active && "$power" == running && "$ip" != 0.0.0.0 ]] && break
    sleep 10
  done
  [[ "$status" == active ]] || die "$role ($id) did not become active"
  echo "$role $ip" >> "$STATE/hosts.tmp"
done < "$STATE/instances"
mv "$STATE/hosts.tmp" "$STATE/hosts"

for role in "${ROLES[@]}"; do
  for _ in $(seq 1 60); do on "$role" true 2>/dev/null && break; sleep 5; done
  on "$role" true || die "cannot SSH to $role"
  on "$role" 'cloud-init status --wait >/dev/null 2>&1 || true'
  log "$role ready"
done

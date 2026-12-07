#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Creates the two benchmark hosts (target, loadgen) on Vultr with the same plan,
# region and OS, plus a throwaway SSH key, and writes .state/hosts.
# Needs VULTR_API_KEY in the environment. Undo with scripts/destroy-vultr.sh.
. "$(dirname "$0")/lib.sh"
: "${VULTR_API_KEY:?set VULTR_API_KEY (https://my.vultr.com/settings/#settingsapi)}"

api() { # api METHOD PATH [JSON]
  local args=(-fsS -m 60 -X "$1" -H "Authorization: Bearer $VULTR_API_KEY" -H "Content-Type: application/json")
  [[ -n "${3:-}" ]] && args+=(--data "$3")
  curl "${args[@]}" "https://api.vultr.com/v2$2"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

[[ -f "$STATE/instances" ]] && die "$STATE/instances exists: destroy those hosts first (scripts/destroy-vultr.sh)"

if [[ ! -f "$SSH_KEY" ]]; then
  ssh-keygen -q -t ed25519 -N '' -C temps-bench -f "$SSH_KEY"
fi
suffix=$(date -u +%Y%m%d%H%M%S)
key_id=$(api POST /ssh-keys "$(python3 -c 'import json,sys; print(json.dumps({"name": sys.argv[1], "ssh_key": open(sys.argv[2]).read().strip()}))' "temps-bench-$suffix" "$SSH_KEY.pub")" | json 'd["ssh_key"]["id"]')
echo "$key_id" > "$STATE/ssh_key_id"
log "uploaded SSH key $key_id"

os_id=$(api GET '/os?per_page=500' | python3 -c '
import json, sys
want = sys.argv[1]
ids = [o["id"] for o in json.load(sys.stdin)["os"] if o["name"] == want]
print(ids[0] if ids else "")' "$VULTR_OS")
[[ -n "$os_id" ]] || die "no Vultr OS named '$VULTR_OS' (GET /v2/os lists them)"

: > "$STATE/instances"
for role in target loadgen; do
  body=$(python3 -c 'import json,sys; print(json.dumps({"region": sys.argv[1], "plan": sys.argv[2], "os_id": int(sys.argv[3]), "label": sys.argv[4], "hostname": sys.argv[4], "sshkey_id": [sys.argv[5]], "tags": ["temps-bench"], "backups": "disabled"}))' \
    "$VULTR_REGION" "$VULTR_PLAN" "$os_id" "temps-bench-$role-$suffix" "$key_id")
  id=$(api POST /instances "$body" | json 'd["instance"]["id"]')
  echo "$role $id" >> "$STATE/instances"
  log "created $role ($id): $VULTR_PLAN in $VULTR_REGION"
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

for role in target loadgen; do
  for _ in $(seq 1 60); do on "$role" true 2>/dev/null && break; sleep 5; done
  on "$role" true || die "cannot SSH to $role"
  # Wait for first-boot package activity to finish before anything is measured.
  on "$role" 'cloud-init status --wait >/dev/null 2>&1 || true'
  log "$role ready at $(host_ip "$role")"
done

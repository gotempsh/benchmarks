#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Deletes exactly the hosts and SSH key provision-vultr.sh created (the IDs in
# .state/), nothing else on the account.
. "$(dirname "$0")/lib.sh"
: "${VULTR_API_KEY:?set VULTR_API_KEY}"

del() { curl -fsS -m 60 -X DELETE -H "Authorization: Bearer $VULTR_API_KEY" "https://api.vultr.com/v2$1"; }

if [[ -f "$STATE/instances" ]]; then
  while read -r role id; do
    del "/instances/$id" && log "deleted $role ($id)"
  done < "$STATE/instances"
  rm -f "$STATE/instances" "$STATE/hosts" "$STATE/known_hosts"
fi
if [[ -f "$STATE/ssh_key_id" ]]; then
  del "/ssh-keys/$(cat "$STATE/ssh_key_id")" && log "deleted SSH key"
  rm -f "$STATE/ssh_key_id"
fi

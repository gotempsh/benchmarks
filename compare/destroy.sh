#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Deletes exactly the hosts and SSH key compare/provision.sh created (the IDs in
# .state-compare/), nothing else on the account. Retries, and keeps an ID in the
# state until the API confirms it is gone; exits non-zero if anything is left.
. "$(dirname "$0")/common.sh"
: "${VULTR_API_KEY:?set VULTR_API_KEY}"

status_of() { curl -s -m 60 -o /dev/null -w '%{http_code}' -X "$1" -H "Authorization: Bearer $VULTR_API_KEY" "https://api.vultr.com/v2$2" || true; }
remove() { # <api path>: 0 once the API says it no longer exists
  local i
  for i in $(seq 1 30); do
    status_of DELETE "$1" >/dev/null
    sleep 2
    [[ "$(status_of GET "$1")" == 404 ]] && return 0
    sleep 8
  done
  return 1
}

left=0
if [[ -f "$STATE/instances" ]]; then
  : > "$STATE/instances.left"
  while read -r role id; do
    if remove "/instances/$id"; then log "deleted cmp-$role ($id)"
    else log "NOT deleted: cmp-$role ($id)"; echo "$role $id" >> "$STATE/instances.left"; left=1; fi
  done < "$STATE/instances"
  if [[ -s "$STATE/instances.left" ]]; then mv "$STATE/instances.left" "$STATE/instances"
  else rm -f "$STATE/instances" "$STATE/instances.left" "$STATE/hosts" "$STATE/known_hosts" "$STATE"/apphost-*; fi
fi
if [[ -f "$STATE/ssh_key_id" ]]; then
  key=$(cat "$STATE/ssh_key_id")
  if remove "/ssh-keys/$key"; then log "deleted SSH key $key"; rm -f "$STATE/ssh_key_id" "$SSH_KEY" "$SSH_KEY.pub"
  else log "NOT deleted: SSH key $key"; left=1; fi
fi
[[ $left == 0 ]] || die "some resources remain: run compare/destroy.sh again or delete them in the Vultr console"

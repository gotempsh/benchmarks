# shellcheck shell=bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Shared helpers, sourced by every script. State (SSH key, host IPs, instance
# IDs) lives in .state/, which is git-ignored.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
STATE=${BENCH_STATE:-$ROOT/.state}
mkdir -p "$STATE"
if [[ -f "$ROOT/bench.env" ]]; then
  # shellcheck disable=SC1091
  . "$ROOT/bench.env"
else
  # shellcheck disable=SC1091
  . "$ROOT/bench.env.example"
fi
SSH_KEY=${SSH_KEY:-$STATE/id_ed25519}

log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >&2; }
die() { log "error: $*"; exit 1; }

# host_ip <target|loadgen>: from .state/hosts ("<role> <ip>" per line).
host_ip() {
  [[ -f "$STATE/hosts" ]] || die "no $STATE/hosts: run ./bench.sh provision, or write it yourself (see README)"
  local ip
  ip=$(awk -v r="$1" '$1==r{print $2}' "$STATE/hosts")
  [[ -n "$ip" ]] || die "no '$1' line in $STATE/hosts"
  printf '%s' "$ip"
}

# Works with macOS's bash 3.2 (no mapfile, no associative arrays).
SSH_OPTS=(-i "$SSH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new
  -o "UserKnownHostsFile=$STATE/known_hosts" -o ConnectTimeout=10 -o ServerAliveInterval=30)

# on <role> <command...>: run a command as root on a host.
on() {
  local role=$1; shift
  ssh "${SSH_OPTS[@]}" "root@$(host_ip "$role")" "$@"
}

# push <role> <local path> <remote path>
push() {
  scp -q -r "${SSH_OPTS[@]}" "$2" "root@$(host_ip "$1"):$3"
}

# The hostname Temps gives the app's production environment in quick mode.
app_host() { printf 'bench-production.%s.sslip.io' "$(host_ip target)"; }

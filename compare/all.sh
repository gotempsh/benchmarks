#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: VULTR_API_KEY=... compare/all.sh [rounds]
#
# The whole comparison, end to end: creates four Vultr hosts and a temporary
# SSH key, installs the three platforms with their official installers at the
# versions in versions.env, deploys the same image on each, runs the rounds,
# writes the report, and deletes everything it created (also when a step
# fails or you interrupt it; KEEP=1 keeps the hosts).
. "$(dirname "$0")/common.sh"
: "${VULTR_API_KEY:?set VULTR_API_KEY (https://my.vultr.com/settings/#settingsapi)}"
# Before the cleanup trap: never delete hosts this invocation did not create.
[[ ! -f "$STATE/instances" ]] || die "hosts from an earlier run exist: delete them with compare/destroy.sh first"
if [[ "${KEEP:-0}" != 1 ]]; then
  trap '"$HERE/destroy.sh"' EXIT
  trap 'exit 130' INT TERM
fi
"$HERE/provision.sh"
"$HERE/prepare-hosts.sh"
"$ROOT/scripts/setup-loadgen.sh"
push loadgen "$HERE/idle_conns.py" /root/bench/idle_conns.py
pids=()
for p in temps coolify dokploy; do "$HERE/setup-$p.sh" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid" || die "a platform install failed (see above)"; done
"$HERE/image.sh"
for p in temps coolify dokploy; do "$HERE/deploy-$p.sh"; done
out="$ROOT/results/$(date -u +%Y-%m-%d-%H%M)-platform-comparison"
"$HERE/run.sh" "$out" "${1:-$ROUNDS}"
log "results in $out"

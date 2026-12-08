#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: settle.sh <run dir> [quiet minutes (default 10)]
#
# Long-idle memory. A round restarts the proxy, which for Temps is the whole
# control plane, while Coolify's and Dokploy's control planes keep running; so
# once per Temps build, restart it, leave every host untouched for the given
# time and snapshot all three together into <run dir>/settled/<platform>.json.
. "$(dirname "$0")/common.sh"
out=${1:?usage: settle.sh <run dir> [minutes]}/settled; minutes=${2:-10}
mkdir -p "$out"
for build in $(temps_variants); do
  on temps "set -e; bin=\$(cat /root/bench/temps-bin-path)
    systemctl stop temps; cp --remove-destination /root/bins/temps-$build \"\$bin\"; systemctl start temps"
  wait_200 temps
  log "settling $minutes min with Temps $build"
  sleep $((minutes * 60))
  on temps "python3 /root/bench/platform_mem.py $(platform_units temps)" > "$out/$(variant_dir "$build").json"
  for role in coolify dokploy; do
    on "$role" "python3 /root/bench/platform_mem.py $(platform_units "$role")" > "$out/$role.$build.json"
  done
done
log "settled snapshots in $out"

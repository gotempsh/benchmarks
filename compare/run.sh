#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: run.sh <output dir> [rounds (default $ROUNDS)]
#
# Alternates the platforms within each round, so a slow patch of the shared
# VPS hits all of them rather than one: Temps, Coolify, [second Temps build,]
# Dokploy. With two Temps builds both run on the same host, alternating.
. "$(dirname "$0")/common.sh"
out=${1:?usage: run.sh <output dir> [rounds]}; rounds=${2:-$ROUNDS}
mkdir -p "$out"
"$HERE/meta.sh" > "$out/meta.json"
variants=($(temps_variants))
for r in $(seq 1 "$rounds"); do
  "$HERE/measure.sh" temps "$out/$(variant_dir "${variants[0]}")/r$r" "${variants[0]}"
  "$HERE/measure.sh" coolify "$out/coolify/r$r"
  for v in "${variants[@]:1}"; do
    "$HERE/measure.sh" temps "$out/$(variant_dir "$v")/r$r" "$v"
  done
  "$HERE/measure.sh" dokploy "$out/dokploy/r$r"
done
"$HERE/settle.sh" "$out"
python3 "$HERE/summarize.py" "$out" > "$out/tables.md"
python3 "$HERE/summarize.py" --results "$out" > "$out/results.json"
log "done: $out/tables.md and $out/results.json"

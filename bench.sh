#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage:
#   ./bench.sh all [config ...]     provision, set up, run, report, destroy (KEEP=1 keeps the hosts)
#   ./bench.sh provision            create the two Vultr hosts            (needs VULTR_API_KEY)
#   ./bench.sh setup                install Temps + the app, and oha
#   ./bench.sh run [config ...]     run the suite once per configuration -> results/<UTC date>-<time>/<config>/
#   ./bench.sh report <run dir>     markdown tables for a run directory
#   ./bench.sh destroy              delete the hosts and SSH key provision created
#
# Configurations (default: all four):
#   timescaledb-proxy-on    access log in TimescaleDB, Docker's userland proxy on (Docker's default)
#   timescaledb-proxy-off   access log in TimescaleDB, userland proxy off
#   clickhouse-proxy-on     access log in the installer's ClickHouse, userland proxy on
#   clickhouse-proxy-off    access log in ClickHouse, userland proxy off
#
# Bring your own hosts: skip provision and write .state/hosts ("target <ip>" and
# "loadgen <ip>" lines) plus SSH_KEY=<path> for root access to both.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/scripts/lib.sh"

ALL_CONFIGS=(timescaledb-proxy-on timescaledb-proxy-off clickhouse-proxy-on clickhouse-proxy-off)

run_configs() {
  local configs=("$@")
  [[ ${#configs[@]} -gt 0 ]] || configs=("${ALL_CONFIGS[@]}")
  local dir; dir="$ROOT/results/$(date -u +%Y-%m-%d-%H%M)"
  mkdir -p "$dir"
  for c in "${configs[@]}"; do
    case "$c" in
      timescaledb-proxy-on) "$here/scripts/configure-target.sh" timescaledb userland-proxy-on ;;
      timescaledb-proxy-off) "$here/scripts/configure-target.sh" timescaledb userland-proxy-off ;;
      clickhouse-proxy-on) "$here/scripts/configure-target.sh" clickhouse userland-proxy-on ;;
      clickhouse-proxy-off) "$here/scripts/configure-target.sh" clickhouse userland-proxy-off ;;
      *) die "unknown configuration $c" ;;
    esac
    sleep 30   # let the restarted services settle before measuring
    log "== $c"
    "$here/scripts/run-suite.sh" "$dir/$c"
  done
  report "$dir" > "$dir/README.md"
  log "results in $dir (summary: $dir/README.md)"
}

report() {
  local dir=$1
  local subdirs=()
  for c in "$dir"/*/; do [[ -f "$c/meta.json" ]] && subdirs+=("$c"); done
  [[ ${#subdirs[@]} -gt 0 ]] || die "no results under $dir"
  echo "# Results $(basename "$dir")"
  echo
  echo "Produced by \`./bench.sh run\`. Raw oha reports and resource samples are next to this file."
  echo
  echo "## Side by side"
  echo
  for t in fixed-1000 fixed-2000 sat-1 enc-gzip enc-zstd; do
    python3 "$here/scripts/summarize.py" --compare "$t" "${subdirs[@]}"
  done
  echo "## Per configuration"
  echo
  python3 "$here/scripts/summarize.py" "${subdirs[@]}"
}

cmd=${1:-}; shift || true
case "$cmd" in
  provision) "$here/scripts/provision-vultr.sh" ;;
  setup) "$here/scripts/setup-target.sh"; "$here/scripts/setup-loadgen.sh" ;;
  run) run_configs "$@" ;;
  report) report "${1:?usage: ./bench.sh report <run dir>}" ;;
  destroy) "$here/scripts/destroy-vultr.sh" ;;
  all)
    [[ ! -f "$STATE/instances" ]] || die "hosts from an earlier run still exist: ./bench.sh destroy, or use run"
    # Set before provisioning, so a half-created pair of hosts is deleted too.
    [[ "${KEEP:-0}" == 1 ]] || trap '"$here/scripts/destroy-vultr.sh"' EXIT
    "$here/scripts/provision-vultr.sh"
    "$here/scripts/setup-target.sh"
    "$here/scripts/setup-loadgen.sh"
    run_configs "$@"
    ;;
  *) sed -n '4,22p' "$0"; exit 2 ;;
esac

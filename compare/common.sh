# shellcheck shell=bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Sourced by the compare/ scripts: the harness helpers (scripts/lib.sh) with
# this comparison's own state directory, and what differs per platform.
export BENCH_STATE=${BENCH_STATE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.state-compare}
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib.sh"
HERE=$ROOT/compare
# shellcheck disable=SC1091
. "$HERE/versions.env"

# The Temps builds measured: the installed release, or each of TEMPS_BINARIES.
temps_variants() {
  if [[ -z "$TEMPS_BINARIES" ]]; then echo release; return; fi
  local e
  for e in $TEMPS_BINARIES; do echo "${e%%=*}"; done
}
# Result directory of a Temps variant: temps, or temps-<name>.
variant_dir() { if [[ "$1" == release ]]; then echo temps; else echo "temps-$1"; fi; }

# The hostname each platform routes to the app; setup writes it.
app_host_of() { cat "$STATE/apphost-$1"; }

# The process that terminates client connections on each platform.
proxy_selector() {
  case "$1" in
    temps) printf 'pid:%s' "$(on temps 'systemctl show -p MainPID --value temps')" ;;
    coolify|dokploy) printf 'comm:traefik' ;;
  esac
}

# systemd units that belong to the platform (Docker's are listed separately).
platform_units() {
  case "$1" in
    temps) echo "temps.service docker.service containerd.service" ;;
    *) echo "docker.service containerd.service" ;;
  esac
}

# wait_200 <role>: until the app answers 200 through the platform's proxy,
# from the load generator, as the tests reach it.
wait_200() {
  local ip host
  ip=$(host_ip "$1"); host=$(app_host_of "$1")
  on loadgen "for i in \$(seq 1 120); do c=\$(curl -s -m 5 -o /dev/null -w '%{http_code}' -H 'Host: $host' http://$ip/); [ \"\$c\" = 200 ] && exit 0; sleep 2; done; exit 1" \
    || die "$1: the app did not answer 200 through the platform at http://$host/"
}

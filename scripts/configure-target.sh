#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: configure-target.sh <timescaledb|clickhouse> <userland-proxy-on|userland-proxy-off>
#
# Access-log backend. The installer (with every prompt at its default)
# provisions a ClickHouse container and points Temps at it through
# TEMPS_CLICKHOUSE_* in /etc/temps/temps.env. "timescaledb" removes those
# variables and stops the container, so Temps keeps its logs in the bundled
# TimescaleDB, the built-in backend. The installer's original file is kept as
# temps.env.installer and restored for "clickhouse".
#
# Docker's userland proxy. On is Docker's default: a docker-proxy process
# relays each published port. Off lets the kernel forward instead.
. "$(dirname "$0")/lib.sh"
backend=${1:?usage: configure-target.sh <timescaledb|clickhouse> <userland-proxy-on|userland-proxy-off>}
proxy=${2:?usage: configure-target.sh <timescaledb|clickhouse> <userland-proxy-on|userland-proxy-off>}
case "$proxy" in userland-proxy-on) want=True ;; userland-proxy-off) want=False ;; *) die "bad proxy mode $proxy" ;; esac
case "$backend" in timescaledb|clickhouse) ;; *) die "bad backend $backend" ;; esac

on target "set -e
  python3 - <<'EOF' && { systemctl restart docker; sleep 15; echo 'docker restarted'; } || true
import json, os, sys
p = '/etc/docker/daemon.json'
d = json.load(open(p)) if os.path.exists(p) else {}
if d.get('userland-proxy', True) == $want:
    sys.exit(1)
d['userland-proxy'] = $want
json.dump(d, open(p, 'w'), indent=2)
EOF
  [ -f /etc/temps/temps.env.installer ] || cp -p /etc/temps/temps.env /etc/temps/temps.env.installer
  cp -p /etc/temps/temps.env.installer /etc/temps/temps.env
  if [ $backend = timescaledb ]; then
    sed -i '/^TEMPS_CLICKHOUSE_/d' /etc/temps/temps.env
    docker stop temps-clickhouse >/dev/null 2>&1 || true
  else
    grep -q '^TEMPS_CLICKHOUSE_URL=' /etc/temps/temps.env || { echo 'the installer did not configure ClickHouse' >&2; exit 1; }
    docker start temps-clickhouse >/dev/null
  fi
  systemctl restart temps"

host=$(app_host)
on target "for i in \$(seq 1 120); do c=\$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: $host' http://127.0.0.1/); [ \"\$c\" = 200 ] && exit 0; sleep 2; done; exit 1" \
  || die "app did not answer 200 after reconfiguring"
on target "journalctl -u temps --since '-3min' -o cat | grep -m1 -E 'log line index ready|proxy log' || true"
log "target configured: $backend, $proxy"

#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: run-suite.sh <output dir> [test ...]
#
# Runs load tests from the load generator against the app through Temps and
# writes, per test: <test>.oha.json (oha's JSON report), <test>.target.json and
# <test>.loadgen.json (CPU/memory samples), <test>.log.json (access-log rows
# Temps stored for the run's time window). meta.json records what was measured.
#
# Tests (all keep 1,000 connections open; latency in fixed-rate runs is
# corrected for coordinated omission):
#   fixed-1000  1,000 req/s for 30 s        browser Accept-Encoding
#   fixed-2000  2,000 req/s for 30 s        browser Accept-Encoding
#   sat-1/2     as fast as possible, 60 s   browser Accept-Encoding (two runs)
#   enc-identity / enc-gzip / enc-br / enc-zstd
#               as fast as possible, 60 s, a client that accepts only that encoding
. "$(dirname "$0")/lib.sh"
out=${1:?usage: run-suite.sh <output dir> [test ...]}; shift
tests=("$@")
[[ ${#tests[@]} -gt 0 ]] || tests=(fixed-1000 fixed-2000 sat-1 sat-2 enc-identity enc-gzip enc-br enc-zstd)
mkdir -p "$out"

ip=$(host_ip target); host=$(app_host)
BROWSER="gzip, deflate, br, zstd"   # what current Chrome and Firefox send

accept_for() {
  case "$1" in
    enc-identity) echo identity ;;
    enc-gzip) echo gzip ;;
    enc-br) echo br ;;
    enc-zstd) echo zstd ;;
    *) echo "$BROWSER" ;;
  esac
}

# The encoding Temps actually serves for each Accept-Encoding the suite sends.
served=$(on loadgen "for ae in '$BROWSER' identity gzip br zstd; do
  e=\$(curl -s -o /dev/null -D - -H \"Accept-Encoding: \$ae\" -H 'Host: $host' http://$ip/ | tr -d '\r' | awk -F': ' 'tolower(\$1)==\"content-encoding\"{print \$2}')
  printf '%s=%s\n' \"\$ae\" \"\${e:-identity}\"; done")

on target "python3 - <<'EOF'
import json, os, platform, subprocess
def sh(c):
    return subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
env = open('/etc/temps/temps.env').read()
d = json.load(open('/etc/docker/daemon.json')) if os.path.exists('/etc/docker/daemon.json') else {}
print(json.dumps({
    'temps_version': sh('/root/.temps/bin/temps --version'),
    'installer_sha256': sh('cut -d\" \" -f1 /root/deploy.sh.sha256'),
    'access_log_backend': 'clickhouse' if 'TEMPS_CLICKHOUSE_URL=' in env else 'timescaledb',
    'docker_userland_proxy': d.get('userland-proxy', True),
    'docker_version': sh('docker version --format {{.Server.Version}}'),
    'kernel': platform.release(),
    'os': sh('. /etc/os-release; echo \$PRETTY_NAME'),
    'cpu_model': sh(\"lscpu | sed -n 's/^Model name: *//p'\"),
    'vcpus': os.cpu_count(),
    'mem_mb': int(sh(\"awk '/MemTotal/{print \$2}' /proc/meminfo\")) // 1024,
}))
EOF" > "$out/target-meta.json"
python3 - "$out" "$served" <<EOF
import json, sys
out, served = sys.argv[1], sys.argv[2]
meta = json.load(open(f"{out}/target-meta.json"))
meta.update({
    "vultr_region": "$VULTR_REGION", "vultr_plan": "$VULTR_PLAN",
    "oha_version": "$OHA_VERSION", "tests": "${tests[*]}".split(),
    "served_encoding": dict(l.split("=", 1) for l in served.splitlines() if "=" in l),
})
json.dump(meta, open(f"{out}/meta.json", "w"), indent=2)
EOF
rm -f "$out/target-meta.json"
log "meta: $(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["temps_version"], "|", m["access_log_backend"], "| userland-proxy", m["docker_userland_proxy"], "|", m["served_encoding"])' "$out/meta.json")"

count_log_rows() { # <from> <to> (UTC, target clock)
  on target "set -a; . /etc/temps/temps.env; set +a
    if [ -n \"\${TEMPS_CLICKHOUSE_URL:-}\" ]; then
      curl -fsS -u \"\$TEMPS_CLICKHOUSE_USER:\$TEMPS_CLICKHOUSE_PASSWORD\" \"\$TEMPS_CLICKHOUSE_URL/?database=\$TEMPS_CLICKHOUSE_DATABASE\" \
        --data-binary \"SELECT count() FROM proxy_logs WHERE host = '$host' AND timestamp >= parseDateTime64BestEffort('$1') AND timestamp < parseDateTime64BestEffort('$2')\"
    else
      docker exec temps-timescaledb psql -U temps -d temps -At -c \"SELECT count(*) FROM proxy_logs WHERE host = '$host' AND timestamp >= '$1' AND timestamp < '$2'\"
    fi" 2>/dev/null || echo null
}

run() { # <name> <duration s> <oha args...>
  local name=$1 dur=$2; shift 2
  local accept; accept=$(accept_for "$name")
  local pid; pid=$(on target 'systemctl show -p MainPID --value temps')
  local t0 t1
  t0=$(on target 'date -u +%Y-%m-%dT%H:%M:%S.%3NZ')
  on target "python3 /root/bench/sampler.py $((dur - 2)) temps=pid:$pid postgres=comm:postgres clickhouse=comm:clickhouse-serv docker-proxy=comm:docker-proxy 'backend=cmd:node /app/server.js'" > "$out/$name.target.json" &
  local s1=$!
  on loadgen "python3 /root/bench/sampler.py $((dur - 2)) oha=comm:oha" > "$out/$name.loadgen.json" &
  local s2=$!
  on loadgen "ulimit -n 1048576; oha -z ${dur}s -c 1000 $* -w -t 20s --no-tui --output-format json -H 'Accept-Encoding: $accept' -H 'Host: $host' http://$ip/" > "$out/$name.oha.json" 2>/dev/null
  wait $s1 $s2
  t1=$(on target 'date -u +%Y-%m-%dT%H:%M:%S.%3NZ')
  # Temps stamps an access-log row when its batch is written (up to its 5 s
  # flush interval after the request), so count from the start of the test up
  # to now, after the last batch is in. No other traffic reaches the app.
  sleep 20
  local tc; tc=$(on target 'date -u +%Y-%m-%dT%H:%M:%S.%3NZ')
  printf '{"from": "%s", "load_end": "%s", "to": "%s", "rows": %s}\n' "$t0" "$t1" "$tc" "$(count_log_rows "$t0" "$tc")" > "$out/$name.log.json"
  python3 "$ROOT/scripts/summarize.py" --one "$out" "$name" >&2
  sleep 10   # cool down between runs
}

log "warm-up: 10 s at 200 connections"
on loadgen "ulimit -n 1048576; oha -z 10s -c 200 --no-tui -H 'Host: $host' http://$ip/ >/dev/null"
sleep 10
for t in "${tests[@]}"; do
  case "$t" in
    fixed-1000) run "$t" 30 -q 1000 --latency-correction ;;
    fixed-2000) run "$t" 30 -q 2000 --latency-correction ;;
    sat-1|sat-2|enc-identity|enc-gzip|enc-br|enc-zstd) run "$t" 60 ;;
    *) die "unknown test $t" ;;
  esac
done

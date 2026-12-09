#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# usage: measure.sh <role: temps|coolify|dokploy> <output dir> [temps build: release|<name in TEMPS_BINARIES>]
#
# One round on one platform:
#   1. restart the proxy (Temps: install the requested build and restart the
#      service; Coolify and Dokploy: restart their Traefik container), so every
#      round starts from a freshly started proxy, then 60 s idle;
#   2. idle.json: memory of every container and platform unit (platform_mem.py);
#   3. conns.json: the proxy's private memory before, while and after the load
#      generator holds 1,000 idle keep-alive connections through it;
#   4. a 10 s warm-up, then the load tests (1,000 connections each):
#        sat-identity  as fast as possible, 60 s, Accept-Encoding: identity
#        sat-gzip      as fast as possible, 60 s, Accept-Encoding: gzip
#        fixed-1000    1,000 req/s, 30 s, identity, latency corrected for
#                      coordinated omission
#        fixed-2000    2,000 req/s, 30 s, identity, corrected
#      each with <test>.oha.json, <test>.target.json (CPU and memory samples of
#      the proxy, docker-proxy, the platform's databases and the app, once a
#      second) and <test>.loadgen.json; load.json is a platform_mem.py snapshot
#      40 s into sat-identity;
#   5. after.json: platform_mem.py again after 30 s idle.
. "$(dirname "$0")/common.sh"
role=${1:?usage: measure.sh <role> <out> [build]}; out=${2:?usage: measure.sh <role> <out> [build]}; build=${3:-}
mkdir -p "$out"
ip=$(host_ip "$role"); host=$(app_host_of "$role")

case "$role" in
  temps)
    [[ -n "$build" ]] || die "temps needs a build: release or a name in TEMPS_BINARIES"
    on temps "set -e; bin=\$(cat /root/bench/temps-bin-path)
      systemctl stop temps; cp --remove-destination /root/bins/temps-$build \"\$bin\"; systemctl start temps
      \"\$bin\" --version" > "$out/version.txt" ;;
  coolify) on coolify 'docker restart coolify-proxy >/dev/null' ;;
  dokploy) on dokploy 'docker restart dokploy-traefik >/dev/null' ;;
esac
wait_200 "$role"
log "$role${build:+ ($build)}: proxy restarted, app answers; 60 s idle"
sleep 60

units=$(platform_units "$role")

# A restart of the proxy or of the Docker engine during a test (a package
# update, a crash) invalidates it: refused connections, a proxy with no memory.
# Note both before the first test and compare after every test; abort on a change.
case "$role" in
  temps) pidcmd='systemctl show -p MainPID --value temps' ;;
  *) pidcmd='pgrep -o -x traefik' ;;
esac
guard() {
  on "$role" "pid=\$($pidcmd); echo \"\$(awk '{print \$22}' /proc/\$pid/stat) \$(systemctl show -p InvocationID --value docker.service) \$(systemctl show -p InvocationID --value containerd.service)\""
}
guard0=$(guard)
on "$role" "python3 /root/bench/platform_mem.py $units" > "$out/idle.json"

proxy=$(proxy_selector "$role")
probe="python3 /root/bench/mem_kb.py 80 proxy=$proxy docker-proxy=comm:docker-proxy"
before=$(on "$role" "$probe")
on loadgen "ulimit -n 1048576; python3 /root/bench/idle_conns.py $ip $host 1000 25" > "$out/conns-client.json" &
cpid=$!
sleep 15
during=$(on "$role" "$probe")
wait $cpid
sleep 5
after=$(on "$role" "$probe")
printf '{"before": %s, "during": %s, "after": %s, "client": %s}\n' "$before" "$during" "$after" "$(cat "$out/conns-client.json")" > "$out/conns.json"
rm -f "$out/conns-client.json"
sleep 10

groups="proxy=$proxy docker-proxy=comm:docker-proxy postgres=comm:postgres clickhouse=comm:clickhouse-serv redis=comm:redis-server 'backend=cmd:node /app/server.js'"

test_run() { # <name> <duration s> <accept-encoding> <oha args...>
  local name=$1 dur=$2 ae=$3; shift 3
  on "$role" "python3 /root/bench/sampler.py $((dur - 2)) $groups" > "$out/$name.target.json" &
  local s1=$!
  on loadgen "python3 /root/bench/sampler.py $((dur - 2)) oha=comm:oha" > "$out/$name.loadgen.json" &
  local s2=$! s3=
  if [[ "$name" == sat-identity ]]; then
    (sleep 40; on "$role" "python3 /root/bench/platform_mem.py $units" > "$out/load.json") &
    s3=$!
  fi
  on loadgen "ulimit -n 1048576; oha -z ${dur}s -c 1000 $* -w -t 20s --no-tui --output-format json -H 'Accept-Encoding: $ae' -H 'Host: $host' http://$ip/" > "$out/$name.oha.json" 2>/dev/null
  wait $s1 $s2 ${s3:+$s3}
  [[ "$(guard)" == "$guard0" ]] || die "$role: the proxy or the Docker engine restarted during $name: this round is invalid (see the host's journal)"
  python3 "$HERE/summarize.py" --one "$out" "$name" >&2
  sleep 10
}

on loadgen "ulimit -n 1048576; oha -z 10s -c 200 --no-tui -H 'Accept-Encoding: identity' -H 'Host: $host' http://$ip/ >/dev/null"
sleep 10
test_run sat-identity 60 identity
test_run sat-gzip 60 gzip
test_run fixed-1000 30 identity -q 1000 --latency-correction
test_run fixed-2000 30 identity -q 2000 --latency-correction
sleep 20
on "$role" "python3 /root/bench/platform_mem.py $units" > "$out/after.json"
log "$role${build:+ ($build)}: round done -> $out"

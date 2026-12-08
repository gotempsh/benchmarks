#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Installs Temps on the target with the official installer exactly as a user
# would (quick mode, every prompt at its default), optionally replaces the
# binary with TEMPS_BINARY, then builds app/ on the host and deploys it as a
# project through Temps' API, from a registry bound to 127.0.0.1:5000 (Temps
# pulls an image reference like any other; the API does not deploy an image
# that only exists in the local Docker daemon). Also opens ports 80 and 443 to
# the load generator in the host firewall, which the Vultr image closes.
. "$(dirname "$0")/lib.sh"

ip=$(host_ip target)
log "installing Temps on $ip ($TEMPS_CHANNEL${TEMPS_VERSION:+ $TEMPS_VERSION})"
on target "set -e
  curl -fsSL -m 120 https://temps.sh/deploy.sh -o /root/deploy.sh
  sha256sum /root/deploy.sh > /root/deploy.sh.sha256
  bash /root/deploy.sh --mode quick --tls-mode external --channel $TEMPS_CHANNEL \
    ${TEMPS_VERSION:+--version $TEMPS_VERSION} --email bench@example.com --no-telemetry --yes \
    > /root/temps-install.log 2>&1 || { tail -40 /root/temps-install.log; exit 1; }
  systemctl is-active temps"

if [[ -n "${TEMPS_BINARY:-}" ]]; then
  [[ -f "$TEMPS_BINARY" ]] || die "TEMPS_BINARY=$TEMPS_BINARY does not exist"
  log "installing $TEMPS_BINARY over the release"
  push target "$TEMPS_BINARY" /root/temps-custom
  on target 'set -e; chmod +x /root/temps-custom; /root/temps-custom --version
    systemctl stop temps; cp --remove-destination /root/temps-custom /root/.temps/bin/temps; systemctl start temps'
fi

on target "mkdir -p /root/bench"
push target "$ROOT/app" /root/bench/app
push target "$ROOT/scripts/sampler.py" /root/bench/sampler.py

log "building the app image and deploying it as project 'bench'"
on target 'set -e
  docker build -q -t localhost:5000/bench-app:1 /root/bench/app >/dev/null
  docker inspect bench-registry >/dev/null 2>&1 || docker run -d --name bench-registry --restart unless-stopped -p 127.0.0.1:5000:5000 registry:2.8.3 >/dev/null
  for _ in $(seq 1 30); do curl -fs -o /dev/null http://127.0.0.1:5000/v2/ && break; sleep 1; done
  docker push -q localhost:5000/bench-app:1 >/dev/null
  S=/root/.temps/.wizard-state
  API=http://127.0.0.1:$(cat $S/console_port)/api
  AUTH="Authorization: Bearer $(cat $S/api_key)"
  for _ in $(seq 1 60); do curl -fsS -o /dev/null -H "$AUTH" $API/projects && break; sleep 2; done
  pid=$(curl -fsS -H "$AUTH" $API/projects/by-slug/bench 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin)[\"id\"])" || true)
  if [ -z "$pid" ]; then
    pid=$(curl -fsS -H "$AUTH" -H "Content-Type: application/json" -X POST $API/projects \
      -d "{\"name\":\"bench\",\"directory\":\".\",\"main_branch\":\"main\",\"preset\":\"dockerfile\",\"source_type\":\"docker_image\",\"automatic_deploy\":false,\"storage_service_ids\":[]}" \
      | python3 -c "import json,sys; print(json.load(sys.stdin)[\"id\"])")
  fi
  eid=$(curl -fsS -H "$AUTH" $API/projects/$pid/environments | python3 -c "import json,sys; print([e[\"id\"] for e in json.load(sys.stdin) if e[\"name\"]==\"production\"][0])")
  curl -fsS -o /dev/null -H "$AUTH" -H "Content-Type: application/json" -X POST \
    $API/projects/$pid/environments/$eid/deploy/image -d "{\"image_ref\":\"localhost:5000/bench-app:1\"}"'

lg=$(host_ip loadgen)
on target "if command -v ufw >/dev/null && ufw status | grep -q '^Status: active'; then ufw allow proto tcp from $lg to any port 80,443 >/dev/null; fi"

host=$(app_host)
on target "for i in \$(seq 1 120); do c=\$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: $host' http://127.0.0.1/); [ \"\$c\" = 200 ] && exit 0; sleep 5; done; echo 'app never answered 200 through Temps' >&2; exit 1"
log "target ready: http://$host/ answers 200 through Temps"

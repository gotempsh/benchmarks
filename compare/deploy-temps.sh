#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Deploys localhost:5000/bench-app:1 on Temps as project "bench" through the
# API, with the key the installer left for the admin, and waits until the
# production environment answers 200 through the Temps proxy.
. "$(dirname "$0")/common.sh"
ip=$(host_ip temps)
on temps 'set -e
  S=/root/.temps/.wizard-state
  API=http://127.0.0.1:$(cat $S/console_port)/api
  AUTH="Authorization: Bearer $(cat $S/api_key)"
  for _ in $(seq 1 60); do curl -fsS -o /dev/null -H "$AUTH" $API/projects && break; sleep 2; done
  pid=$(curl -fsS -H "$AUTH" $API/projects/by-slug/bench 2>/dev/null | python3 -c "import json,sys; print(json.load(sys.stdin)[\"id\"])" 2>/dev/null || true)
  if [ -z "$pid" ]; then
    pid=$(curl -fsS -H "$AUTH" -H "Content-Type: application/json" -X POST $API/projects \
      -d "{\"name\":\"bench\",\"directory\":\".\",\"main_branch\":\"main\",\"preset\":\"dockerfile\",\"source_type\":\"docker_image\",\"automatic_deploy\":false,\"storage_service_ids\":[]}" \
      | python3 -c "import json,sys; print(json.load(sys.stdin)[\"id\"])")
  fi
  eid=$(curl -fsS -H "$AUTH" $API/projects/$pid/environments | python3 -c "import json,sys; print([e[\"id\"] for e in json.load(sys.stdin) if e[\"name\"]==\"production\"][0])")
  curl -fsS -o /dev/null -H "$AUTH" -H "Content-Type: application/json" -X POST \
    $API/projects/$pid/environments/$eid/deploy/image -d "{\"image_ref\":\"localhost:5000/bench-app:1\"}"'
echo "bench-production.$ip.sslip.io" > "$STATE/apphost-temps"
wait_200 temps
log "temps: http://$(app_host_of temps)/ answers 200"

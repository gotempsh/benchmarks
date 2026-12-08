#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Deploys localhost:5000/bench-app:1 on Coolify as a "Docker image" application
# through its API, on the localhost server, with the plain-HTTP domain
# http://bench.<ip>.sslip.io, every other setting at its default. Waits until
# it answers 200 through Coolify's proxy.
. "$(dirname "$0")/common.sh"
ip=$(host_ip coolify)
on coolify "set -e
  T=\$(cat /root/bench/coolify-api-token); A=http://127.0.0.1:8000/api/v1
  j() { python3 -c \"import json,sys; d=json.load(sys.stdin); print(\$1)\"; }
  api() { curl -fsS -H \"Authorization: Bearer \$T\" -H 'Content-Type: application/json' \"\$@\"; }
  server=\$(api \$A/servers | j 'd[0][\"uuid\"]')
  api \$A/servers/\$server/validate >/dev/null || true
  project=\$(api \$A/projects | j 'next((p[\"uuid\"] for p in d if p[\"name\"]==\"bench\"), \"\")')
  [ -n \"\$project\" ] || project=\$(api -X POST \$A/projects -d '{\"name\":\"bench\"}' | j 'd[\"uuid\"]')
  app=\$(api \$A/applications | j 'next((a[\"uuid\"] for a in d if a[\"name\"]==\"bench\"), \"\")')
  if [ -z \"\$app\" ]; then
    app=\$(api -X POST \$A/applications/dockerimage -d \"{\\\"project_uuid\\\":\\\"\$project\\\",\\\"server_uuid\\\":\\\"\$server\\\",\\\"environment_name\\\":\\\"production\\\",\\\"name\\\":\\\"bench\\\",\\\"docker_registry_image_name\\\":\\\"localhost:5000/bench-app\\\",\\\"docker_registry_image_tag\\\":\\\"1\\\",\\\"ports_exposes\\\":\\\"3000\\\",\\\"domains\\\":\\\"http://bench.$ip.sslip.io\\\",\\\"instant_deploy\\\":true}\" | j 'd[\"uuid\"]')
  else
    api \"\$A/deploy?uuid=\$app\" >/dev/null
  fi
  echo \"application \$app\""
echo "bench.$ip.sslip.io" > "$STATE/apphost-coolify"
wait_200 coolify
log "coolify: http://$(app_host_of coolify)/ answers 200"

#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Deploys localhost:5000/bench-app:1 on Dokploy as a "Docker" application with
# the plain-HTTP domain bench.<ip>.sslip.io (port 3000), every other setting at
# its default, through the UI's own API calls, and waits for 200 through
# Dokploy's Traefik.
. "$(dirname "$0")/common.sh"
ip=$(host_ip dokploy)
on dokploy "python3 /root/bench/dokploy_api.py deploy localhost:5000/bench-app:1 bench.$ip.sslip.io 3000"
# A default install has no panel domain, and Dokploy then writes `routers: {}`
# into its dokploy.yml, which Traefik 3.8 rejects: the whole file provider fails
# and every app domain answers 404. Drop that empty key (nothing else) if Traefik
# reports it, keeping the original next to the run's other files on the host.
on dokploy 'f=/etc/dokploy/traefik/dynamic/dokploy.yml
  if docker logs dokploy-traefik 2>&1 | grep -q "routers cannot be a standalone element" && grep -qx "  routers: {}" $f; then
    cp $f /root/bench/dokploy.yml.orig && sed -i "/^  routers: {}$/d" $f && echo "removed the empty routers key from dokploy.yml"
  fi'
echo "bench.$ip.sslip.io" > "$STATE/apphost-dokploy"
wait_200 dokploy
log "dokploy: http://$(app_host_of dokploy)/ answers 200"

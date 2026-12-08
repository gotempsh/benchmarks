#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Builds app/ once, on cmp-temps, and gives every platform host the same image
# through a registry: a registry container bound to 127.0.0.1:5000 on each
# host, holding localhost:5000/bench-app:1. Each platform then deploys that
# reference through its own image deploy, as it would any registry image.
# Also copies the measuring scripts to /root/bench on every host, and opens
# ports 80 and 443 to the load generator in the host firewall: the Vultr image
# ships ufw allowing SSH only, which Docker-published ports (Traefik) bypass
# but a proxy listening on the host itself (Temps) does not.
. "$(dirname "$0")/common.sh"
REGISTRY_IMAGE=registry:2.8.3

on temps "rm -rf /root/bench/app && mkdir -p /root/bench"
push temps "$ROOT/app" /root/bench/app
on temps "docker build -q -t bench-app:1 /root/bench/app"
for role in temps coolify dokploy; do
  if [[ "$role" != temps ]]; then
    on temps "docker save bench-app:1 | gzip -1" | on "$role" "gunzip | docker load -q"
  fi
  on "$role" "set -e
    docker inspect bench-registry >/dev/null 2>&1 || docker run -d -q --name bench-registry --restart unless-stopped -p 127.0.0.1:5000:5000 $REGISTRY_IMAGE >/dev/null
    for i in \$(seq 1 30); do curl -fs http://127.0.0.1:5000/v2/ >/dev/null && break; sleep 1; done
    docker tag bench-app:1 localhost:5000/bench-app:1
    docker push -q localhost:5000/bench-app:1 >/dev/null
    mkdir -p /root/bench
    ufw allow proto tcp from $(host_ip loadgen) to any port 80,443 >/dev/null"
  for f in scripts/sampler.py compare/platform_mem.py compare/mem_kb.py; do push "$role" "$ROOT/$f" /root/bench/; done
  log "$role: localhost:5000/bench-app:1 = $(on "$role" "docker image inspect -f '{{.Id}}' bench-app:1")"
done

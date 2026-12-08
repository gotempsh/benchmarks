#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Installs the pinned Dokploy ($DOKPLOY_VERSION) on cmp-dokploy with its official
# install script, defaults otherwise, and secures the panel right after: creates the owner account with
# a generated password kept in /root/bench/dokploy-admin-password (root only,
# never printed) and checks that a second sign-up is refused.
. "$(dirname "$0")/common.sh"
log "installing Dokploy $DOKPLOY_VERSION on cmp-dokploy"
on dokploy "export DOKPLOY_VERSION='$DOKPLOY_VERSION'; "'set -e
  umask 077; mkdir -p /root/bench
  [ -s /root/bench/dokploy-admin-password ] || printf "%sAa1-" "$(openssl rand -base64 24 | tr -d "+/=")" > /root/bench/dokploy-admin-password
  curl -fsSL -m 120 https://dokploy.com/install.sh -o /root/dokploy-install.sh
  sha256sum /root/dokploy-install.sh > /root/dokploy-install.sh.sha256
  sh /root/dokploy-install.sh > /root/dokploy-install.log 2>&1 || { tail -40 /root/dokploy-install.log; exit 1; }
  for i in $(seq 1 120); do c=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:3000/); [ "$c" = 200 ] || [ "$c" = 307 ] || [ "$c" = 302 ] && break; sleep 2; done'
push dokploy "$HERE/dokploy_api.py" /root/bench/dokploy_api.py
on dokploy 'python3 /root/bench/dokploy_api.py secure'
log "dokploy: installed, owner created, further sign-ups refused"

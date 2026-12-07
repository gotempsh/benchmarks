#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Installs the pinned oha release on the load generator, checked against its
# published SHA-256.
. "$(dirname "$0")/lib.sh"

on loadgen "set -e
  curl -fsSL -m 120 -o /tmp/oha https://github.com/hatoo/oha/releases/download/v$OHA_VERSION/oha-linux-amd64
  echo '$OHA_SHA256  /tmp/oha' | sha256sum -c --quiet
  install -m 0755 /tmp/oha /usr/local/bin/oha
  oha --version"
on loadgen "mkdir -p /root/bench"
push loadgen "$ROOT/scripts/sampler.py" /root/bench/sampler.py
log "loadgen ready"

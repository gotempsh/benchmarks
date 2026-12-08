#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Installs the pinned Temps release ($TEMPS_RELEASE) on cmp-temps with the
# official installer, headless quick mode, every prompt at its default (so the
# ClickHouse access-log store is included). It is kept as
# /root/bins/temps-release; any TEMPS_BINARIES are copied next to it, checked
# by SHA-256, and measure.sh installs one before each round.
. "$(dirname "$0")/common.sh"
ip=$(host_ip temps)

log "installing Temps $TEMPS_RELEASE on cmp-temps"
on temps "set -e
  curl -fsSL -m 120 https://temps.sh/deploy.sh -o /root/deploy.sh
  sha256sum /root/deploy.sh > /root/deploy.sh.sha256
  bash /root/deploy.sh --mode quick --tls-mode external --domain $ip.sslip.io --version $TEMPS_RELEASE \
    --email bench@example.com --no-telemetry --yes \
    > /root/temps-install.log 2>&1 || { tail -c 4000 /root/temps-install.log; exit 1; }
  systemctl is-active temps
  mkdir -p /root/bench /root/bins
  bin=\$(systemctl show -p ExecStart --value temps | sed -n 's/.*path=\([^ ;]*\).*/\1/p')
  [ -x \"\$bin\" ] || { echo \"cannot find the temps binary from ExecStart (\$bin)\" >&2; exit 1; }
  echo \"\$bin\" > /root/bench/temps-bin-path
  cp -p \"\$bin\" /root/bins/temps-release
  \"\$bin\" --version"

for entry in $TEMPS_BINARIES; do
  name=${entry%%=*}; path=${entry#*=}
  [[ -f "$path" ]] || die "build $name: no file at $path"
  log "copying build $name"
  want=$(python3 -c 'import hashlib,sys; print(hashlib.file_digest(open(sys.argv[1],"rb"),"sha256").hexdigest())' "$path" 2>/dev/null \
    || shasum -a 256 "$path" | cut -d' ' -f1)
  gzip -1 -c "$path" | on temps "gunzip > /root/bins/temps-$name.tmp"
  got=$(on temps "sha256sum /root/bins/temps-$name.tmp | cut -d' ' -f1")
  [[ "$want" == "$got" ]] || die "build $name: sha256 $got on the instance, $want locally"
  on temps "chmod 755 /root/bins/temps-$name.tmp && mv /root/bins/temps-$name.tmp /root/bins/temps-$name && /root/bins/temps-$name --version"
done
log "Temps installed"

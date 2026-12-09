#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Settles the operating system on the four hosts before anything is installed.
#
# A fresh Vultr Ubuntu image has security updates pending, and Ubuntu applies
# them on its own some minutes after first boot: unattended-upgrades then
# restarts the services whose libraries changed (Docker, containerd, whatever
# listens on port 80). Left alone, that lands in the middle of a measurement as
# a few seconds of refused connections. So: wait for any package run in
# progress, take the pending updates now, and switch the automatic apt jobs
# off. The same is done on every host, and nothing else about the OS changes.
. "$(dirname "$0")/common.sh"

prepare() { # <role>
  on "$1" 'set -e
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
    systemctl stop apt-daily.timer apt-daily-upgrade.timer
    for i in $(seq 1 180); do
      fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock >/dev/null 2>&1 || break
      sleep 2
    done
    ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 || { echo "dpkg is still locked after 6 minutes" >&2; exit 1; }
    dpkg --configure -a
    apt-get update -qq
    apt-get -y -qq -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef upgrade >/root/os-upgrade.log 2>&1 \
      || { tail -20 /root/os-upgrade.log; exit 1; }
    systemctl disable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service >/dev/null 2>&1 || true
    systemctl mask apt-daily.service apt-daily-upgrade.service unattended-upgrades.service >/dev/null 2>&1 || true
    sleep 5
    ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1
    echo "$(hostname): $(apt list --upgradable 2>/dev/null | grep -c upgradable) packages still upgradable; automatic apt jobs: $(systemctl is-enabled apt-daily-upgrade.timer 2>&1 | head -1)"'
}

pids=()
for role in temps coolify dokploy loadgen; do prepare "$role" & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid" || die "preparing a host failed (see above)"; done
log "hosts prepared: OS updates applied, automatic apt jobs off"

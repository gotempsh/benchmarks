#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Prints meta.json for a comparison run: hardware and software of every host,
# each platform's version and proxy image, the app image ID on each host (the
# same image everywhere), and, per platform, the Content-Encoding and body
# size it serves for each Accept-Encoding the tests send.
. "$(dirname "$0")/common.sh"

host_meta() { # <role>
  on "$1" "python3 - <<'EOF'
import json, os, platform, subprocess
def sh(c):
    return subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
print(json.dumps({
    'os': sh('. /etc/os-release; echo \$PRETTY_NAME'),
    'kernel': platform.release(),
    'cpu_model': sh(\"lscpu | sed -n 's/^Model name: *//p'\"),
    'vcpus': os.cpu_count(),
    'mem_mb': int(sh(\"awk '/MemTotal/{print \$2}' /proc/meminfo\")) // 1024,
    'docker_version': sh('docker version --format {{.Server.Version}} 2>/dev/null'),
    'docker_userland_proxy': (json.load(open('/etc/docker/daemon.json')).get('userland-proxy', True)
                              if os.path.exists('/etc/docker/daemon.json') else True),
    'app_image_id': sh(\"docker image inspect -f '{{.Id}}' bench-app:1 2>/dev/null\"),
    'containers': sh(\"docker ps --format '{{.Names}}={{.Image}}' 2>/dev/null\").splitlines(),
}))
EOF"
}

platform_versions() { # <role>
  case "$1" in
    temps) on temps 'printf "{\"installer_sha256\": \"%s\", \"release\": \"%s\", \"builds\": {" \
        "$(cut -d" " -f1 /root/deploy.sh.sha256)" "$(/root/bins/temps-release --version)"
      sep=""; for f in /root/bins/temps-*; do n=${f##*/temps-}; [ "$n" = release ] && continue
        printf "%s\"%s\": \"%s\"" "$sep" "$n" "$($f --version)"; sep=", "; done; printf "}}"' ;;
    coolify) on coolify 'printf "{\"installer_sha256\": \"%s\", \"coolify\": \"%s\", \"proxy\": \"%s\"}" \
        "$(cut -d" " -f1 /root/coolify-install.sh.sha256)" "$(docker inspect -f "{{.Config.Image}}" coolify)" \
        "$(docker exec coolify-proxy traefik version 2>/dev/null | awk "/^Version/{print \$2}") ($(docker inspect -f "{{.Config.Image}}" coolify-proxy))"' ;;
    dokploy) on dokploy 'printf "{\"installer_sha256\": \"%s\", \"dokploy\": \"%s\", \"proxy\": \"%s\"}" \
        "$(cut -d" " -f1 /root/dokploy-install.sh.sha256)" \
        "$(docker service inspect -f "{{.Spec.TaskTemplate.ContainerSpec.Image}}" dokploy | cut -d@ -f1)" \
        "$(docker exec dokploy-traefik traefik version 2>/dev/null | awk "/^Version/{print \$2}") ($(docker inspect -f "{{.Config.Image}}" dokploy-traefik))"' ;;
  esac
}

served() { # <role>: encoding and size served per Accept-Encoding, from the load generator
  local ip host
  ip=$(host_ip "$1"); host=$(app_host_of "$1")
  on loadgen "printf '{'; sep=''; for ae in identity gzip 'gzip, deflate, br, zstd'; do
    h=\$(curl -s -o /tmp/body -D - -H \"Accept-Encoding: \$ae\" -H 'Host: $host' http://$ip/ | tr -d '\r')
    e=\$(printf '%s\n' \"\$h\" | awk -F': ' 'tolower(\$1)==\"content-encoding\"{print \$2}')
    printf '%s\"%s\": {\"content_encoding\": \"%s\", \"body_bytes\": %s, \"header_bytes\": %s}' \"\$sep\" \"\$ae\" \"\${e:-identity}\" \"\$(wc -c < /tmp/body)\" \"\$(printf '%s' \"\$h\" | wc -c)\"
    sep=', '; done; printf '}'"
}

{
  printf '{"date_utc": "%s", "temps_release": "%s", "coolify_version": "%s", "dokploy_version": "%s", "vultr_region": "%s", "vultr_plan": "%s", "oha_version": "%s", "loadgen": %s, "platforms": {' \
    "$(date -u +%Y-%m-%dT%H:%MZ)" "$TEMPS_RELEASE" "$COOLIFY_VERSION" "$DOKPLOY_VERSION" "$VULTR_REGION" "$VULTR_PLAN" "$OHA_VERSION" "$(host_meta loadgen)"
  sep=''
  for role in temps coolify dokploy; do
    printf '%s"%s": {"host": %s, "versions": %s, "served": %s}' "$sep" "$role" "$(host_meta "$role")" "$(platform_versions "$role")" "$(served "$role")"
    sep=', '
  done
  printf '}}\n'
} | python3 -m json.tool

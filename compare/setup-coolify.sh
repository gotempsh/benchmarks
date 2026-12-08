#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
#
# Installs the pinned Coolify ($COOLIFY_VERSION) on cmp-coolify with its official
# install script, auto-update off so the pin holds, defaults otherwise, and secures the panel at once: the root user is created by the
# installer itself (its documented ROOT_USER* variables) with a generated
# password kept in /root/bench/coolify-admin-password (root only, never
# printed), then registration is closed. Enables the API and keeps a token
# in /root/bench/coolify-api-token for deploy-coolify.sh.
. "$(dirname "$0")/common.sh"
log "installing Coolify $COOLIFY_VERSION on cmp-coolify"
on coolify "COOLIFY_VERSION='$COOLIFY_VERSION'; "'set -e
  umask 077; mkdir -p /root/bench
  [ -s /root/bench/coolify-admin-password ] || printf "%sAa1-" "$(openssl rand -base64 24 | tr -d "+/=")" > /root/bench/coolify-admin-password
  curl -fsSL -m 120 https://cdn.coollabs.io/coolify/install.sh -o /root/coolify-install.sh
  sha256sum /root/coolify-install.sh > /root/coolify-install.sh.sha256
  env ROOT_USERNAME=bench ROOT_USER_EMAIL=bench@example.com ROOT_USER_PASSWORD="$(cat /root/bench/coolify-admin-password)" AUTOUPDATE=false \
    bash /root/coolify-install.sh "$COOLIFY_VERSION" > /root/coolify-install.log 2>&1 \
    || { tail -40 /root/coolify-install.log | grep -vF "$(cat /root/bench/coolify-admin-password)"; exit 1; }
  for i in $(seq 1 90); do curl -fs -o /dev/null http://127.0.0.1:8000/api/health && break; sleep 2; done
  curl -fsS http://127.0.0.1:8000/api/health
  echo
  for i in $(seq 1 60); do
    root=$(docker exec coolify-db psql -U coolify -d coolify -Atc "select email from users where id = 0" 2>/dev/null || true)
    [ "$root" = bench@example.com ] && break; sleep 2
  done
  [ "$root" = bench@example.com ] || { echo "the installer did not create the root user" >&2; exit 1; }'

# Close registration, enable the API, mint a root token (Sanctum: "<id>|<secret>",
# the database keeps only the secret's SHA-256).
on coolify 'set -e; umask 077
  docker exec coolify php artisan tinker --execute '"'"'
    $s = App\Models\InstanceSettings::get();
    $s->is_registration_enabled = false;
    $s->is_api_enabled = true;
    $s->save();
    $u = App\Models\User::find(0);
    $plain = Illuminate\Support\Str::random(48);
    $t = $u->tokens()->create(["name" => "bench", "token" => hash("sha256", $plain), "abilities" => ["root"], "team_id" => "0"]);
    file_put_contents("/tmp/bench-token", $t->id . "|" . $plain);
  '"'"' >/dev/null
  docker exec coolify sh -c "cat /tmp/bench-token && rm -f /tmp/bench-token" > /root/bench/coolify-api-token
  test -s /root/bench/coolify-api-token
  curl -fsS -o /dev/null -H "Authorization: Bearer $(cat /root/bench/coolify-api-token)" http://127.0.0.1:8000/api/v1/servers'
log "coolify: installed, root user created, registration closed, API token in /root/bench on the host"

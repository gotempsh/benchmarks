<!-- SPDX-FileCopyrightText: 2024-2026 Temps Contributors -->
<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->

# Platform comparison: Temps, Coolify, Dokploy

Installs each platform with its own official installer on its own server,
deploys the same Docker image on all three, and measures the proxy and memory
under the same load.

## Run it

You need a [Vultr API key](https://my.vultr.com/settings/#settingsapi) (allow
your IP under *Access Control*), and `bash`, `ssh`, `curl` and `python3` on the
machine you start it from.

```bash
VULTR_API_KEY=... compare/all.sh
```

That creates four servers (`cmp-temps`, `cmp-coolify`, `cmp-dokploy`,
`cmp-loadgen`) and a temporary SSH key, runs everything, writes
`results/<date>-platform-comparison/`, and **deletes the four servers and the
key**, also if a step fails or you press Ctrl-C. `KEEP=1` leaves them running;
delete them later with `VULTR_API_KEY=... compare/destroy.sh`.

Three rounds take about two and a half hours. At $0.066 per server-hour
(`vhp-4c-8gb-amd`, December 2026) that is under $1.

Versions are pinned in [`versions.env`](versions.env); region, plan and OS in
`../bench.env.example` (copy it to `bench.env` to change them).

## What each platform gets

| | Install | Deploy |
|---|---|---|
| Temps | `temps.sh/deploy.sh`, quick mode, `--tls-mode external`, `--version` pinned | image deploy through the API |
| Coolify | `cdn.coollabs.io/coolify/install.sh <version>`, `AUTOUPDATE=false` | "Docker image" application through the API |
| Dokploy | `dokploy.com/install.sh` with `DOKPLOY_VERSION` | "Docker" application through the UI's API |

The app (`../app`) is a Node JSON API: a 2,338-byte body after a 20–80 ms
delay, 4 workers. It is built once and given to every host through a registry
bound to `127.0.0.1:5000`. Each platform's admin account is created right after
the install with a password generated on the server, kept in a root-only file.

The scripts also settle the operating system first: a fresh Vultr Ubuntu image
applies pending security updates by itself some minutes after boot, which
restarts Docker and any service on port 80 in the middle of a test. Updates are
taken up front on all four hosts and the automatic apt jobs are switched off.
A restart of the proxy or of the Docker engine during a test aborts the run.

Two changes are needed beyond the installers, and the scripts make both:

- the Vultr image's firewall allows SSH only, so ports 80 and 443 are opened to
  the load generator on all three hosts (Traefik's Docker-published ports
  bypass the firewall; Temps listens on the host and does not);
- with Dokploy v0.31.8 installed without a panel domain, its generated
  `dokploy.yml` held `routers: {}`, Traefik v3.8.0 rejected the file provider
  ("routers cannot be a standalone element") and the app answered 404. The
  script removes that one empty key when Traefik reports it.

## What is measured

Per round and platform: the proxy is restarted and left idle for 60 s, then

- memory of every container and service the platform installs;
- 1,000 idle keep-alive connections through the proxy;
- 60 s as fast as possible, `Accept-Encoding: identity`, then `gzip`;
- 30 s at 1,000 and at 2,000 requests per second;
- CPU and memory sampled once a second on the platform and load generator.

Platforms alternate within a round. After the rounds, every host is left alone
for 10 minutes and sampled again. Figures are medians with the lowest and
highest round.

## Reading it fairly

- **Default work differs.** Temps records every proxied request in ClickHouse
  and its single process is also the API, console and background workers.
  Coolify's and Dokploy's Traefik writes no access log by default (Coolify's
  traffic analytics, which turns it on, is off), and their control planes are
  separate processes.
- **Compression** is only compared between platforms that compress by default.
  Dokploy does not.
- **Memory** is private memory (anonymous pages, shared segments counted once),
  not RSS or cgroup usage.
- **HTTPS is not measured.** Only plain HTTP is compared. A fair HTTPS test
  would load one certificate into all three (`temps domain import`, Traefik's
  file provider); the harness does not do that yet.
- Shared-vCPU servers vary by 5–10% from run to run. Treat smaller differences
  as noise.

## Output

- `meta.json`: date, versions, hardware, installer checksums, served encodings.
- `<platform>/r<N>/`: raw `oha` and sampler JSON for every test.
- `tables.md`: every metric as markdown tables.
- `results.json`: the same metrics for charting. `verified` is `false` unless
  generated with `summarize.py --results <dir> --verified`, which refuses
  unreleased Temps builds, fewer than three rounds and incomplete rounds.

To measure unreleased Temps builds next to each other, set
`TEMPS_BINARIES="a=/path/to/temps b=/path/to/temps"` (Linux x86_64 binaries).

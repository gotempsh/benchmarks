<!--
SPDX-FileCopyrightText: 2024-2026 Temps Contributors
SPDX-License-Identifier: MIT OR Apache-2.0
-->

# Temps benchmarks

Reproducible load tests of the [Temps](https://github.com/gotempsh/temps) proxy
on rented cloud machines. One command creates the machines, installs Temps with
its official installer, deploys a small app, runs the tests, writes a report
and deletes the machines. Every number published here came from these
scripts, and the raw data is committed next to it, so you can check it or run
it again yourself.

## Comparing platforms

[`compare/`](compare/README.md) installs Temps, Coolify and Dokploy on their own
servers with their official installers, deploys the same image on each and
measures them under the same load: `VULTR_API_KEY=... compare/all.sh`.
The rest of this page is about the Temps-only suite.

## What is measured

Two machines of the same size in the same region:

- **target**: Temps installed with `curl -fsSL https://temps.sh/deploy.sh | bash`
  in quick mode, every prompt at its default, serving [`app/`](app/) as a
  normal Temps project.
- **loadgen**: [oha](https://github.com/hatoo/oha) (pinned version, checked
  against its published SHA-256) sending requests to the app through Temps.

The app is a Node JSON API (4 workers) that answers each request after a random
20 to 80 ms with a 2.3 KB body: about what a database-backed endpoint does, and
large enough that Temps compresses it.

Each suite keeps **1,000 connections** open and runs:

| Test | Load | Accept-Encoding |
|---|---|---|
| `fixed-1000` | 1,000 requests/s for 30 s | a browser's (`gzip, deflate, br, zstd`) |
| `fixed-2000` | 2,000 requests/s for 30 s | a browser's |
| `sat-1`, `sat-2` | as fast as Temps answers, 60 s each | a browser's |
| `enc-identity`, `enc-gzip`, `enc-br`, `enc-zstd` | as fast as Temps answers, 60 s each | only that encoding |

Fixed-rate latencies are corrected for coordinated omission
(`--latency-correction`), so a stalled server cannot hide its queueing time.
Every run waits for in-flight requests (`-w`) and times a request out after
20 s. A 10 s warm-up precedes each suite and 10 s of idle time separates
tests.

For every test the report gives throughput, p50/p99/p99.9 latency, non-200
responses and errors, and, sampled once a second on the target:

- CPU of Temps, of the access-log store (Postgres or ClickHouse), of
  `docker-proxy` and of the app;
- Temps' memory (private memory plus shared memory, so a shared segment
  counts once);
- whole-host CPU on both machines, so you can see the load generator was not
  the bottleneck;
- **whether the access log kept up**: the rows Temps stored for the test's
  time window against the requests oha completed.

[`scripts/sampler.py`](scripts/sampler.py) does the sampling from `/proc`
and costs the target about 1% of one CPU.

## Configurations

A suite runs once per configuration. Two settings change between them:

| Configuration | Access log stored in | Docker userland proxy |
|---|---|---|
| `timescaledb-proxy-on` | TimescaleDB, built into Temps | on (Docker's default) |
| `timescaledb-proxy-off` | TimescaleDB | off |
| `clickhouse-proxy-on` | ClickHouse, the container the installer adds by default | on |
| `clickhouse-proxy-off` | ClickHouse | off |

- **Access-log store.** Temps records one row per proxied request. With every
  prompt at its default, the installer runs a ClickHouse container and sends
  the log there. Without ClickHouse, Temps keeps the log in its bundled
  TimescaleDB, the smaller install.
- **Docker's userland proxy** relays each published container port through a
  `docker-proxy` process. Turning it off
  (`"userland-proxy": false` in `/etc/docker/daemon.json`) lets the kernel
  forward instead, which saves CPU. It is a host-wide Docker setting, so these
  scripts only change it on their own throwaway machine.

[`scripts/configure-target.sh`](scripts/configure-target.sh) switches between
configurations in place and restarts what it must.

## Running it

You need `bash`, `curl`, `ssh`, `python3` and a [Vultr](https://www.vultr.com)
API key. macOS and Linux both work.

```bash
cp bench.env.example bench.env        # optional: region, plan, Temps version
export VULTR_API_KEY=...
./bench.sh all                        # about 1 hour, results under results/<date>/
```

`all` provisions two `vhp-4c-8gb-amd` instances (4 shared vCPU, 8 GB) in
`ams`, runs the four configurations and deletes the instances and the SSH key
it created, even if a step fails. Set `KEEP=1` to keep the machines. Check
Vultr's pricing for the current hourly cost of two instances.

The steps can also run one at a time:

```bash
./bench.sh provision                  # create the two hosts
./bench.sh setup                      # install Temps + the app on target, oha on loadgen
./bench.sh run timescaledb-proxy-on   # one or more configurations
./bench.sh report results/<date>      # rebuild the markdown summary
./bench.sh destroy                    # delete the hosts and the SSH key
```

**Other clouds or your own machines.** Skip `provision`: write `.state/hosts`
with a `target <ip>` and a `loadgen <ip>` line, export `SSH_KEY=<path>` for
root SSH to both, and run `setup` and `run`. Use two machines of the same size;
the target should be a fresh Ubuntu host, because the scripts install Temps on
it and change Docker's configuration.

**An unreleased Temps build.** Set `TEMPS_BINARY` in `bench.env` to a Linux
x86_64 `temps` binary; `setup` installs it over the release. Each result's
`meta.json` records the exact `temps --version`.

## Latest results

[`results/2026-12-07-0701`](results/2026-12-07-0701/README.md): Temps
`554405a29` on two 4-vCPU hosts, 1,000 open connections, browser
`Accept-Encoding` (Temps answers with zstd).

| Configuration | 2,000 req/s: p99 | Peak req/s (`sat-1`) | Peak, no compression |
|---|---|---|---|
| TimescaleDB, userland proxy on (Docker default) | 367 ms | 2,802 | 3,020 |
| TimescaleDB, userland proxy off | 127 ms | 3,196 | 3,426 |
| ClickHouse, userland proxy on | 564 ms | 2,857 | 3,307 |
| ClickHouse, userland proxy off | 112 ms | 3,367 | 4,230 |

No test returned an error or a non-200 response, and Temps stored an
access-log row for every request in every test.

## Reading the results

Each run directory under [`results/`](results/) has a `README.md` summary
and, per configuration, `meta.json` (versions, hardware, which encoding Temps
served for each `Accept-Encoding`) and per test:

- `<test>.oha.json`: oha's full report, including the latency histogram;
- `<test>.target.json` and `<test>.loadgen.json`: the CPU and memory samples;
- `<test>.log.json`: access-log rows stored for the test's time window.

These are single runs on shared cloud infrastructure. Repeated saturation runs
of the same build differ by up to about 10%, so treat smaller differences as
noise; `sat-1` and `sat-2` show the spread within each suite.

## License

MIT OR Apache-2.0, like Temps.

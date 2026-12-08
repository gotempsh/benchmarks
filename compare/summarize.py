# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""Summarises a compare/run.sh output directory.

usage: summarize.py --one <round dir> <test>    one progress line
       summarize.py <run dir>                   markdown tables (stdout)
       summarize.py --results <run dir> [--source <url>] [--verified]
                                                results.json (stdout)

Layout: <run dir>/meta.json, <run dir>/<platform>/r<N>/{idle,load,after,conns}.json
and <test>.{oha,target,loadgen}.json, plus <run dir>/settled/. Every figure is the
median over rounds, with the lowest and highest round. The tables and
results.json are built from the same list of metrics, so neither can drop one.
--verified marks the file as publishable and is refused for a run that measured
anything but a public release.
"""
import glob
import json
import math
import os
import statistics
import sys

TESTS = ["sat-identity", "sat-gzip", "fixed-1000", "fixed-2000"]
RUNTIME_UNITS = ("docker.service", "containerd.service")
# vCPUs of a platform host, to turn whole-host busy % into CPU time per request.
TARGET_VCPUS = int(os.environ.get("TARGET_VCPUS", "4"))


def jload(path):
    return json.load(open(path)) if os.path.exists(path) else None


def test_result(d, test):
    o = jload(os.path.join(d, f"{test}.oha.json"))
    t = jload(os.path.join(d, f"{test}.target.json"))
    lg = jload(os.path.join(d, f"{test}.loadgen.json"))
    if o is None or t is None:
        return None
    codes = {k: int(v) for k, v in o.get("statusCodeDistribution", {}).items()}
    total = sum(codes.values())
    rps = o["summary"]["requestsPerSec"]
    pct = o["latencyPercentiles"]
    cpu = {k: v["avg"] for k, v in t["cpu_pct"].items()}
    proxy_cpu = cpu.get("proxy", 0) + cpu.get("docker-proxy", 0)
    return {
        "rps": rps,
        "p50": pct["p50"] * 1000,
        "p99": pct["p99"] * 1000,
        "p999": pct["p99.9"] * 1000,
        "non200": total - codes.get("200", 0),
        "errors": sum(int(v) for v in o.get("errorDistribution", {}).values()),
        "bytes_per_response": o["summary"].get("sizePerRequest"),
        "cpu": cpu,
        "proxy_cpu_pct": proxy_cpu,
        "proxy_us_per_req": proxy_cpu / max(rps, 1) * 10_000,
        "host_us_per_req": t["host_busy_pct"]["avg"] * TARGET_VCPUS / max(rps, 1) * 10_000,
        # The proxy process alone: docker-proxy processes serve published ports
        # (panels, databases, the registry) that no test request goes through,
        # and are counted with the Docker engine. Their CPU is added above in
        # case a request path does cross one.
        "proxy_mem_max_mb": t["mem_max_mb"].get("proxy", 0),
        "docker_proxy_cpu_pct": cpu.get("docker-proxy", 0),
        "host_cpu_pct": t["host_busy_pct"]["avg"],
        "loadgen_cpu_pct": (lg or {}).get("host_busy_pct", {}).get("avg"),
        "loadgen_cpu_max_pct": (lg or {}).get("host_busy_pct", {}).get("max"),
    }


def platform_mb(snapshot):
    """(platform MB, Docker engine MB, host used MB) from a platform_mem.py snapshot."""
    if snapshot is None:
        return None
    plat = sum(c["private_mb"] for c in snapshot["containers"].values() if c["role"] == "platform")
    plat += sum(u["private_mb"] for n, u in snapshot["units"].items() if n not in RUNTIME_UNITS)
    engine = sum(u["private_mb"] for n, u in snapshot["units"].items() if n in RUNTIME_UNITS)
    return {"platform_mb": plat, "engine_mb": engine, "host_used_mb": snapshot["host"]["used_mb"]}


def round_result(d):
    r = {"tests": {t: test_result(d, t) for t in TESTS}}
    for snap in ("idle", "load", "after"):
        r[snap] = platform_mb(jload(os.path.join(d, f"{snap}.json")))
        r[snap + "_raw"] = jload(os.path.join(d, f"{snap}.json"))
    c = jload(os.path.join(d, "conns.json"))
    if c:
        def proxy_kb(x):
            return x["private_kb"].get("proxy", 0)

        n = max(c["client"]["ok_200"], 1)
        r["conns"] = {
            "idle_proxy_mb": proxy_kb(c["before"]) / 1024,
            "kb_per_conn": (proxy_kb(c["during"]) - proxy_kb(c["before"])) / n,
            "host_kb_per_conn": (c["during"]["host_used_kb"] - c["before"]["host_used_kb"]) / n,
            "established": c["during"]["established"],
            "ok": c["client"]["ok_200"],
        }
    return r


def rounds(run, platform):
    base = os.path.join(run, platform)
    names = [r for r in os.listdir(base) if r.startswith("r") and r[1:].isdigit()]
    return [round_result(os.path.join(base, r)) for r in sorted(names, key=lambda r: int(r[1:]))]


def platforms(run):
    """Result directories, Temps builds first."""
    found = [d for d in sorted(os.listdir(run)) if os.path.isdir(os.path.join(run, d, "r1"))]
    return sorted(found, key=lambda d: (0 if d.startswith("temps") else 1, d))


def role_of(key):
    return key.split("-")[0]


def label(meta, key):
    if key in meta.get("labels", {}):
        return meta["labels"][key]
    name = role_of(key).capitalize()
    return f"{name} ({key.split('-', 1)[1]})" if "-" in key else name


def version(meta, key):
    v = meta["platforms"][role_of(key)]["versions"]
    if role_of(key) == "temps":
        full = v["builds"][key.split("-", 1)[1]] if "-" in key else v["release"]
        return full.split()[1]
    image = v[role_of(key)].split("@")[0]
    return f"{image.rsplit(':', 1)[1]} (Traefik {v['proxy'].split()[0]})"


def compresses(meta, key):
    return meta["platforms"][role_of(key)]["served"]["gzip"]["content_encoding"] == "gzip"


def settled(run, key, field):
    """Long-idle samples of a platform: one per Temps build tested."""
    pattern = f"{key}.json" if role_of(key) == "temps" else f"{key}.*.json"
    return [platform_mb(jload(f))[field] for f in sorted(glob.glob(os.path.join(run, "settled", pattern)))]


COMMON = ("1,000 connections, plain HTTP, the same Docker image on every platform, default installs. "
          "Temps records every proxied request in ClickHouse; the Traefik of Coolify and Dokploy writes no access log.")
APP = "The app itself waits 20–80 ms before answering."
CPU = ("Proxy CPU is the Temps process, or Traefik, plus any docker-proxy. The Temps process is also its API, console "
       "and background workers. Database CPU only shows in the whole-host figures.")
GZIP = ("Only platforms that compress by default are listed (Dokploy does not). Temps uses gzip level 6 from "
        "1,024 bytes; Coolify uses Traefik's compress middleware at its defaults.")
PROXY_MEM = ("Private memory of the process that terminates client connections. For Temps that one process is also "
             "its API, console and background workers.")
PLATFORM_MEM = ("Private memory (RssAnon, shared segments once) of every container and service the platform installs, "
                "databases included (Temps: TimescaleDB and ClickHouse). Excludes the app, the harness's local "
                "image registry and the Docker engine.")
HOST_MEM = "MemTotal − MemAvailable on the platform host: platform, Docker engine, app and operating system."


def metrics():
    """Every metric: section, id, label, title, unit, better, format, note, value(round)."""
    out = []

    def add(section, ident, short, title, unit, better, spec, note, value, compressed=False):
        out.append(dict(section=section, id=ident, label=short, title=title, unit=unit, better=better,
                        spec=spec, note=note, value=value, compressed=compressed))

    def t(test, field, scale=1):
        return lambda r: r["tests"][test][field] * scale

    for test, enc, gz in (("sat-identity", "identity", False), ("sat-gzip", "gzip", True)):
        section = f"Saturation, Accept-Encoding: {enc} (60 s)"
        note = f"As fast as possible for 60 s, Accept-Encoding: {enc}. {GZIP if gz else APP}"
        add(section, f"rps-{enc}", f"Throughput ({enc})", f"Requests per second, {enc}", "req/s", "higher",
            ",.0f", note, t(test, "rps"), gz)
        for pct, name in (("p50", "p50"), ("p99", "p99"), ("p999", "p99.9")):
            add(section, f"{pct}-sat-{enc}", f"{name} at saturation ({enc})", f"{name} latency at saturation, {enc}",
                "ms", "lower", ",.1f", note, t(test, pct), gz)
        add(section, f"proxy-cpu-sat-{enc}", f"Proxy CPU/request ({enc})", f"Proxy CPU time per request at saturation, {enc}",
            "µs", "lower", ",.0f", f"{note} {CPU}", t(test, "proxy_us_per_req"), gz)
        add(section, f"host-cpu-sat-{enc}", f"Host CPU/request ({enc})", f"Whole-host CPU time per request at saturation, {enc}",
            "µs", "lower", ",.0f", f"{note} Everything on the platform host, the app included.", t(test, "host_us_per_req"), gz)
        add(section, f"host-busy-sat-{enc}", f"Host CPU busy ({enc})", f"Platform host CPU in use at saturation, {enc}",
            "%", "lower", ",.0f", note, t(test, "host_cpu_pct"), gz)
        add(section, f"loadgen-cpu-sat-{enc}", f"Load generator CPU ({enc})", f"Load generator CPU in use, {enc}",
            "%", "lower", ",.0f", "A control, not a score: it shows the load generator was not the limit.",
            t(test, "loadgen_cpu_pct"), gz)
    for test, rate in (("fixed-1000", "1,000"), ("fixed-2000", "2,000")):
        n = test.split("-")[1]
        section = f"Fixed rate {rate} req/s, identity (30 s)"
        note = f"{rate} requests per second for 30 s, latency corrected for coordinated omission. {APP}"
        add(section, f"rps-{n}", f"Achieved rate at {rate}", f"Achieved requests per second at {rate} offered",
            "req/s", "higher", ",.0f", note, t(test, "rps"))
        for pct, name in (("p50", "p50"), ("p99", "p99"), ("p999", "p99.9")):
            add(section, f"{pct}-{n}", f"{name} at {rate} req/s", f"{name} latency at {rate} req/s", "ms", "lower",
                ",.1f", note, t(test, pct))
        add(section, f"proxy-cpu-{n}", f"Proxy CPU/request at {rate}", f"Proxy CPU time per request at {rate} req/s",
            "µs", "lower", ",.0f", f"{note} {CPU}", t(test, "proxy_us_per_req"))
        add(section, f"host-cpu-{n}", f"Host CPU/request at {rate}", f"Whole-host CPU time per request at {rate} req/s",
            "µs", "lower", ",.0f", f"{note} Everything on the platform host, the app included.", t(test, "host_us_per_req"))
    mem = "Memory"
    add(mem, "proxy-mem-idle", "Proxy memory, idle", "Proxy memory 60 s after a restart", "MB", "lower", ",.1f",
        PROXY_MEM, lambda r: r["conns"]["idle_proxy_mb"])
    add(mem, "proxy-mem-load", "Proxy memory, under load", "Peak proxy memory during the load tests", "MB", "lower", ",.0f",
        PROXY_MEM, lambda r: max(r["tests"][x]["proxy_mem_max_mb"] for x in TESTS))
    for snap, short, title in (("idle", "Platform memory, idle", "Whole platform, idle"),
                               ("load", "Platform memory, under load", "Whole platform at saturation"),
                               ("after", "Platform memory, after load", "Whole platform, idle after the tests")):
        add(mem, f"platform-mem-{snap}", short, title, "MB", "lower", ",.0f", PLATFORM_MEM,
            lambda r, s=snap: r[s]["platform_mb"])
    add(mem, "engine-mem-idle", "Docker engine memory", "dockerd and containerd, idle", "MB", "lower", ",.0f",
        "The Docker engine's own processes, docker-proxy included.", lambda r: r["idle"]["engine_mb"])
    add(mem, "host-mem-idle", "Host memory used, idle", "Memory in use on the whole host, idle", "MB", "lower", ",.0f",
        HOST_MEM, lambda r: r["idle"]["host_used_mb"])
    conn = "1,000 idle keep-alive connections"
    note = "1,000 keep-alive connections that each completed one request, then held idle."
    add(conn, "kb-per-conn", "Memory per idle connection", "Proxy memory per idle keep-alive connection", "KB", "lower",
        ",.1f", f"{note} {PROXY_MEM}", lambda r: r["conns"]["kb_per_conn"])
    add(conn, "host-kb-per-conn", "Host memory per idle connection", "Host memory per idle keep-alive connection", "KB",
        "lower", ",.1f", f"{note} Adds kernel socket memory; noisier, as anything else on the host moves it.",
        lambda r: r["conns"]["host_kb_per_conn"])
    add(conn, "conns-held", "Connections held", "Connections still established when measured", "connections", "higher",
        ",.0f", note, lambda r: r["conns"]["established"])
    wire = "Bytes and errors"
    for test, enc, gz in (("sat-identity", "identity", False), ("sat-gzip", "gzip", True)):
        add(wire, f"body-bytes-{enc}", f"Body bytes ({enc})", f"Response body bytes per request, {enc}", "bytes", "lower",
            ",.0f", GZIP if gz else "The app's body is 2,338 bytes of JSON.", t(test, "bytes_per_response"), gz)
    add(wire, "errors", "Errors", "Failed or non-200 requests across the four load tests", "requests", "lower", ",.0f",
        "Connection errors, timeouts and non-200 responses.",
        lambda r: sum(r["tests"][x]["non200"] + r["tests"][x]["errors"] for x in TESTS))
    return out


def stats(values):
    return statistics.median(values), min(values), max(values), len(values)


def values_of(rs, f):
    out = []
    for r in rs:
        try:
            v = f(r)
        except (KeyError, TypeError):
            continue
        if v is not None:
            out.append(v)
    return out


def every_metric(run, meta):
    """[(metric, {platform: [value per round]})] for the whole run."""
    data = {key: rounds(run, key) for key in platforms(run)}
    out = []
    for m in metrics():
        per = {k: values_of(rs, m["value"]) for k, rs in data.items() if not m["compressed"] or compresses(meta, k)}
        out.append((m, per))
    for field, ident, short, title, note in (
            ("platform_mb", "platform-mem-settled", "Platform memory, long idle", "Whole platform after 10 idle minutes", PLATFORM_MEM),
            ("host_used_mb", "host-mem-settled", "Host memory used, long idle", "Host memory in use after 10 idle minutes", HOST_MEM)):
        m = dict(section="Long idle (10 minutes untouched)", id=ident, label=short, title=title, unit="MB", better="lower",
                 spec=",.0f", compressed=False,
                 note=f"{note} The Temps process was restarted 10 minutes earlier; the other control planes had run since install.")
        out.append((m, {k: settled(run, k, field) for k in data}))
    for enc in ("identity", "gzip"):
        m = dict(section="Bytes and errors", id=f"header-bytes-{enc}", label=f"Header bytes ({enc})",
                 title=f"Response header bytes, {enc}", unit="bytes", better="lower", spec=",.0f", compressed=enc == "gzip",
                 note="One response sampled. Temps adds a request ID and further Vary and keep-alive headers.")
        out.append((m, {k: [meta["platforms"][role_of(k)]["served"][enc]["header_bytes"]]
                        for k in data if enc == "identity" or compresses(meta, k)}))
    return out


def tables(run):
    meta = jload(os.path.join(run, "meta.json"))
    keys = platforms(run)
    results = every_metric(run, meta)
    sections = []
    for m, _ in results:
        if m["section"] not in sections:
            sections.append(m["section"])
    print("Median over rounds, with (lowest–highest). n/a: not compared (see the notes) or not measured.\n")
    print("| | " + " | ".join(label(meta, k) for k in keys) + " |")
    print("|---|" + "---|" * len(keys))
    print("| Version | " + " | ".join(version(meta, k) for k in keys) + " |\n")
    for section in sections:
        print(f"### {section}\n")
        print("| | " + " | ".join(label(meta, k) for k in keys) + " |")
        print("|---|" + "---|" * len(keys))
        for m, per in results:
            if m["section"] != section:
                continue
            cells = []
            for k in keys:
                if not per.get(k):
                    cells.append("n/a")
                    continue
                mid, lo, hi, n = stats(per[k])
                text = format(mid, m["spec"])
                if n > 1 and format(lo, m["spec"]) != format(hi, m["spec"]):
                    text += f" ({format(lo, m['spec'])}–{format(hi, m['spec'])})"
                cells.append(text)
            arrow = "higher" if m["better"] == "higher" else "lower"
            print(f"| {m['title']} ({m['unit']}, {arrow} is better) | " + " | ".join(cells) + " |")
        print()
    print("### Whole-platform idle memory by component (round 1, private MB)\n")
    for key in keys:
        snap = rounds(run, key)[0]["idle_raw"]
        parts = [(n, c["private_mb"]) for n, c in snap["containers"].items() if c["role"] == "platform"]
        parts += [(n, u["private_mb"]) for n, u in snap["units"].items() if n not in RUNTIME_UNITS]
        parts.sort(key=lambda p: -p[1])
        print(f"- **{label(meta, key)}**: " + ", ".join(f"{n.split('.1.')[0]} {mb:,.0f}" for n, mb in parts))
    print()


def results_json(run, source, verified):
    meta = jload(os.path.join(run, "meta.json"))
    if verified and meta["platforms"]["temps"]["versions"]["builds"]:
        raise SystemExit("--verified refused: this run measured unreleased Temps builds")
    if verified:
        for key in platforms(run):
            rs = rounds(run, key)
            for i, r in enumerate(rs, 1):
                missing = [t for t in TESTS if r["tests"][t] is None] + [x for x in ("idle", "load", "after") if r[x] is None]
                if missing or "conns" not in r:
                    raise SystemExit(f"--verified refused: {key} round {i} is incomplete ({', '.join(missing) or 'conns'})")
            if len(rs) < 3:
                raise SystemExit(f"--verified refused: {key} has {len(rs)} rounds, publishing needs at least 3")
    host = meta["platforms"]["temps"]["host"]
    environment = (f"Vultr {meta['vultr_plan']} ({host['vcpus']} vCPU / {math.ceil(host['mem_mb'] / 1024)} GB, "
                   f"{host['cpu_model']}) in {meta['vultr_region']}, {host['os']}, Docker {host['docker_version']}; "
                   f"oha {meta['oha_version']} on a separate host of the same plan")
    tabs = []
    for m, per in every_metric(run, meta):
        rows = []
        for key in platforms(run):
            if not per.get(key):
                continue
            mid, lo, hi, n = stats(per[key])
            digits = 0 if m["spec"] == ",.0f" else 1
            rows.append({"name": label(meta, key), "version": version(meta, key), "value": round(mid, digits),
                         "min": round(lo, digits), "max": round(hi, digits), "rounds": n})
        n = max((r["rounds"] for r in rows), default=0)
        tabs.append({"id": m["id"], "label": m["label"], "title": m["title"], "subtitle": m["section"],
                     "unit": m["unit"], "better": m["better"],
                     "footnote": f"{m['note']} Median of {n} {'samples' if n != 1 else 'sample'}. {COMMON}",
                     "results": rows})
    print(json.dumps({"verified": verified, "date": meta["date_utc"][:10], "source": source,
                      "environment": environment, "tabs": tabs}, indent=2, ensure_ascii=False))


def one(d, test):
    r = test_result(d, test)
    if r is None:
        print(f"{test}: no result")
        return
    cpu = " ".join(f"{k}={v:.0f}%" for k, v in r["cpu"].items() if v >= 1)
    print(
        f"{test:13s} {r['rps']:7.0f} req/s  p50 {r['p50']:6.1f}  p99 {r['p99']:7.1f}  p99.9 {r['p999']:7.1f} ms"
        f"  non-200 {r['non200']}  errors {r['errors']}  {r['bytes_per_response'] or 0:.0f} B/resp"
        f" | {cpu} host={r['host_cpu_pct']:.0f}% proxy {r['proxy_us_per_req']:.0f} us/req {r['proxy_mem_max_mb']} MB"
        f" | loadgen {r['loadgen_cpu_pct'] or 0:.0f}%"
    )


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--one"]:
        one(a[1], a[2])
    elif a[:1] == ["--results"]:
        src = a[a.index("--source") + 1] if "--source" in a else "https://github.com/gotempsh/benchmarks"
        results_json(a[1], src, "--verified" in a)
    else:
        tables(a[0])

# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""Summarises run-suite.sh output.

usage: summarize.py --one <dir> <test>      one line for one test (progress output)
       summarize.py <dir> [<dir> ...]       a markdown table per directory
       summarize.py --compare <test> <dir> [<dir> ...]
                                            one test across several directories
"""
import json
import os
import sys


def load(d, test):
    def j(suffix):
        p = os.path.join(d, f"{test}.{suffix}.json")
        return json.load(open(p)) if os.path.exists(p) else None

    o, t, lg, log = j("oha"), j("target"), j("loadgen"), j("log")
    if o is None or t is None:
        return None
    codes = {k: int(v) for k, v in o.get("statusCodeDistribution", {}).items()}
    total = sum(codes.values())
    errors = sum(int(v) for v in o.get("errorDistribution", {}).values())
    rps = o["summary"]["requestsPerSec"]
    pct = o["latencyPercentiles"]
    cpu = {k: v["avg"] for k, v in t["cpu_pct"].items()}
    rows = (log or {}).get("rows")
    return {
        "test": test,
        "rps": rps,
        "p50": pct["p50"] * 1000,
        "p99": pct["p99"] * 1000,
        "p999": pct["p99.9"] * 1000,
        "non200": total - codes.get("200", 0),
        "errors": errors,
        "requests": total,
        "log_rows": rows,
        "cpu": cpu,
        "temps_us_per_req": cpu.get("temps", 0) / max(rps, 1) * 10_000,
        "pss": t.get("mem_max_mb", {}),
        "host": t["host_busy_pct"]["avg"],
        "loadgen": (lg or {}).get("host_busy_pct", {}).get("avg"),
    }


def tests_in(d):
    meta = json.load(open(os.path.join(d, "meta.json")))
    return meta, [t for t in meta["tests"] if os.path.exists(os.path.join(d, f"{t}.oha.json"))]


def log_cell(r):
    if r["log_rows"] is None:
        return "n/a"
    return "complete" if r["log_rows"] >= r["requests"] else f"{r['log_rows']:,} of {r['requests']:,}"


def one(d, test):
    r = load(d, test)
    if r is None:
        print(f"{test}: no result")
        return
    cpu = " ".join(f"{k}={v:.0f}%" for k, v in r["cpu"].items() if v)
    print(
        f"{test:13s} {r['rps']:7.0f} req/s  p50 {r['p50']:6.1f}  p99 {r['p99']:7.1f}  p99.9 {r['p999']:7.1f} ms"
        f"  non-200 {r['non200']}  errors {r['errors']}  | {cpu} host={r['host']:.0f}%"
        f"  temps {r['temps_us_per_req']:.0f} us/req, {r['pss'].get('temps', 0)} MB  | log {log_cell(r)}"
    )


HEADER = (
    "| Test | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request"
    " | Temps memory | Log store CPU | Host CPU | Access log |\n|---|---|---|---|---|---|---|---|---|---|---|---|"
)


def row(label, r, meta):
    store = "clickhouse" if meta["access_log_backend"] == "clickhouse" else "postgres"
    return (
        f"| {label} | {r['rps']:,.0f} | {r['p50']:.0f} | {r['p99']:.0f} | {r['p999']:.0f}"
        f" | {r['non200']} / {r['errors']} | {r['cpu'].get('temps', 0):.0f}% | {r['temps_us_per_req']:.0f} µs"
        f" | {r['pss'].get('temps', 0)} MB | {r['cpu'].get(store, 0):.0f}% | {r['host']:.0f}% | {log_cell(r)} |"
    )


def describe(meta):
    return (
        f"`{meta['temps_version']}`, access log in **{meta['access_log_backend']}**, Docker userland proxy "
        f"**{'on' if meta['docker_userland_proxy'] else 'off'}**; {meta['vultr_plan']} ({meta['vcpus']} vCPU, "
        f"{meta['mem_mb']} MB, {meta['cpu_model']}), {meta['os']}, Docker {meta['docker_version']}, oha {meta['oha_version']}"
    )


def table(d):
    meta, tests = tests_in(d)
    print(f"### {os.path.basename(os.path.normpath(d))}\n\n{describe(meta)}\n")
    print(HEADER)
    for t in tests:
        r = load(d, t)
        if r:
            print(row(t, r, meta))
    served = meta.get("served_encoding", {})
    if served:
        print("\nEncoding served: " + ", ".join(f"`{k}` → {v}" for k, v in served.items()))
    print()


def compare(test, dirs):
    print(f"### {test}\n")
    print(HEADER.replace("| Test |", "| Configuration |"))
    for d in dirs:
        meta, _ = tests_in(d)
        r = load(d, test)
        if r:
            print(row(os.path.basename(os.path.normpath(d)), r, meta))
    print()


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--one"]:
        one(a[1], a[2])
    elif a[:1] == ["--compare"]:
        compare(a[1], a[2:])
    else:
        for d in a:
            table(d)

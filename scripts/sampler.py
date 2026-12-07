# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""Samples CPU and memory once a second for a fixed duration and prints a JSON summary.

usage: sampler.py <duration_s> [group=selector ...]

Selectors: pid:<n> (one process), comm:<name> (every process with that
/proc/<pid>/comm), cmd:<substring> (every process whose command line contains it).
Processes are re-resolved every second, so short-lived workers (Postgres
backends) are counted while they live and never produce negative deltas.
Memory per group is the sum of each process's private memory (RssAnon) plus the
largest shared-memory footprint in the group (RssShmem): Postgres backends all
map the same shared buffers, so summing them would count that segment once per
backend. Everything is read from /proc/<pid>/stat and /status, which costs the
host well under 1% of one CPU.
"""
import json
import os
import sys
import time

HZ = os.sysconf("SC_CLK_TCK")


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return None


# The sampler and the shell that started it carry the selectors on their own
# command lines; never count them.
SELF = {os.getpid(), os.getppid()}

# comm and cmdline per pid, read once: a pid's name does not change while it lives.
_names = {}


def processes():
    """{pid: (comm, cmdline)} for every live process except the sampler."""
    out = {}
    for name in os.listdir("/proc"):
        if not name.isdigit() or int(name) in SELF:
            continue
        pid = int(name)
        if pid not in _names:
            comm = read(f"/proc/{name}/comm")
            cmd = read(f"/proc/{name}/cmdline")
            if comm is None or cmd is None:
                continue
            _names[pid] = (comm.decode(errors="replace").strip(), cmd.replace(b"\0", b" ").decode(errors="replace"))
        out[pid] = _names[pid]
    for pid in [p for p in _names if p not in out]:
        del _names[pid]
    return out


def matches(selector, pid, comm, cmd):
    kind, _, value = selector.partition(":")
    if kind == "pid":
        return pid == int(value)
    if kind == "comm":
        return comm == value
    if kind == "cmd":
        return value in cmd
    raise SystemExit(f"unknown selector {selector}")


def cpu_ticks(pid):
    raw = read(f"/proc/{pid}/stat")
    if raw is None:
        return None
    fields = raw.rsplit(b")", 1)[1].split()
    return int(fields[11]) + int(fields[12])


def memory_kb(pid):
    """(RssAnon, RssShmem) in kB."""
    raw = read(f"/proc/{pid}/status")
    anon = shmem = 0
    for line in (raw or b"").splitlines():
        if line.startswith(b"RssAnon:"):
            anon = int(line.split()[1])
        elif line.startswith(b"RssShmem:"):
            shmem = int(line.split()[1])
    return anon, shmem


def host_cpu():
    v = list(map(int, open("/proc/stat").readline().split()[1:]))
    return sum(v), v[3] + v[4]


def mem_used_mb():
    info = {}
    for line in open("/proc/meminfo"):
        k, v = line.split(":")
        info[k] = int(v.split()[0])
    return (info["MemTotal"] - info["MemAvailable"]) // 1024


def stat(xs):
    xs = sorted(xs[2:-2] or xs) if xs else [0.0]
    return {"avg": round(sum(xs) / len(xs), 1), "max": round(xs[-1], 1)}


def main():
    duration = float(sys.argv[1])
    groups = dict(arg.split("=", 1) for arg in sys.argv[2:])
    cpu = {g: [] for g in groups}
    mem_max = {g: 0 for g in groups}
    host, mem, load = [], [], []
    prev_ticks = {}
    for pid, (comm, cmd) in processes().items():
        if any(matches(sel, pid, comm, cmd) for sel in groups.values()):
            t = cpu_ticks(pid)
            if t is not None:
                prev_ticks[pid] = t
    prev_host = host_cpu()
    prev_t = time.time()
    end = prev_t + duration
    while time.time() < end:
        time.sleep(1)
        now = time.time()
        dt = now - prev_t
        procs = processes()
        ticks = {}
        for g, sel in groups.items():
            used = 0
            anon_kb = 0
            shmem_kb = 0
            for pid, (comm, cmd) in procs.items():
                if not matches(sel, pid, comm, cmd):
                    continue
                t = cpu_ticks(pid)
                if t is None:
                    continue
                ticks[pid] = t
                # A process missing from the previous tick started during this one,
                # so all of its CPU time belongs to this tick.
                used += t - prev_ticks.get(pid, 0)
                anon, shmem = memory_kb(pid)
                anon_kb += anon
                shmem_kb = max(shmem_kb, shmem)
            cpu[g].append(used / HZ / dt * 100)
            mem_max[g] = max(mem_max[g], (anon_kb + shmem_kb) // 1024)
        prev_ticks = ticks
        h = host_cpu()
        host.append(100 * (1 - (h[1] - prev_host[1]) / max(1, h[0] - prev_host[0])))
        prev_host = h
        prev_t = now
        mem.append(mem_used_mb())
        load.append(float(open("/proc/loadavg").read().split()[0]))
    print(json.dumps({
        "cpu_pct": {g: stat(s) for g, s in cpu.items()},
        "mem_max_mb": mem_max,
        "host_busy_pct": stat(host),
        "host_mem_used_max_mb": max(mem) if mem else None,
        "load1_max": max(load) if load else None,
    }))


if __name__ == "__main__":
    main()

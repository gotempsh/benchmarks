# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""One snapshot of what every part of a platform holds in memory, as JSON.

usage: platform_mem.py [unit ...]

Runs on a platform host. Reports, per Docker container and per systemd unit
given (temps.service, docker.service, containerd.service):

- private_mb: the sum of each process's private memory (RssAnon) plus the
  largest shared-memory footprint among them (RssShmem), so a segment every
  Postgres backend maps counts once. This is what the process would give
  back if it exited; it is the figure the comparison uses.
- cgroup_mb: the cgroup's memory.current (adds page cache and kernel memory
  charged to it), for reference.
- role: "app" (runs the benchmark app, /app/server.js), "bench" (the local
  image registry this harness adds) or "platform" (everything else).

Plus the host's MemTotal - MemAvailable. Reads /proc and /sys/fs/cgroup only.
"""
import json
import os
import subprocess
import sys


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode(errors="replace")
    except OSError:
        return ""


def proc_mem(pid):
    anon = shmem = 0
    for line in read(f"/proc/{pid}/status").splitlines():
        if line.startswith("RssAnon:"):
            anon = int(line.split()[1])
        elif line.startswith("RssShmem:"):
            shmem = int(line.split()[1])
    return anon, shmem


def cgroup_usage(cg):
    """private memory, memory.current and the processes of a cgroup v2 tree."""
    base = "/sys/fs/cgroup" + cg
    pids = []
    for root, _dirs, files in os.walk(base):
        if "cgroup.procs" in files:
            pids += [int(p) for p in read(os.path.join(root, "cgroup.procs")).split()]
    anon_kb = shmem_kb = 0
    cmds = []
    for pid in pids:
        a, s = proc_mem(pid)
        anon_kb += a
        shmem_kb = max(shmem_kb, s)
        cmds.append(read(f"/proc/{pid}/cmdline").replace("\0", " ").strip())
    current = read(base + "/memory.current").strip()
    return {
        "private_mb": round((anon_kb + shmem_kb) / 1024, 1),
        "cgroup_mb": round(int(current) / 1048576, 1) if current.isdigit() else None,
        "processes": len(pids),
    }, cmds


def cgroup_of(pid):
    for line in read(f"/proc/{pid}/cgroup").splitlines():
        if line.startswith("0::"):
            return line[3:]
    return None


def containers():
    out = subprocess.run(
        ["docker", "ps", "-q", "--no-trunc"], capture_output=True, text=True, check=False
    ).stdout.split()
    if not out:
        return {}
    fmt = "{{.Name}}\t{{.State.Pid}}\t{{.Config.Image}}"
    lines = subprocess.run(
        ["docker", "inspect", "--format", fmt] + out, capture_output=True, text=True, check=False
    ).stdout.splitlines()
    result = {}
    for line in lines:
        name, pid, image = line.split("\t")
        cg = cgroup_of(int(pid))
        if cg is None:
            continue
        usage, cmds = cgroup_usage(cg)
        if any("/app/server.js" in c for c in cmds):
            role = "app"
        elif name.lstrip("/") == "bench-registry":
            role = "bench"
        else:
            role = "platform"
        usage.update({"image": image, "role": role})
        result[name.lstrip("/")] = usage
    return result


def meminfo():
    info = {}
    for line in read("/proc/meminfo").splitlines():
        k, v = line.split(":")
        info[k] = int(v.split()[0])
    return {
        "total_mb": info["MemTotal"] // 1024,
        "used_mb": (info["MemTotal"] - info["MemAvailable"]) // 1024,
        "cached_mb": info.get("Cached", 0) // 1024,
    }


def main():
    units = {}
    for unit in sys.argv[1:]:
        cg = f"/system.slice/{unit}"
        if os.path.isdir("/sys/fs/cgroup" + cg):
            units[unit], _ = cgroup_usage(cg)
    print(json.dumps({"containers": containers(), "units": units, "host": meminfo()}))


if __name__ == "__main__":
    main()

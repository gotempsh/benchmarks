# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""Private memory in kB per process group, right now, as JSON.

usage: mem_kb.py <port> group=selector ...

Selectors as in scripts/sampler.py (pid:<n>, comm:<name>, cmd:<substring>).
A group's memory is the sum of RssAnon plus the largest RssShmem in it. Also
reports the host's MemTotal - MemAvailable and how many TCP connections are
established to the given local port in the network namespace of the
"proxy" group's first process (Traefik runs in a container's namespace), so a
caller can check that the connections it opened are still there when it
measures.
"""
import json
import os
import subprocess
import sys


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def matches(selector, pid, comm, cmd):
    kind, _, value = selector.partition(":")
    if kind == "pid":
        return pid == int(value)
    if kind == "comm":
        return comm == value
    if kind == "cmd":
        return value in cmd
    raise SystemExit(f"unknown selector {selector}")


def main():
    port = sys.argv[1]
    groups = dict(a.split("=", 1) for a in sys.argv[2:])
    me = {os.getpid(), os.getppid()}
    kb = {g: 0 for g in groups}
    first = {}
    shm = {g: 0 for g in groups}
    for name in os.listdir("/proc"):
        if not name.isdigit() or int(name) in me:
            continue
        comm = read(f"/proc/{name}/comm").decode(errors="replace").strip()
        cmd = read(f"/proc/{name}/cmdline").replace(b"\0", b" ").decode(errors="replace")
        for g, sel in groups.items():
            if matches(sel, int(name), comm, cmd):
                first.setdefault(g, int(name))
                for line in read(f"/proc/{name}/status").splitlines():
                    if line.startswith(b"RssAnon:"):
                        kb[g] += int(line.split()[1])
                    elif line.startswith(b"RssShmem:"):
                        shm[g] = max(shm[g], int(line.split()[1]))
    info = {}
    for line in read("/proc/meminfo").decode().splitlines():
        k, v = line.split(":")
        info[k] = int(v.split()[0])
    netns = ["nsenter", "-t", str(first["proxy"]), "-n"] if "proxy" in first else []
    ss = subprocess.run(
        netns + ["ss", "-Htn", "state", "established", f"( sport = :{port} )"], capture_output=True, text=True, check=False
    ).stdout
    print(json.dumps({
        "private_kb": {g: kb[g] + shm[g] for g in groups},
        "host_used_kb": info["MemTotal"] - info["MemAvailable"],
        "established": len([l for l in ss.splitlines() if l.strip()]),
    }))


if __name__ == "__main__":
    main()

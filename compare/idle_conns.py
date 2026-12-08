# SPDX-FileCopyrightText: 2024-2026 Temps Contributors
# SPDX-License-Identifier: MIT OR Apache-2.0
"""Holds N idle keep-alive HTTP/1.1 connections open through a proxy.

usage: idle_conns.py <ip> <host header> <n> <hold seconds>

Opens n connections, sends one GET on each (Accept-Encoding: identity) and
reads the whole response, so every connection has carried a request and is
idle in the proxy's keep-alive pool, then holds them all open for the given
time and closes them. Prints a JSON line with how many completed a request.
Run it on the load generator; measure the proxy while it holds.
"""
import asyncio
import json
import sys


async def one(ip, host, opened):
    reader, writer = await asyncio.open_connection(ip, 80)
    writer.write(
        f"GET / HTTP/1.1\r\nHost: {host}\r\nAccept-Encoding: identity\r\nConnection: keep-alive\r\n\r\n".encode()
    )
    await writer.drain()
    head = await reader.readuntil(b"\r\n\r\n")
    length = 0
    for line in head.decode(errors="replace").split("\r\n"):
        if line.lower().startswith("content-length:"):
            length = int(line.split(":")[1])
    if length:
        await reader.readexactly(length)
    opened.append(head.split(b" ", 2)[1] == b"200")
    return writer


async def main():
    ip, host, n, hold = sys.argv[1], sys.argv[2], int(sys.argv[3]), float(sys.argv[4])
    opened = []
    sem = asyncio.Semaphore(100)

    async def guarded():
        async with sem:
            return await one(ip, host, opened)

    writers = await asyncio.gather(*(guarded() for _ in range(n)), return_exceptions=True)
    ok = sum(1 for o in opened if o)
    errors = sum(1 for w in writers if isinstance(w, BaseException))
    print(json.dumps({"requested": n, "ok_200": ok, "errors": errors}), flush=True)
    await asyncio.sleep(hold)
    for w in writers:
        if not isinstance(w, BaseException):
            w.close()


asyncio.run(main())

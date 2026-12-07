// SPDX-FileCopyrightText: 2024-2026 Temps Contributors
// SPDX-License-Identifier: MIT OR Apache-2.0
//
// The backend every benchmark proxies to: a JSON API that answers each request
// after 20-80 ms (a typical database-backed endpoint), with a body large enough
// to be compressed. WORKERS Node processes share the port.
const cluster = require("node:cluster");
const http = require("node:http");

const workers = Number(process.env.WORKERS || 4);
const port = Number(process.env.PORT || 3000);

if (cluster.isPrimary) {
  for (let i = 0; i < workers; i++) cluster.fork();
  cluster.on("exit", () => cluster.fork());
} else {
  const items = Array.from({ length: 20 }, (_, i) => ({
    id: i,
    name: "item-" + i,
    price: i * 3.5,
    tags: ["a", "b", "c"],
    description: "x".repeat(40),
  }));
  const body = JSON.stringify({ ok: true, items });
  http
    .createServer((req, res) => {
      const delay = 20 + Math.floor(Math.random() * 61);
      setTimeout(() => {
        res.writeHead(200, {
          "content-type": "application/json",
          "content-length": Buffer.byteLength(body),
        });
        res.end(body);
      }, delay);
    })
    .listen(port, "0.0.0.0");
}

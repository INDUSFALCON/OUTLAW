// Zero-dependency static file server for the exported web build.
//
// Usage:
//   node tools/serve_web.mjs [port] [rootDir]
// Defaults: port 8060, rootDir "exports/browser" (relative to the repo root).
//
// The web preset ships single-threaded (no SharedArrayBuffer), so no special
// cross-origin isolation headers are required.

import http from "node:http";
import { readFile, stat } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const port = Number.parseInt(process.argv[2] ?? process.env.PORT ?? "8060", 10);
const root = path.resolve(repoRoot, process.argv[3] ?? "exports/browser");

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
  ".webmanifest": "application/manifest+json",
  ".worklet.js": "text/javascript; charset=utf-8",
};

function send(res, status, body, headers = {}) {
  res.writeHead(status, { "Cache-Control": "no-store", ...headers });
  res.end(body);
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.method !== "GET" && req.method !== "HEAD") {
      send(res, 405, "Method Not Allowed");
      return;
    }
    const url = new URL(req.url ?? "/", "http://localhost");
    const relative = decodeURIComponent(url.pathname === "/" ? "/index.html" : url.pathname);
    const filePath = path.resolve(root, "." + relative);
    if (filePath !== root && !filePath.startsWith(root + path.sep)) {
      send(res, 403, "Forbidden");
      return;
    }
    const info = await stat(filePath);
    if (info.isDirectory()) {
      send(res, 404, "Not Found");
      return;
    }
    const body = await readFile(filePath);
    const type = MIME_TYPES[path.extname(filePath).toLowerCase()] ?? "application/octet-stream";
    console.log(`${req.method} ${relative} -> 200 (${body.length} bytes)`);
    send(res, 200, req.method === "HEAD" ? undefined : body, {
      "Content-Type": type,
      "Content-Length": String(body.length),
    });
  } catch (error) {
    const missing = error && typeof error === "object" && "code" in error && error.code === "ENOENT";
    console.log(`${req.method} ${req.url} -> ${missing ? 404 : 500}`);
    send(res, missing ? 404 : 500, missing ? "Not Found" : "Internal Server Error");
  }
});

server.listen(port, "127.0.0.1", () => {
  console.log(`Serving ${root}`);
  console.log(`Open http://localhost:${port}/`);
});

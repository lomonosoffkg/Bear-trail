import { createServer } from "node:http";
import { request } from "node:http";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const { values: flags } = parseArgs({
  options: {
    host: { type: "string" },
    port: { type: "string" },
    strictPort: { type: "boolean" },
  },
});

const api = new URL(process.env.BEAR_RPC_URL || "http://127.0.0.1:8787/rpc");
const transport =
  api.protocol === "https:" ? (await import("node:https")).request : request;
const root = new URL("./", import.meta.url);
const assets = new URL("../assets/", root);
const extensions = {
  html: "text/html",
  css: "text/css",
  mjs: "text/javascript",
  jpg: "image/jpeg",
  webp: "image/webp",
  ttf: "font/ttf",
};
const routes = new Map([
  ["/", "index.html"],
  ["/styles.css", "styles.css"],
  ["/app.mjs", "app.mjs"],
  ["/i18n.mjs", "i18n.mjs"],
  ["/media/expedition.webp", "media/expedition.webp"],
]);

createServer(async (req, res) => {
  const path = req.url.split("?")[0];
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("Referrer-Policy", "no-referrer");
  res.setHeader(
    "Content-Security-Policy",
    "default-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'; img-src 'self' https:",
  );
  if (path === "/rpc" && req.method === "POST") {
    const headers = { "Content-Type": "application/json" };
    if (req.headers.authorization)
      headers.Authorization = req.headers.authorization;
    const upstream = transport(
      api,
      { method: "POST", headers, timeout: 15000 },
      (reply) => {
        res.writeHead(reply.statusCode, {
          "Content-Type": "application/json",
          "Cache-Control": "no-store",
        });
        reply.on("error", () => res.destroy());
        reply.pipe(res);
      },
    );
    upstream.on("timeout", () => upstream.destroy());
    upstream.on("error", () => {
      if (res.headersSent) return res.destroy();
      res.writeHead(502, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      });
      res.end(JSON.stringify({ error: "networkError" }));
    });
    req.on("error", () => upstream.destroy());
    req.pipe(upstream);
    return;
  }
  const isAsset =
    /^\/assets\/(fleet\/(hero|trail|limited|trd|rubicon)\.jpg|fonts\/(Oswald|Manrope)\.ttf)$/.test(
      path,
    );
  const file = isAsset
    ? new URL(path.slice(8), assets)
    : routes.has(path)
      ? new URL(routes.get(path), root)
      : null;
  if (!file || !["GET", "HEAD"].includes(req.method)) {
    res.writeHead(404).end();
    return;
  }
  try {
    const filename = fileURLToPath(file);
    const { size } = await stat(filename);
    const headers = {
      "Content-Type": extensions[filename.split(".").pop()],
      "Content-Length": size,
    };
    res.writeHead(200, headers);
    if (req.method === "HEAD") res.end();
    else
      createReadStream(filename)
        .on("error", () => res.destroy())
        .pipe(res);
  } catch {
    res.writeHead(404).end();
  }
}).listen(
  Number(flags.port || process.env.WEB_PORT || 3000),
  flags.host || process.env.WEB_HOST || "127.0.0.1",
);

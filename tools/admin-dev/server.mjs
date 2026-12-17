// Local admin dashboard: serves site/ and runs the real edge-function handler
// (supabase/functions/admin/handler.ts) against an in-memory Postgres with all
// migrations + fake users. Never touches Supabase.
//   npm install && npm start  →  http://localhost:8788/admin/?dev
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { makeDb, seedDb, ADMIN_ID } from "./db.mjs";
import { handle } from "../../supabase/functions/admin/handler.ts";

const SITE = new URL("../../site/", import.meta.url).pathname;
const PORT = Number(process.env.PORT ?? 8788);
const db = await makeDb();
await seedDb(db);
await db.exec("set role service_role"); // like the edge function's service key

const deps = {
  adminIds: [ADMIN_ID],
  allowedOrigins: [`http://localhost:${PORT}`],
  // "dev" = the seeded admin; "notadmin" = a signed-in non-admin (for testing the 403)
  getUserId: async (t) => (t === "dev" ? ADMIN_ID : t === "notadmin" ? "00000000-0000-4000-8000-000000000000" : null),
  async rpc(fn, args = {}) {
    if (!/^admin_[a-z_]+$/.test(fn)) throw new Error("bad fn");
    const keys = Object.keys(args);
    const sql = `select public.${fn}(${keys.map((k, i) => `${k} => $${i + 1}`).join(", ")}) as r`;
    return (await db.query(sql, keys.map((k) => args[k]))).rows[0].r;
  },
  signThumbs: async (paths) => Object.fromEntries(paths.map((p) => [p, `/dev-thumb/${encodeURIComponent(p)}`])),
  removeFiles: async (paths) => console.log("would remove from storage:", paths),
};

const TYPES = { ".html": "text/html", ".css": "text/css", ".js": "text/javascript", ".png": "image/png" };

http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`);
  if (url.pathname === "/functions/v1/admin") {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const r = await handle(new Request(url, {
      method: req.method,
      headers: req.headers,
      body: ["GET", "HEAD"].includes(req.method) ? undefined : Buffer.concat(chunks),
    }), deps);
    res.writeHead(r.status, Object.fromEntries(r.headers));
    return res.end(Buffer.from(await r.arrayBuffer()));
  }
  if (url.pathname.startsWith("/dev-thumb/")) { // a colored placeholder instead of a photo
    const hue = [...url.pathname].reduce((a, c) => (a * 31 + c.charCodeAt(0)) % 360, 0);
    res.writeHead(200, { "content-type": "image/svg+xml" });
    return res.end(`<svg xmlns="http://www.w3.org/2000/svg" width="120" height="150"><rect width="120" height="150" fill="hsl(${hue} 45% 75%)"/><circle cx="60" cy="62" r="22" fill="hsl(${hue} 45% 60%)"/></svg>`);
  }
  let file = path.join(SITE, decodeURIComponent(url.pathname));
  if (!file.startsWith(SITE)) { res.writeHead(403); return res.end(); }
  if (fs.existsSync(file) && fs.statSync(file).isDirectory()) file = path.join(file, "index.html");
  if (!fs.existsSync(file)) { res.writeHead(404); return res.end("not found"); }
  res.writeHead(200, { "content-type": TYPES[path.extname(file)] ?? "application/octet-stream" });
  fs.createReadStream(file).pipe(res);
}).listen(PORT, () => console.log(`admin dashboard (fake data): http://localhost:${PORT}/admin/?dev`));

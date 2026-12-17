// phodo `admin` — the request logic, kept free of imports so it can also run
// under Node with a local test database (see docs/ADMIN.md). index.ts wires it
// to Supabase.
//
// Every request: POST { action, ...args } with the admin's own Supabase session
// token in `Authorization: Bearer …`. The token must belong to a user listed in
// ADMIN_USER_IDS, otherwise → 403. Data comes from the admin_* SQL functions
// (migration 0012), which only the service role can run.

export type Deps = {
  adminIds: string[];
  allowedOrigins: string[];
  /** the user id the session token belongs to, or null if it's not valid */
  getUserId(token: string): Promise<string | null>;
  rpc(fn: string, args?: Record<string, unknown>): Promise<unknown>;
  /** short-lived links for photos in the private `posts` bucket: path → url */
  signThumbs(paths: string[]): Promise<Record<string, string>>;
  removeFiles(paths: string[]): Promise<void>;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KINDS = new Set(["report", "caption", "comment", "account"]);

class Bad extends Error {
  status: number;
  constructor(status: number, message: string) { super(message); this.status = status; }
}

function uuid(v: unknown, name: string): string {
  if (typeof v !== "string" || !UUID.test(v)) throw new Bad(400, `${name} must be a uuid`);
  return v;
}
function kind(v: unknown): string {
  if (typeof v !== "string" || !KINDS.has(v)) throw new Bad(400, "unknown kind");
  return v;
}

// find every post object with a thumb_path and give it a thumb_url
async function attachThumbs(data: unknown, d: Deps): Promise<void> {
  const posts: Record<string, unknown>[] = [];
  const walk = (x: unknown) => {
    if (Array.isArray(x)) x.forEach(walk);
    else if (x && typeof x === "object") {
      const o = x as Record<string, unknown>;
      if (typeof o.thumb_path === "string" && o.thumb_path) posts.push(o);
      Object.values(o).forEach(walk);
    }
  };
  walk(data);
  if (!posts.length) return;
  const urls = await d.signThumbs([...new Set(posts.map((p) => p.thumb_path as string))]);
  for (const p of posts) p.thumb_url = urls[p.thumb_path as string] ?? null;
}

export async function handle(req: Request, d: Deps): Promise<Response> {
  const origin = req.headers.get("origin") ?? "";
  const cors: Record<string, string> = {
    "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
    "access-control-allow-methods": "POST, OPTIONS",
    "vary": "origin",
  };
  if (d.allowedOrigins.includes(origin)) cors["access-control-allow-origin"] = origin;
  const json = (status: number, body: unknown) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...cors, "content-type": "application/json", "cache-control": "no-store" },
    });

  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json(405, { error: "POST only" });

  try {
    // ── who is asking? ──
    const token = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
    const uid = token ? await d.getUserId(token) : null;
    if (!uid) return json(401, { error: "sign in first" });
    if (!d.adminIds.includes(uid)) return json(403, { error: "not an admin" });

    const body = await req.json().catch(() => ({})) as Record<string, unknown>;
    const tz = typeof body.tz === "string" && /^[A-Za-z_\/+-]{1,40}$/.test(body.tz) ? body.tz : "UTC";

    switch (body.action) {
      // everything the main screen needs in one go
      case "dashboard": {
        const days = Math.min(Math.max(Number(body.days) || 30, 7), 180);
        const [overview, users, queue] = await Promise.all([
          d.rpc("admin_overview", { days, tz }),
          d.rpc("admin_recent_users", { lim: 50 }),
          d.rpc("admin_queue"),
        ]);
        await attachThumbs(queue, d);
        return json(200, { overview, users, queue, me: uid });
      }
      case "user": {
        const data = await d.rpc("admin_user", { uid: uuid(body.user_id, "user_id") });
        if (!data) return json(404, { error: "no such user" });
        await attachThumbs(data, d);
        return json(200, data);
      }
      case "dismiss":
        await d.rpc("admin_resolve", { k: kind(body.kind), item: String(body.item_id ?? ""), st: "dismissed", admin: uid });
        return json(200, { ok: true });
      case "reopen":
        await d.rpc("admin_reopen", { k: kind(body.kind), item: String(body.item_id ?? "") });
        return json(200, { ok: true });
      case "hide":
        await d.rpc("admin_set_hidden", { pid: uuid(body.post_id, "post_id"), hide: body.hidden !== false, admin: uid });
        return json(200, { ok: true });
      case "delete_post": {
        const paths = await d.rpc("admin_delete_post", { pid: uuid(body.post_id, "post_id"), admin: uid }) as (string | null)[];
        const files = (paths ?? []).filter((p): p is string => !!p);
        if (files.length) await d.removeFiles(files);
        return json(200, { ok: true, removed_files: files.length });
      }
      case "delete_comment":
        await d.rpc("admin_delete_comment", { cid: uuid(body.comment_id, "comment_id"), admin: uid });
        return json(200, { ok: true });
      default:
        return json(400, { error: "unknown action" });
    }
  } catch (e) {
    if (e instanceof Bad) return json(e.status, { error: e.message });
    console.error(e);
    return json(500, { error: "server error" });
  }
}

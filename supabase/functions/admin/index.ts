// phodo `admin` — the server side of the admin dashboard (site/admin).
// The request logic is in handler.ts; this file connects it to Supabase.
//
// Secrets (set once with `npx supabase secrets set`, never committed):
//   ADMIN_USER_IDS   comma-separated user ids allowed in (your own profile id)
//   ADMIN_ORIGINS    optional, comma-separated; default https://phodo.app + localhost:8788
// SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY / SUPABASE_ANON_KEY are provided by Supabase.
// The service key never leaves this function.

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { handle } from "./handler.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(SUPABASE_URL, SERVICE_KEY, { auth: { persistSession: false } });

const list = (v: string | undefined) => (v ?? "").split(",").map((s) => s.trim()).filter(Boolean);
const adminIds = list(Deno.env.get("ADMIN_USER_IDS"));
const allowedOrigins = list(Deno.env.get("ADMIN_ORIGINS")).length
  ? list(Deno.env.get("ADMIN_ORIGINS"))
  : ["https://phodo.app", "https://www.phodo.app", "http://localhost:8788"];

Deno.serve((req) =>
  handle(req, {
    adminIds,
    allowedOrigins,
    async getUserId(token) {
      const { data, error } = await admin.auth.getUser(token);
      return error ? null : data.user?.id ?? null;
    },
    async rpc(fn, args) {
      const { data, error } = await admin.rpc(fn, args ?? {});
      if (error) throw new Error(`${fn}: ${error.message}`);
      return data;
    },
    async signThumbs(paths) {
      const { data, error } = await admin.storage.from("posts").createSignedUrls(paths, 600);
      if (error) throw error;
      const out: Record<string, string> = {};
      for (const s of data ?? []) if (s.path && s.signedUrl) out[s.path] = s.signedUrl;
      return out;
    },
    async removeFiles(paths) {
      const { error } = await admin.storage.from("posts").remove(paths);
      if (error) console.error("storage remove", error);
    },
  })
);

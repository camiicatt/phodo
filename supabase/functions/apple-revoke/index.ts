// phodo `apple-revoke` — cancels someone's Sign in with Apple login when they
// delete their account (an App Store rule: deleting the account must also
// revoke the Apple login).
//
// The app asks Apple once more right before deleting, then calls this with:
//   { "code": "<authorizationCode from Apple>" }
// This swaps the code for a token and tells Apple to revoke it.
//
// The caller must be signed in, and with Apple.
//
// Secrets (set once with `npx supabase secrets set`, never committed):
//   APPLE_SIGNIN_KEY_ID       10-character ID of a key with "Sign in with Apple" turned on
//                             (developer.apple.com → Keys; it can be the same key as push)
//   APPLE_SIGNIN_PRIVATE_KEY  contents of that key's AuthKey_XXXXXXXXXX.p8 file
//   APPLE_TEAM_ID             PRRWSX8GBA
//   APPLE_CLIENT_ID           app.phodo (optional, this is the default)

import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const KEY_ID = Deno.env.get("APPLE_SIGNIN_KEY_ID") ?? "";
const PRIVATE_KEY = (Deno.env.get("APPLE_SIGNIN_PRIVATE_KEY") ?? "").replace(/\\n/g, "\n");
const TEAM_ID = Deno.env.get("APPLE_TEAM_ID") ?? "PRRWSX8GBA";
const CLIENT_ID = Deno.env.get("APPLE_CLIENT_ID") ?? "app.phodo";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

/// Apple wants a short-lived JWT signed with phodo's key as the "client secret".
async function clientSecret(): Promise<string> {
  const key = await importPKCS8(PRIVATE_KEY, "ES256");
  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: KEY_ID })
    .setIssuer(TEAM_ID)
    .setSubject(CLIENT_ID)
    .setAudience("https://appleid.apple.com")
    .setIssuedAt()
    .setExpirationTime("5m")
    .sign(key);
}

async function apple(path: string, form: Record<string, string>): Promise<Response> {
  return await fetch(`https://appleid.apple.com/auth/${path}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(form),
  });
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);
  if (!KEY_ID || !PRIVATE_KEY) return json({ error: "apple key not set up" }, 500);

  const asCaller = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
  });
  const { data: { user } } = await asCaller.auth.getUser();
  if (!user) return json({ error: "sign in first" }, 401);
  if (!(user.identities ?? []).some((i) => i.provider === "apple")) return json({ error: "not an apple account" }, 400);

  const body = await req.json().catch(() => ({}));
  const code = String(body.code ?? "");
  if (!code) return json({ error: "code needed" }, 400);

  const secret = await clientSecret();

  // 1. the one-time code → a token for this person
  const tokenRes = await apple("token", {
    client_id: CLIENT_ID, client_secret: secret, code, grant_type: "authorization_code",
  });
  const tokens = await tokenRes.json().catch(() => ({}));
  const token = tokens.refresh_token ?? tokens.access_token;
  if (!tokenRes.ok || !token) {
    console.error("apple token failed", tokenRes.status, tokens);
    return json({ error: "apple didn't accept the code" }, 502);
  }

  // 2. revoke it: Apple forgets that this person signed in to phodo
  const revokeRes = await apple("revoke", {
    client_id: CLIENT_ID, client_secret: secret, token,
    token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
  });
  if (!revokeRes.ok) {
    console.error("apple revoke failed", revokeRes.status, await revokeRes.text());
    return json({ error: "apple didn't revoke" }, 502);
  }
  return json({ revoked: true });
});

// Throwaway local Postgres (PGlite) with Supabase-like stubs, all phodo migrations,
// and seed data. Usage: import { makeDb } from "./db.mjs"
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
import path from "node:path";

const MIG = new URL("../../supabase/migrations/", import.meta.url).pathname;
export const ADMIN_ID = "7f3b6736-5d7e-4b33-9fe5-54baa121223c";

const STUBS = `
create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
create schema auth; create schema storage;
grant usage on schema auth, storage to anon, authenticated, service_role;
create table auth.users (id uuid primary key default gen_random_uuid(), email text,
  created_at timestamptz not null default now(), last_sign_in_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create function auth.role() returns text language sql stable as $$ select current_user::text $$;
create table storage.buckets (id text primary key, name text, public boolean);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text);
alter table storage.objects enable row level security;
grant all on storage.objects to anon, authenticated, service_role;
create function storage.foldername(name text) returns text[] language sql immutable as $$
  select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
`;

// deterministic random
let seed = 7;
const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
const pick = (a) => a[Math.floor(rnd() * a.length)];
const uuid = () => "xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx".replace(/x/g, () => Math.floor(rnd() * 16).toString(16));

export async function makeDb({ dataDir } = {}) {
  const db = new PGlite(dataDir);
  await db.exec(STUBS);
  for (const f of fs.readdirSync(MIG).filter((f) => f.endsWith(".sql")).sort()) {
    try { await db.exec(fs.readFileSync(path.join(MIG, f), "utf8")); }
    catch (e) { throw new Error(`${f}: ${e.message}`); }
  }
  return db;
}

export async function seedDb(db) {
  const H = 3600e3, D = 24 * H, now = Date.now();
  const ts = (ms) => new Date(ms).toISOString();
  const users = [];
  const addUser = async (username, createdAgoMs, opts = {}) => {
    const id = opts.id ?? uuid();
    const created = ts(now - createdAgoMs);
    await db.query(`insert into auth.users (id, email, created_at, last_sign_in_at) values ($1,$2,$3,$3)`,
      [id, `${username.replace(/\./g, "")}@example.test`, created]);
    await db.query(`insert into profiles (id, username, display_name, created_at, is_13_plus) values ($1,$2,$3,$4,true)`,
      [id, username, username.split(/[._]/)[0], created]);
    const u = { id, username, created: now - createdAgoMs };
    users.push(u);
    return u;
  };
  const addPost = async (u, agoMs, { caption = "", visibility = "friends", tags = [] } = {}) => {
    const id = uuid();
    const created = now - agoMs;
    await db.query(`insert into posts (id, user_id, local_date, caption, tags, image_path, thumb_path, width, height, tint, visibility, created_at)
      values ($1,$2,$3,$4,$5,$6,$7,1080,1350,$8,$9,$10)`,
      [id, u.id, ts(created).slice(0, 10), caption, tags, `${u.id}/${id}/full.jpg`, `${u.id}/${id}/thumb.jpg`,
       pick(["#C4BAEA", "#B9D8C2", "#F3C9B1", "#AFCBEA", "#F1E3A6", "#EBB8C6"]), visibility, ts(created)]);
    return id;
  };
  const addComment = (u, postId, body, agoMs) =>
    db.query(`insert into comments (post_id, user_id, body, created_at) values ($1,$2,$3,$4)`, [postId, u.id, body, ts(now - agoMs)]);
  const report = (by, { post, user, reason, agoMs }) =>
    db.query(`insert into reports (reporter, post_id, user_id, reason, created_at) values ($1,$2,$3,$4,$5)`,
      [by.id, post ?? null, user ?? null, reason, ts(now - agoMs)]);

  const admin = await addUser("camicat", 60 * D, { id: ADMIN_ID });
  const names = ["maya", "leo", "june", "otto", "rae", "sol", "ivy", "nico", "bea", "theo", "wren", "kai", "lu", "remy",
    "zoe", "finn", "ada", "eli", "noor", "sam", "tess", "milo", "pia", "jo", "dex", "uma", "cleo", "hugo", "isla", "ravi"];
  const sfx = ["", ".photos", "_", ".k", "2", ".jpg", "_daily", ".x"];
  // slow trickle for a month, then the reddit wave in the last 3 days
  for (let i = 0; i < 24; i++) await addUser(`${pick(names)}${pick(sfx)}${i}`, (4 + rnd() * 26) * D);
  for (let i = 0; i < 46; i++) await addUser(`${pick(names)}${pick(sfx)}r${i}`, rnd() * 3 * D);
  // people who got a code but never claimed a username
  for (let i = 0; i < 12; i++)
    await db.query(`insert into auth.users (email, created_at) values ($1,$2)`, [`lurker${i}@example.test`, ts(now - rnd() * 3 * D)]);

  const normal = users.slice();
  const nice = ["so cute", "awww", "love this", "omg the light", "🥹", "need this", "ok wow", "cozy", "the colors!!"];
  const caps = ["morning walk", "coffee before chaos", "she's asleep finally", "sunset from the roof", "", "new plant",
    "rainy day", "#tbt to summer", "a quiet one", "lunch"];
  const allPosts = [];
  for (const u of normal) {
    const age = now - u.created;
    const count = rnd() < 0.3 ? 0 : 1 + Math.floor(rnd() * Math.min(10, age / D + 1));
    for (let k = 0; k < count; k++) {
      const vis = pick(["friends", "friends", "friends", "public", "private"]);
      const id = await addPost(u, rnd() * age, { caption: pick(caps), visibility: vis });
      allPosts.push({ id, u, vis });
    }
  }
  // friendships
  for (const u of normal) for (let k = 0; k < 3; k++) {
    const v = pick(normal);
    if (v.id !== u.id) await db.query(`insert into friendships (requester, addressee, status, created_at) values ($1,$2,$3,$4) on conflict do nothing`,
      [u.id, v.id, rnd() < 0.8 ? "accepted" : "pending", ts(Math.max(u.created, v.created) + rnd() * H)]);
  }
  // nice comments
  const visible = allPosts.filter((p) => p.vis !== "private");
  for (let k = 0; k < 120; k++) {
    const p = pick(visible), u = pick(normal);
    await addComment(u, p.id, pick(nice), Math.min(now - u.created, rnd() * 10 * D));
  }

  // ── trouble ──
  const bot = await addUser("free.gifts.4u", 5 * H);
  for (let k = 0; k < 30; k++) {
    const v = normal[k + 20];
    await db.query(`insert into friendships (requester, addressee, created_at) values ($1,$2,$3) on conflict do nothing`,
      [bot.id, v.id, ts(now - rnd() * 50 * 60e3)]);
  }
  for (let k = 0; k < 5; k++) await addComment(bot, visible[k * 3].id, "check my bio for free stuff", (5 + k * 7) * 60e3);
  await addComment(bot, visible[1].id, "dm me on telegram", 3 * 60e3);

  const mean = await addUser("mean.guy", 2 * D);
  const meanPost = await addPost(mean, 20 * H, { caption: "everyone in this town is stupid stfu", visibility: "public" });
  await report(normal[3], { post: meanPost, reason: "bullying", agoMs: 18 * H });
  await report(normal[8], { post: meanPost, reason: "hate", agoMs: 10 * H });

  const spammy = await addUser("glowup.deals", 30 * H);
  await addPost(spammy, 26 * H, { caption: "50% off lashes!! shop at www.glowdeals.shop", visibility: "public", tags: ["sale"] });

  const flooder = await addUser("lots.of.pics", 3 * D);
  for (let k = 0; k < 14; k++) await addPost(flooder, k * 1.5 * H + 600e3, { caption: `pic ${k + 1}`, visibility: "friends" });

  // a "just me" post with a mean caption — nobody reported it, so it must NOT show
  const quiet = normal[5];
  await addPost(quiet, 4 * H, { caption: "my boss is a bitch today", visibility: "private" });
  // a "just me" post that WAS reported (shows, because it's reported)
  const priv = normal[6];
  const privPost = await addPost(priv, 30 * H, { caption: "for my eyes only", visibility: "private" });
  await report(normal[7], { post: privPost, reason: "inappropriate", agoMs: 6 * H });

  const creep = await addUser("watching.u", 20 * D);
  for (const by of [normal[1], normal[2], normal[4]]) {
    await db.query(`insert into blocks (blocker, blocked) values ($1,$2)`, [by.id, creep.id]);
    await report(by, { user: creep.id, reason: "keeps messaging me / creepy", agoMs: rnd() * 2 * D });
  }
  // a plain report on a normal post
  await report(normal[10], { post: visible[4].id, reason: "spam", agoMs: 3 * H });

  return { admin, users, meanPost, privPost, bot, creep, quiet };
}

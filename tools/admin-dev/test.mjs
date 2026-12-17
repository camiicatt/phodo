import { makeDb, seedDb, ADMIN_ID } from "./db.mjs";
import assert from "node:assert/strict";

const db = await makeDb();
const s = await seedDb(db);
const q1 = async (sql, p) => (await db.query(sql, p)).rows[0];
const asUser = async (uid, fn) => {
  await db.exec(`set role authenticated; select set_config('request.jwt.claim.sub', '${uid}', false);`);
  try { return await fn(); } finally { await db.exec(`reset role; select set_config('request.jwt.claim.sub', '', false);`); }
};
const fails = async (p, label) => { await assert.rejects(p, undefined, label); console.log("  ✓ refused:", label); };

// ── admin functions run as superuser / service role ──
await db.exec("set role service_role");
const ov = (await q1(`select admin_overview(30, 'America/Chicago') as j`)).j;
console.log("totals", ov.totals, "days", ov.daily.length);
const queue = (await q1(`select admin_queue() as j`)).j;
console.log("queue:", queue.map((i) => `${i.kind}:${i.user?.username}:${i.why ?? i.reason ?? (i.reasons ?? []).join("; ")}`));
const users = (await q1(`select admin_recent_users(5) as j`)).j;
console.log("recent:", users.map((u) => `${u.username} posts=${u.posts}`));
await db.exec("reset role");

// privacy: unreported private mean caption must not show; reported private post must
assert(!JSON.stringify(queue).includes("my boss is"), "unreported private post leaked");
assert(queue.some((i) => i.kind === "report" && i.post?.id === s.privPost), "reported private post missing");
assert(queue.some((i) => i.kind === "account" && i.user.username === "free.gifts.4u"));
assert(queue.some((i) => i.kind === "account" && i.user.username === "lots.of.pics"));
assert(queue.some((i) => i.kind === "account" && i.user.username === "watching.u"));
assert(queue.some((i) => i.kind === "caption" && i.user.username === "mean.guy"));
assert(queue.some((i) => i.kind === "caption" && i.user.username === "glowup.deals"));
assert(queue.some((i) => i.kind === "comment" && i.user.username === "free.gifts.4u"));
const detail = (await q1(`select admin_user($1) as j`, [s.quiet.id])).j;
assert(!JSON.stringify(detail).includes("my boss is"), "private post in user detail");
console.log("✓ privacy filters");

// ── lockdown: a signed-in app user can't reach any of it ──
const someone = s.users[3].id;
await asUser(someone, async () => {
  await fails(db.query(`select admin_queue()`), "authenticated → admin_queue");
  await fails(db.query(`select admin_user($1)`, [someone]), "authenticated → admin_user");
  await fails(db.query(`select admin_set_hidden($1, false, $2)`, [s.meanPost, someone]), "authenticated → admin_set_hidden");
  await fails(db.query(`select * from mod_reviews`), "authenticated → mod_reviews");
});
await db.exec(`set role anon`);
await fails(db.query(`select admin_overview()`), "anon → admin_overview");
await db.exec(`reset role`);

// ── hide: post vanishes for others, author can't unhide, reports close ──
const meanAuthor = (await q1(`select user_id from posts where id=$1`, [s.meanPost])).user_id;
const viewer = s.users[3].id; // public post, so any signed-in person sees it
const sees = () => asUser(viewer, async () => (await db.query(`select 1 from posts where id=$1`, [s.meanPost])).rows.length);
assert.equal(await sees(), 1);
await db.query(`select admin_set_hidden($1, true, $2)`, [s.meanPost, ADMIN_ID]);
assert.equal(await sees(), 0, "hidden post still visible to others");
await asUser(meanAuthor, async () => {
  assert.equal((await db.query(`select 1 from posts where id=$1`, [s.meanPost])).rows.length, 1, "author lost own post");
  await db.query(`update posts set hidden_by_admin=false, caption='edited' where id=$1`, [s.meanPost]);
});
assert.equal((await q1(`select hidden_by_admin, caption from posts where id=$1`, [s.meanPost])).hidden_by_admin, true, "author unhid it");
const q2 = (await q1(`select admin_queue() as j`)).j;
assert(!q2.some((i) => i.post?.id === s.meanPost && i.kind !== "account"), "hidden post still in queue");
await db.query(`select admin_set_hidden($1, false, $2)`, [s.meanPost, ADMIN_ID]);
assert.equal(await sees(), 1, "unhidden post still invisible");
assert.equal((await q1(`select admin_queue() as j`)).j.filter((i) => i.kind === "report" && i.post?.id === s.meanPost).length, 2, "unhide didn't reopen reports");
await db.query(`select admin_set_hidden($1, true, $2)`, [s.meanPost, ADMIN_ID]);
console.log("✓ hide / unhide");

// ── dismiss / reopen ──
const acct = q2.find((i) => i.kind === "account" && i.user.username === "watching.u");
await db.query(`select admin_resolve('account', $1, 'dismissed', $2)`, [acct.item_id, ADMIN_ID]);
assert(!(await q1(`select admin_queue() as j`)).j.some((i) => i.item_id === acct.item_id));
await db.query(`select admin_reopen('account', $1)`, [acct.item_id]);
assert((await q1(`select admin_queue() as j`)).j.some((i) => i.item_id === acct.item_id));
console.log("✓ dismiss/reopen");

// ── delete post returns its files, reports stay closed ──
const paths = (await q1(`select admin_delete_post($1, $2) as j`, [s.privPost, ADMIN_ID])).j;
assert.equal(paths.length, 2);
assert(!(await q1(`select admin_queue() as j`)).j.some((i) => i.kind === "report" && i.reason === "inappropriate"));
const privAuthor = s.users[6].id;
assert.equal(Number((await q1(`select admin_reports_against($1) as n`, [privAuthor])).n), 1, "report lost its author after delete");
console.log("✓ delete post", paths.length, "files");
console.log("\nall good");

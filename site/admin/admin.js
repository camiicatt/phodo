// phodo admin dashboard. Signs in with Supabase email codes (public anon key),
// then asks the `admin` edge function for everything. No data is readable
// without an admin's session; the function checks that on every request.
//
// Local testing: on localhost, `?dev` skips sign-in and talks to the local
// test server (see docs/ADMIN.md).

const cfg = window.PHODO_ADMIN ?? {};
const DEV = ["localhost", "127.0.0.1"].includes(location.hostname) && new URLSearchParams(location.search).has("dev");
const FN_URL = DEV ? "/functions/v1/admin" : `${cfg.supabaseUrl}/functions/v1/admin`;
const TZ = Intl.DateTimeFormat().resolvedOptions().timeZone;

const $ = (id) => document.getElementById(id);
let supabase = null;
let token = DEV ? "dev" : null;
let state = { queue: [], filter: "all" };

// tiny element builder; text always goes in as text (never HTML)
function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs ?? {})) {
    if (v == null || v === false) continue;
    if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (k === "class") el.className = v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const kid of kids.flat()) if (kid != null && kid !== false) el.append(kid instanceof Node ? kid : String(kid));
  return el;
}
const ago = (iso) => {
  const s = (Date.now() - new Date(iso)) / 1000;
  if (s < 3600) return `${Math.max(1, Math.round(s / 60))}m ago`;
  if (s < 86400) return `${Math.round(s / 3600)}h ago`;
  return `${Math.round(s / 86400)}d ago`;
};
const day = (iso) => new Date(iso).toLocaleDateString(undefined, { month: "short", day: "numeric" });

function toast(msg, undo) {
  const t = $("toast");
  t.replaceChildren(h("span", {}, msg), undo ? h("button", { onclick: () => { t.hidden = true; undo(); } }, "undo") : "");
  t.hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => (t.hidden = true), 6000);
}

async function api(action, args = {}) {
  const headers = { "content-type": "application/json", authorization: `Bearer ${token}` };
  if (!DEV) headers.apikey = cfg.anonKey;
  const res = await fetch(FN_URL, { method: "POST", headers, body: JSON.stringify({ action, tz: TZ, ...args }) });
  const body = await res.json().catch(() => ({}));
  if (res.status === 401 && !DEV) { await supabase?.auth.signOut(); showSignIn("session ended, sign in again"); }
  if (!res.ok) throw new Error(body.error ?? `error ${res.status}`);
  return body;
}

// ───────── sign in ─────────
function showSignIn(msg = "") {
  $("app").hidden = true;
  $("signin").hidden = false;
  $("signinMsg").textContent = msg;
  $("who").replaceChildren();
}

async function boot() {
  if (DEV) return start("dev mode");
  if (!cfg.supabaseUrl || cfg.supabaseUrl.includes("YOUR-PROJECT")) {
    showSignIn("fill in site/admin/config.js first (see docs/ADMIN.md)");
    return;
  }
  const { createClient } = await import("https://esm.sh/@supabase/supabase-js@2.45.4");
  supabase = createClient(cfg.supabaseUrl, cfg.anonKey, { auth: { storageKey: "phodo-admin" } });
  supabase.auth.onAuthStateChange((_e, session) => { token = session?.access_token ?? null; });
  const { data } = await supabase.auth.getSession();
  if (data.session) { token = data.session.access_token; start(data.session.user.email); }
  else showSignIn();

  let email = "";
  $("emailForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    email = $("email").value.trim();
    const { error } = await supabase.auth.signInWithOtp({ email, options: { shouldCreateUser: false } });
    if (error) return ($("signinMsg").textContent = error.message);
    $("emailForm").hidden = true; $("codeForm").hidden = false; $("signinMsg").textContent = "code sent ✉︎";
    $("code").focus();
  });
  $("codeForm").addEventListener("submit", async (e) => {
    e.preventDefault();
    const { data, error } = await supabase.auth.verifyOtp({ email, token: $("code").value.trim(), type: "email" });
    if (error) return ($("signinMsg").textContent = error.message);
    token = data.session.access_token;
    start(email);
  });
}

async function start(label) {
  $("signin").hidden = true;
  $("who").replaceChildren(
    h("span", {}, label),
    h("button", { class: "btn", onclick: load }, "refresh"),
    DEV ? "" : h("button", { class: "btn", onclick: async () => { await supabase.auth.signOut(); token = null; showSignIn(); } }, "sign out"),
  );
  try { await load(); $("app").hidden = false; }
  catch (e) { showSignIn(e.message === "not an admin" ? "that account isn't an admin." : e.message); }
}

// ───────── main screen ─────────
async function load() {
  const d = await api("dashboard", { days: 30 });
  state.queue = d.queue;
  renderTiles(d.overview.totals);
  const daily = d.overview.daily;
  renderBars($("chartSignups"), "signups per day", "new usernames claimed · last 30 days", daily, "signups",
    (r) => `${r.signups} signups · ${r.logins} sign-ins created`);
  renderBars($("chartPosts"), "posts per day", "all visibilities, counts only", daily, "posts",
    (r) => `${r.posts} posts · ${r.comments} comments`);
  renderBars($("chartPosters"), "active posters per day", "people who posted at least once", daily, "posters",
    (r) => `${r.posters} people posted`);
  renderQueue();
  renderUsers(d.users);
}

function renderTiles(t) {
  const tile = (n, l, alert) => h("div", { class: `tile${alert ? " alert" : ""}` }, h("div", { class: "n" }, n.toLocaleString()), h("div", { class: "l" }, l));
  $("tiles").replaceChildren(
    tile(t.users, "people"),
    tile(t.signups_today, "new today"),
    tile(t.signups_7d, "new this week"),
    tile(t.no_username, "got a code, no username yet"),
    tile(t.posted_ever, "have posted"),
    tile(t.posts_today, "posts today"),
    tile(t.posters_7d, "posted this week"),
    tile(t.open_reports, "open reports", t.open_reports > 0),
  );
}

// one series → one color, no legend; the title names it. Hover shows the day.
function renderBars(box, title, sub, rows, key, tipText) {
  const W = 600, H = 150, padL = 26, padB = 18, gap = 2;
  const max = Math.max(1, ...rows.map((r) => r[key]));
  const nice = max <= 4 ? max : Math.ceil(max / 4) * 4;
  const bw = (W - padL) / rows.length;
  const y = (v) => (H - padB) * (1 - v / nice);
  const NS = "http://www.w3.org/2000/svg";
  const s = (tag, a) => { const e = document.createElementNS(NS, tag); for (const k in a) e.setAttribute(k, a[k]); return e; };
  const svg = s("svg", { viewBox: `0 0 ${W} ${H}`, preserveAspectRatio: "none", role: "img", "aria-label": title });
  for (const v of [0, nice / 2, nice]) {
    svg.append(s("line", { class: "grid", x1: padL, x2: W, y1: y(v), y2: y(v) }));
    const t = s("text", { class: "axis", x: padL - 6, y: y(v) + 3, "text-anchor": "end" }); t.textContent = v; svg.append(t);
  }
  const tip = h("div", { class: "tip", hidden: true });
  rows.forEach((r, i) => {
    const x = padL + i * bw + gap / 2, v = r[key], top = y(v), hgt = (H - padB) - top;
    const last = i === rows.length - 1;
    if (v > 0) {
      const rad = Math.min(4, hgt, (bw - gap) / 2);
      // rounded top, square bottom on the baseline
      svg.append(s("path", { class: `bar${last ? " hot" : ""}`,
        d: `M${x},${H - padB} V${top + rad} q0,-${rad} ${rad},-${rad} H${x + bw - gap - rad} q${rad},0 ${rad},${rad} V${H - padB} Z` }));
    }
    if (i % 7 === (rows.length - 1) % 7) {
      const t = s("text", { class: "axis", x: x + (bw - gap) / 2, y: H - 4, "text-anchor": "middle" });
      t.textContent = day(r.day + "T12:00:00"); svg.append(t);
    }
    const hit = s("rect", { class: "hit", x: padL + i * bw, y: 0, width: bw, height: H });
    hit.addEventListener("mouseenter", () => {
      tip.textContent = `${day(r.day + "T12:00:00")} · ${tipText(r)}`;
      const bb = svg.getBoundingClientRect(), bx = box.getBoundingClientRect();
      tip.style.left = `${bb.left - bx.left + (x + (bw - gap) / 2) / W * bb.width}px`;
      tip.style.top = `${bb.top - bx.top + Math.min(top, H - padB - 4) / H * bb.height}px`;
      tip.hidden = false;
    });
    hit.addEventListener("mouseleave", () => (tip.hidden = true));
    svg.append(hit);
  });
  const total = rows.reduce((a, r) => a + r[key], 0);
  box.replaceChildren(h("h3", {}, title), h("div", { class: "sub" }, `${sub} · today ${rows.at(-1)[key]} · total ${total}`), svg, tip);
}

// ───────── moderation queue ─────────
const KIND_LABEL = { report: "report", account: "suspicious account", comment: "comment", caption: "caption" };

function renderQueue() {
  const counts = { all: state.queue.length };
  for (const i of state.queue) counts[i.kind] = (counts[i.kind] ?? 0) + 1;
  $("queueCount").textContent = state.queue.length ? `${state.queue.length} to look at` : "all clear";
  $("queueFilter").replaceChildren(...["all", "report", "account", "comment", "caption"].map((k) =>
    h("button", { class: "chip", role: "tab", "aria-selected": String(state.filter === k),
      onclick: () => { state.filter = k; renderQueue(); } },
      `${k === "all" ? "all" : KIND_LABEL[k] + "s"} ${counts[k] ?? 0}`)));
  const items = state.queue.filter((i) => state.filter === "all" || i.kind === state.filter);
  $("queue").replaceChildren(...(items.length ? items.map(queueItem) : [h("div", { class: "card empty" }, "nothing here ☾")]));
}

function thumb(post, cls = "thumb") {
  if (!post) return h("div", { class: cls }, "no post");
  if (post.thumb_url) return h("img", { class: `${cls}${post.hidden ? " hiddenpost" : ""}`, src: post.thumb_url, alt: "", loading: "lazy" });
  return h("div", { class: cls }, post.caption ? "text post" : "no photo");
}

function queueItem(i) {
  const u = i.user;
  const userLink = u ? h("button", { class: "link", onclick: () => openUser(u.id) }, `@${u.username}`) : h("span", { class: "mono" }, "deleted user");
  const isNew = u && Date.now() - new Date(u.created_at) < 7 * 864e5;
  const what = h("div", { class: "what" },
    h("span", { class: `tag ${i.kind === "report" ? "report" : i.kind === "account" ? "account" : "warn"}` }, KIND_LABEL[i.kind]),
    i.why ? h("span", { class: "tag plain" }, i.why) : "",
    isNew ? h("span", { class: "tag plain" }, `new · joined ${ago(u.created_at)}`) : "",
    i.post?.visibility ? h("span", { class: "tag plain" }, i.post.visibility === "private" ? "just me" : i.post.visibility) : "",
    i.post?.hidden ? h("span", { class: "tag plain" }, "hidden") : "",
    h("span", { class: "mono" }, ago(i.at)));

  let body;
  if (i.kind === "report") {
    body = [h("div", {}, i.reporter ? h("span", { class: "mono" }, `@${i.reporter.username} reported `) : "", userLink,
              i.post ? h("span", { class: "mono" }, "’s post") : ""),
            h("div", { class: "quote" }, `“${i.reason}”`),
            i.post?.caption ? h("div", { class: "mono" }, `caption: ${i.post.caption}`) : "",
            i.post === null && !i.user ? h("div", { class: "mono" }, "the post was deleted") : "",
            i.others > 0 ? h("div", { class: "mono" }, `+${i.others} other report${i.others > 1 ? "s" : ""} on the same thing`) : ""];
  } else if (i.kind === "account") {
    body = [userLink, h("ul", { class: "reasons" }, ...i.reasons.map((r) => h("li", {}, r)))];
  } else if (i.kind === "comment") {
    body = [h("div", {}, userLink, h("span", { class: "mono" }, ` commented on @${i.post?.owner ?? "?"}’s post`)),
            h("div", { class: "quote" }, `“${i.body}”`)];
  } else {
    body = [userLink, h("div", { class: "quote" }, i.post.caption || "(no caption)"),
            i.post.tags?.length ? h("div", { class: "mono" }, i.post.tags.map((t) => `#${t}`).join(" ")) : ""];
  }

  const acts = [h("button", { class: "btn", onclick: (e) => dismiss(i, e.target) }, "dismiss")];
  if (i.post?.id) {
    acts.push(i.post.hidden
      ? h("button", { class: "btn", onclick: (e) => hidePost(i.post.id, false, e.target) }, "unhide post")
      : h("button", { class: "btn", onclick: (e) => hidePost(i.post.id, true, e.target) }, "hide post"));
    acts.push(h("button", { class: "btn danger", onclick: (e) => deletePost(i.post.id, e.target) }, "delete post"));
  }
  if (i.kind === "comment") acts.push(h("button", { class: "btn danger", onclick: (e) => deleteComment(i.item_id, e.target) }, "delete comment"));
  if (u) acts.push(h("button", { class: "btn", onclick: () => openUser(u.id) }, "user details"));

  return h("article", { class: "card item" },
    i.kind === "account" ? h("div", { class: "thumb" }, "@") : thumb(i.post),
    h("div", {}, what, ...body),
    h("div", { class: "actions" }, ...acts));
}

async function act(btn, fn, msg, undo) {
  if (btn) btn.disabled = true;
  try { await fn(); toast(msg, undo); await load(); if ($("userDialog").open && openUser.current) await openUser(openUser.current); }
  catch (e) { toast(e.message); if (btn) btn.disabled = false; }
}
const dismiss = (i, btn) => act(btn, () => api("dismiss", { kind: i.kind, item_id: i.item_id }), "dismissed",
  () => act(null, () => api("reopen", { kind: i.kind, item_id: i.item_id }), "back in the queue"));
const hidePost = (id, hidden, btn) => act(btn, () => api("hide", { post_id: id, hidden }),
  hidden ? "post hidden from everyone but its author" : "post visible again",
  hidden ? () => act(null, () => api("hide", { post_id: id, hidden: false }), "post visible again") : null);
const deletePost = (id, btn) => {
  if (!confirm("Delete this post and its photos for good? This can't be undone.")) return;
  return act(btn, () => api("delete_post", { post_id: id }), "post deleted");
};
const deleteComment = (id, btn) => {
  if (!confirm("Delete this comment for good?")) return;
  return act(btn, () => api("delete_comment", { comment_id: id }), "comment deleted");
};

// ───────── people ─────────
function renderUsers(users) {
  $("users").replaceChildren(
    h("thead", {}, h("tr", {}, h("th", {}, "username"), h("th", {}, "joined"), h("th", {}, "posted?"),
      h("th", { class: "num" }, "posts"), h("th", { class: "num" }, "friends"), h("th", { class: "num" }, "requests sent"), h("th", { class: "num" }, "reports"))),
    h("tbody", {}, ...users.map((u) => h("tr", { onclick: () => openUser(u.id) },
      h("td", {}, `@${u.username}`, u.display_name ? h("span", { class: "mono" }, `  ${u.display_name}`) : ""),
      h("td", { class: "mono" }, `${day(u.created_at)} · ${ago(u.created_at)}`),
      h("td", {}, u.posts > 0 ? "yes" : h("span", { class: "mono" }, "not yet")),
      h("td", { class: "num" }, u.posts), h("td", { class: "num" }, u.friends), h("td", { class: "num" }, u.requests_sent),
      h("td", { class: "num" }, u.reports > 0 ? h("b", {}, u.reports) : 0)))));
}

async function openUser(id) {
  openUser.current = id;
  const dlg = $("userDialog");
  if (!dlg.open) { $("userBody").replaceChildren(h("p", { class: "mono" }, "loading…")); dlg.showModal(); }
  let d;
  try { d = await api("user", { user_id: id }); }
  catch (e) { $("userBody").replaceChildren(h("p", { class: "err" }, e.message)); return; }
  const p = d.profile, c = d.counts;
  const kv = (n, l) => h("div", {}, h("b", {}, n), h("span", {}, l));
  $("userBody").replaceChildren(
    h("div", { class: "dhead" },
      h("div", {}, h("h2", {}, `@${p.username}`),
        h("div", { class: "mono" }, [p.display_name, d.email, `joined ${day(p.created_at)} (${ago(p.created_at)})`,
          d.last_sign_in_at ? `last sign-in ${ago(d.last_sign_in_at)}` : null].filter(Boolean).join(" · ")),
        p.bio ? h("p", {}, p.bio) : ""),
      h("button", { class: "btn", onclick: () => { dlg.close(); openUser.current = null; } }, "close")),
    h("div", { class: "kv" },
      kv(c.posts, `posts (${c.private_posts} just me)`), kv(c.friends, "friends"),
      kv(c.requests_sent_pending, "requests sent, pending"), kv(c.requests_received_pending, "requests received"),
      kv(c.comments, "comments"), kv(c.blocked_by, "people blocked them"), kv(c.reports, "reports against")),
    h("h3", {}, "posts"),
    h("p", { class: "mono" }, "“just me” posts only show here if someone reported them."),
    d.posts.length ? h("div", { class: "pgrid" }, ...d.posts.map((po) => h("div", { class: "pcard" },
      thumb(po),
      h("div", {}, po.caption || h("span", { class: "mono" }, "(no caption)")),
      h("div", { class: "mono" }, `${po.visibility === "private" ? "just me" : po.visibility} · ${day(po.created_at)}${po.hidden ? " · hidden" : ""}${po.reports ? ` · ${po.reports} report${po.reports > 1 ? "s" : ""}` : ""}`),
      h("div", { class: "acts" },
        h("button", { class: "btn", onclick: (e) => hidePost(po.id, !po.hidden, e.target) }, po.hidden ? "unhide" : "hide"),
        h("button", { class: "btn danger", onclick: (e) => deletePost(po.id, e.target) }, "delete")))))
      : h("p", { class: "mono" }, "no posts to show"),
    h("h3", {}, "comments"),
    d.comments.length ? h("ul", { class: "list" }, ...d.comments.map((cm) => h("li", {},
      h("span", {}, `“${cm.body}”`, h("span", { class: "mono" }, `  on @${cm.on_user} · ${ago(cm.created_at)}`)),
      h("button", { class: "btn danger", onclick: (e) => deleteComment(cm.id, e.target) }, "delete"))))
      : h("p", { class: "mono" }, "none"),
    h("h3", {}, "reports about them"),
    d.reports.length ? h("ul", { class: "list" }, ...d.reports.map((r) => h("li", {},
      h("span", {}, `“${r.reason}”`, h("span", { class: "mono" }, `  by @${r.reporter ?? "deleted"} · ${r.post_id ? "on a post" : "about the account"} · ${ago(r.created_at)}`)),
      h("span", { class: "mono" }, r.reviewed ? "handled" : "open"))))
      : h("p", { class: "mono" }, "none"),
  );
}

boot();

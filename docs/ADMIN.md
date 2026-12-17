# phodo admin dashboard

Use it to watch who's signing up and catch bad content early. It's at **phodo.app/admin**.

```mermaid
flowchart LR
    B[browser<br/>phodo.app/admin] -- "1 · email code<br/>(public anon key)" --> AUTH[Supabase Auth]
    B -- "2 · POST + your session token" --> FN[edge function<br/>admin]
    FN -- "is this user in<br/>ADMIN_USER_IDS?" --> FN
    FN -- service key<br/>(never leaves the function) --> DB[(admin_* SQL functions<br/>service role only)]
    FN -- signed 10-min links --> ST[(posts bucket)]
```

- **The page** (`site/admin/`) is static and holds no data and no secrets. It signs you in with the same email code as the app, using the public anon key. `shouldCreateUser: false` means the page can't create new accounts.
- **The `admin` edge function** (`supabase/functions/admin/`) checks your session token on every request and only answers user ids listed in the `ADMIN_USER_IDS` secret. Everyone else gets a 401 or 403. It only accepts requests from `phodo.app` and `localhost:8788`.
- **The SQL** (`supabase/migrations/0012_admin.sql`) adds `admin_*` functions that only the service role can run. The new `mod_reviews` table has RLS turned on with no policies. The app's anon key and signed-in app users can't read any of it. The local tests check this.

## What it shows

| Section | What |
|---|---|
| Tiles | people · new today · new this week · got a code but no username yet · have posted · posts today · posted this week · open reports |
| Charts (last 30 days, your time zone) | signups per day · posts per day · active posters per day. Hover a bar to see that day's numbers. |
| Moderation queue | **reports** (from the app's report button) · **suspicious accounts** · **comments** that look like spam (links, "dm me", the same words pasted on 3+ posts in a day) · **captions/tags** that fail the kindness filter or look like spam |
| Newest people | username, signup date, whether they've posted, friends, requests sent, reports. Click a row to see the person's details. |
| Person details | email, last sign-in, counts (including how many people blocked them), their posts, comments, and reports about them |

**Suspicious account** means any of the following:

- 10 or more posts in 24h
- 25 or more friend requests in 24h, or 10 or more in an hour
- 30 or more comments in an hour
- reported while the account is less than 7 days old
- reported by 3 or more different people
- blocked by 3 or more people

The thresholds are in `admin_queue()` in `0012_admin.sql`.

**Actions**

| Action | What it does |
|---|---|
| dismiss | Removes the item from the queue (you can undo). A dismissed *account* comes back if it does something new afterwards. |
| hide post | Everyone except the author stops seeing the post, its photo, its comments and its likes. The author isn't told and can't unhide it. It also closes that post's reports and caption flag. Unhiding puts those back. |
| delete post | Deletes the post row and both photo files for good. Its reports stay on the author's record. |
| delete comment | Deletes that one comment. |
| user details | Opens the person panel. |

**Privacy**

- "Just me" posts never show up, in the queue or in a person's details, unless someone reported that post.
- Photos are only loaded for items in the queue and for the person you open. The links are signed and expire after 10 minutes.
- The charts are counts only.

## Setup (once)

Run these from the repo root. They change your **live** Supabase project, so check the project ref first.

1. **Run the migration.**
   ```bash
   npx supabase db push
   ```
   Or paste `supabase/migrations/0012_admin.sql` into Supabase → SQL Editor → Run. It's safe to run twice.

2. **Set who's an admin.** Use your own profile id, the same one as `OWNER_ID` in `supabase/functions/notify/index.ts`. To add more admins, separate the ids with commas.
   ```bash
   npx supabase secrets set ADMIN_USER_IDS=7f3b6736-5d7e-4b33-9fe5-54baa121223c
   ```

3. **Deploy the function.**
   ```bash
   npx supabase functions deploy admin
   ```
   Leave "verify JWT" on (that's the default).

4. **Point the page at your project.** Edit `site/admin/config.js` and fill in the Project URL and the anon/publishable key. Use the same values as `Config/Secrets.xcconfig`. The app already ships that key, so committing it is fine. **Never put the service_role key in this file.**

5. **Deploy the site** the way you normally do (wrangler or Cloudflare Pages). `/admin` is served from `site/admin/`. `site/_headers` makes it noindex and no-store.

6. **Optional second lock:** Cloudflare → Zero Trust → Access → add an application for `phodo.app/admin*`, and allow only your email. Then nobody else can even load the page.

7. Open **phodo.app/admin**, enter your email, and type the code. The session stays in the browser, so you won't spend Supabase's few-per-hour email quota every visit.

If you test from another address (for example a Pages preview URL), add it with `npx supabase secrets set ADMIN_ORIGINS=https://phodo.app,https://<preview-host>`.

## Try it locally with fake data

This never touches Supabase. It runs every migration on an in-memory Postgres (PGlite), adds about 80 fake people (including a bot, a flooder, a spammer, a mean caption and a reported "just me" post), and serves the real dashboard and the real request handler:

```bash
cd tools/admin-dev && npm install && npm start
```

Then open http://localhost:8788/admin/?dev. On localhost, `?dev` skips sign-in. To check the privacy rules and the lockdown, run:

```bash
cd tools/admin-dev && npm test
```

## Files

| File | |
|---|---|
| `supabase/migrations/0012_admin.sql` | `posts.hidden_by_admin` + the posts privacy policy update, the `mod_reviews` table, and the `admin_*` functions |
| `supabase/functions/admin/index.ts` | wiring to Supabase (service key, storage) |
| `supabase/functions/admin/handler.ts` | admin check, input checks, actions (no imports, so it also runs under Node) |
| `site/admin/` | the page: `index.html`, `admin.js`, `admin.css`, `config.js` |
| `tools/admin-dev/` | local test bed: `db.mjs` (stubs + seed), `server.mjs`, `test.mjs` |

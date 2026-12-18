-- phodo — admin dashboard (site/admin, served by the `admin` edge function).
--
-- Everything here is for the service role only. The app's anon/publishable key
-- and signed-in app users can't read any of it: the table has RLS with no
-- policies, and every admin_* function has EXECUTE revoked from anon and
-- authenticated. The `admin` edge function checks the caller is an admin
-- (ADMIN_USER_IDS secret) and then calls these with the service key.
--
-- Privacy: "just me" (private) posts never show up here unless someone reported
-- them. Photo previews are only signed for items in the moderation queue and
-- for one user's detail page.

-- ───────── hide a post ─────────
-- A hidden post disappears for everyone except its author (a quiet "shadow"
-- hide). Storage follows the posts policy, so its photos stop loading too, and
-- so do its comments/likes/board items (their policies check posts).
alter table public.posts add column if not exists hidden_by_admin boolean not null default false;

drop policy if exists "posts visible" on public.posts;
create policy "posts visible" on public.posts for select to authenticated using (
  user_id = auth.uid()
  or (
    not hidden_by_admin
    and not public.is_blocked(auth.uid(), user_id)
    and (
      visibility = 'public'
      or (visibility = 'friends' and public.are_friends(auth.uid(), user_id))
    )
  )
);

-- Authors can update their own posts (0008), so stop them from un-hiding one.
create or replace function public.posts_keep_hidden()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'INSERT' then
      new.hidden_by_admin := false;
    else
      new.hidden_by_admin := old.hidden_by_admin;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists posts_keep_hidden on public.posts;
create trigger posts_keep_hidden before insert or update on public.posts
  for each row execute function public.posts_keep_hidden();

-- ───────── what the admin already looked at ─────────
-- kind: report | caption | comment | account. item_id: that row's id (or user id).
-- status: dismissed | hidden | deleted. Doubles as a small moderation log.
create table if not exists public.mod_reviews (
  kind         text not null check (kind in ('report', 'caption', 'comment', 'account')),
  item_id      text not null,
  status       text not null check (status in ('dismissed', 'hidden', 'deleted')),
  reviewed_by  uuid,
  reviewed_at  timestamptz not null default now(),
  primary key (kind, item_id)
);
alter table public.mod_reviews enable row level security;  -- no policies: service role only
revoke all on public.mod_reviews from anon, authenticated;

create index if not exists reports_post_idx on public.reports (post_id);
create index if not exists reports_user_idx on public.reports (user_id);
create index if not exists posts_created_idx on public.posts (created_at desc);
create index if not exists friendships_requester_idx on public.friendships (requester, created_at);

-- ───────── spam check (links, "dm me", payment handles) ─────────
create or replace function public.admin_looks_spammy(t text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(t, '') ~* '(https?://|www\.|\m[a-z0-9-]+\.(com|net|org|io|xyz|ly|gg|me|link|shop|site)\M|t\.me/|discord\.gg|onlyfans|cash ?app|venmo|paypal|telegram|whatsapp|dm me|check my (bio|profile)|free money|crypto)';
$$;

-- reports against a person: about them, or about one of their posts
create or replace function public.admin_reports_against(uid uuid)
returns bigint language sql stable security definer set search_path = public as $$
  select count(*) from reports r
  where r.user_id = uid or r.post_id in (select id from posts where user_id = uid);
$$;

-- ───────── overview: totals + daily series ─────────
create or replace function public.admin_overview(days int default 30, tz text default 'UTC')
returns jsonb language sql stable security definer set search_path = public, auth as $$
  with d as (
    select generate_series((now() at time zone tz)::date - (days - 1),
                           (now() at time zone tz)::date, interval '1 day')::date as day
  )
  select jsonb_build_object(
    'totals', jsonb_build_object(
      'users',          (select count(*) from profiles),
      'logins',         (select count(*) from auth.users),
      'no_username',    (select count(*) from auth.users u where not exists (select 1 from profiles p where p.id = u.id)),
      'signups_today',  (select count(*) from profiles where (created_at at time zone tz)::date = (now() at time zone tz)::date),
      'signups_7d',     (select count(*) from profiles where created_at > now() - interval '7 days'),
      'posted_ever',    (select count(distinct user_id) from posts),
      'posts',          (select count(*) from posts),
      'posts_today',    (select count(*) from posts where (created_at at time zone tz)::date = (now() at time zone tz)::date),
      'posters_7d',     (select count(distinct user_id) from posts where created_at > now() - interval '7 days'),
      'open_reports',   (select count(*) from reports r where not exists
                           (select 1 from mod_reviews m where m.kind = 'report' and m.item_id = r.id::text)),
      'hidden_posts',   (select count(*) from posts where hidden_by_admin)
    ),
    'daily', (
      select jsonb_agg(jsonb_build_object(
        'day', d.day,
        'signups', (select count(*) from profiles p where (p.created_at at time zone tz)::date = d.day),
        'logins',  (select count(*) from auth.users u where (u.created_at at time zone tz)::date = d.day),
        'posts',   (select count(*) from posts p where (p.created_at at time zone tz)::date = d.day),
        'posters', (select count(distinct p.user_id) from posts p where (p.created_at at time zone tz)::date = d.day),
        'comments',(select count(*) from comments c where (c.created_at at time zone tz)::date = d.day)
      ) order by d.day)
      from d
    )
  );
$$;

-- ───────── newest users ─────────
create or replace function public.admin_recent_users(lim int default 50)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(u order by u.created_at desc), '[]'::jsonb) from (
    select p.id, p.username, p.display_name, p.created_at,
      (select count(*) from posts x where x.user_id = p.id) as posts,
      (select count(*) from friendships f where f.status = 'accepted' and p.id in (f.requester, f.addressee)) as friends,
      (select count(*) from friendships f where f.status = 'pending' and f.requester = p.id) as requests_sent,
      public.admin_reports_against(p.id) as reports
    from profiles p
    order by p.created_at desc
    limit lim
  ) u;
$$;

-- ───────── moderation queue ─────────
-- Thresholds for "suspicious account" (phodo is one pic a day, so these are generous):
--   ≥ 10 posts in 24h · ≥ 25 friend requests in 24h or ≥ 10 in 1h · ≥ 30 comments in 1h
--   reported while < 7 days old · reported by ≥ 3 different people · blocked by ≥ 3 people
create or replace function public.admin_queue()
returns jsonb language sql stable security definer set search_path = public as $$
  with
  rep as (   -- reports not yet handled
    select 'report' as kind, r.id::text as item_id, r.created_at as at,
      jsonb_build_object(
        'reason', r.reason,
        'reporter', (select jsonb_build_object('id', a.id, 'username', a.username) from profiles a where a.id = r.reporter),
        'user', (select jsonb_build_object('id', a.id, 'username', a.username, 'created_at', a.created_at)
                 from profiles a where a.id = coalesce(r.user_id, (select user_id from posts where id = r.post_id))),
        'post', (select jsonb_build_object('id', p.id, 'caption', p.caption, 'tags', p.tags, 'visibility', p.visibility,
                   'thumb_path', p.thumb_path, 'hidden', p.hidden_by_admin, 'created_at', p.created_at)
                 from posts p where p.id = r.post_id),   -- a reported post shows even if it's "just me"
        'others', (select count(*) - 1 from reports r2
                   where (r.post_id is not null and r2.post_id = r.post_id)
                      or (r.post_id is null and r2.post_id is null and r2.user_id = r.user_id))
      ) as data
    from reports r
    where not exists (select 1 from mod_reviews m where m.kind = 'report' and m.item_id = r.id::text)
  ),
  cap as (   -- captions/tags that fail the kindness filter or look like spam (not "just me")
    select 'caption' as kind, p.id::text as item_id, p.created_at as at,
      jsonb_build_object(
        'why', case when public.comment_flagged(p.caption || ' ' || array_to_string(p.tags, ' ')) then 'kindness filter' else 'spam' end,
        'user', (select jsonb_build_object('id', a.id, 'username', a.username, 'created_at', a.created_at) from profiles a where a.id = p.user_id),
        'post', jsonb_build_object('id', p.id, 'caption', p.caption, 'tags', p.tags, 'visibility', p.visibility,
                  'thumb_path', p.thumb_path, 'hidden', p.hidden_by_admin, 'created_at', p.created_at)
      ) as data
    from posts p
    where p.visibility <> 'private' and not p.hidden_by_admin
      and (public.comment_flagged(p.caption || ' ' || array_to_string(p.tags, ' '))
           or public.admin_looks_spammy(p.caption || ' ' || array_to_string(p.tags, ' ')))
      and not exists (select 1 from mod_reviews m where m.kind = 'caption' and m.item_id = p.id::text)
  ),
  com as (   -- comments: links/spam, or the same words pasted on 3+ posts in a day
    select 'comment' as kind, c.id::text as item_id, c.created_at as at,
      jsonb_build_object(
        'why', case when public.comment_flagged(c.body) then 'kindness filter'
                    when public.admin_looks_spammy(c.body) then 'spam'
                    else 'copy-paste' end,
        'body', c.body,
        'user', (select jsonb_build_object('id', a.id, 'username', a.username, 'created_at', a.created_at) from profiles a where a.id = c.user_id),
        'post', (select jsonb_build_object('id', p.id, 'caption', p.caption, 'visibility', p.visibility,
                   'thumb_path', p.thumb_path, 'hidden', p.hidden_by_admin,
                   'owner', (select username from profiles where id = p.user_id))
                 from posts p where p.id = c.post_id)
      ) as data
    from comments c join posts p on p.id = c.post_id
    where p.visibility <> 'private'
      and (public.comment_flagged(c.body) or public.admin_looks_spammy(c.body)
           or (select count(distinct c2.post_id) from comments c2
               where c2.user_id = c.user_id and lower(c2.body) = lower(c.body)
                 and c2.created_at between c.created_at - interval '24 hours' and c.created_at + interval '24 hours') >= 3)
      and not exists (select 1 from mod_reviews m where m.kind = 'comment' and m.item_id = c.id::text)
  ),
  sig as (   -- per-person activity signals
    select p.id, p.username, p.created_at,
      (select count(*) from posts x where x.user_id = p.id and x.created_at > now() - interval '24 hours') as posts_24h,
      (select count(*) from friendships f where f.requester = p.id and f.created_at > now() - interval '24 hours') as requests_24h,
      (select count(*) from friendships f where f.requester = p.id and f.created_at > now() - interval '1 hour') as requests_1h,
      (select count(*) from comments c where c.user_id = p.id and c.created_at > now() - interval '1 hour') as comments_1h,
      public.admin_reports_against(p.id) as reports,
      (select count(distinct r.reporter) from reports r
        where r.user_id = p.id or r.post_id in (select id from posts where user_id = p.id)) as reporters,
      (select count(*) from blocks b where b.blocked = p.id) as blocked_by,
      greatest(
        (select max(created_at) from posts where user_id = p.id),
        (select max(created_at) from friendships where requester = p.id),
        (select max(created_at) from comments where user_id = p.id),
        (select max(r.created_at) from reports r
          where r.user_id = p.id or r.post_id in (select id from posts where user_id = p.id))
      ) as last_activity
    from profiles p
  ),
  acc as (
    select 'account' as kind, s.id::text as item_id, coalesce(s.last_activity, s.created_at) as at,
      jsonb_build_object(
        'user', jsonb_build_object('id', s.id, 'username', s.username, 'created_at', s.created_at),
        'reasons', to_jsonb(array_remove(array[
          case when s.posts_24h >= 10 then s.posts_24h || ' posts in 24h' end,
          case when s.requests_24h >= 25 or s.requests_1h >= 10
               then s.requests_24h || ' friend requests in 24h (' || s.requests_1h || ' in the last hour)' end,
          case when s.comments_1h >= 30 then s.comments_1h || ' comments in the last hour' end,
          case when s.reports > 0 and s.created_at > now() - interval '7 days'
               then 'reported ' || s.reports || 'x, account is ' || extract(day from now() - s.created_at)::int || ' days old' end,
          case when s.reporters >= 3 then 'reported by ' || s.reporters || ' different people' end,
          case when s.blocked_by >= 3 then 'blocked by ' || s.blocked_by || ' people' end
        ], null))
      ) as data
    from sig s
    where (s.posts_24h >= 10 or s.requests_24h >= 25 or s.requests_1h >= 10 or s.comments_1h >= 30
           or (s.reports > 0 and s.created_at > now() - interval '7 days')
           or s.reporters >= 3 or s.blocked_by >= 3)
      -- a dismissed account comes back if it does something new after the dismissal
      and not exists (select 1 from mod_reviews m where m.kind = 'account' and m.item_id = s.id::text
                       and m.reviewed_at >= coalesce(s.last_activity, s.created_at))
  ),
  allq as (
    select * from rep union all select * from cap union all select * from com union all select * from acc
  )
  select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'item_id', item_id, 'at', at) || data
                            order by case kind when 'report' then 0 when 'account' then 1 else 2 end, at desc), '[]'::jsonb)
  from (select * from allq order by at desc limit 300) q;
$$;

-- ───────── one person, in detail ─────────
create or replace function public.admin_user(uid uuid)
returns jsonb language sql stable security definer set search_path = public, auth as $$
  select jsonb_build_object(
    'profile', to_jsonb(p) - 'notify_requests',
    'email', u.email,
    'last_sign_in_at', u.last_sign_in_at,
    'counts', jsonb_build_object(
      'posts', (select count(*) from posts where user_id = uid),
      'private_posts', (select count(*) from posts where user_id = uid and visibility = 'private'),
      'friends', (select count(*) from friendships f where f.status = 'accepted' and uid in (f.requester, f.addressee)),
      'requests_sent_pending', (select count(*) from friendships f where f.status = 'pending' and f.requester = uid),
      'requests_received_pending', (select count(*) from friendships f where f.status = 'pending' and f.addressee = uid),
      'comments', (select count(*) from comments where user_id = uid),
      'blocked_by', (select count(*) from blocks where blocked = uid),
      'reports', public.admin_reports_against(uid)
    ),
    -- "just me" posts only if someone reported them
    'posts', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
       select po.id, po.caption, po.tags, po.visibility, po.local_date, po.created_at, po.thumb_path,
              po.hidden_by_admin as hidden,
              (select count(*) from reports r where r.post_id = po.id) as reports
       from posts po
       where po.user_id = uid
         and (po.visibility <> 'private' or exists (select 1 from reports r where r.post_id = po.id))
       order by po.created_at desc limit 40) x),
    'comments', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
       select c.id, c.body, c.created_at, (select username from profiles where id = po.user_id) as on_user
       from comments c join posts po on po.id = c.post_id
       where c.user_id = uid and po.visibility <> 'private'
       order by c.created_at desc limit 30) x),
    'reports', (select coalesce(jsonb_agg(x order by x.created_at desc), '[]'::jsonb) from (
       select r.id, r.reason, r.created_at, r.post_id,
              (select username from profiles where id = r.reporter) as reporter,
              exists (select 1 from mod_reviews m where m.kind = 'report' and m.item_id = r.id::text) as reviewed
       from reports r
       where r.user_id = uid or r.post_id in (select id from posts where user_id = uid)
       order by r.created_at desc limit 30) x)
  )
  from profiles p left join auth.users u on u.id = p.id
  where p.id = uid;
$$;

-- ───────── actions ─────────
-- mark a queue item handled (dismissed / hidden / deleted)
create or replace function public.admin_resolve(k text, item text, st text, admin uuid)
returns void language sql volatile security definer set search_path = public as $$
  insert into mod_reviews (kind, item_id, status, reviewed_by)
  values (k, item, st, admin)
  on conflict (kind, item_id) do update
    set status = excluded.status, reviewed_by = excluded.reviewed_by, reviewed_at = now();
$$;

-- put a dismissed item back in the queue (undo)
create or replace function public.admin_reopen(k text, item text)
returns void language sql volatile security definer set search_path = public as $$
  delete from mod_reviews where kind = k and item_id = item;
$$;

-- hide/unhide a post. Hiding closes its reports and caption flag; unhiding puts
-- back the ones that hiding closed (so "undo" really undoes).
create or replace function public.admin_set_hidden(pid uuid, hide boolean, admin uuid)
returns void language plpgsql volatile security definer set search_path = public as $$
begin
  update posts set hidden_by_admin = hide where id = pid;
  if hide then
    insert into mod_reviews (kind, item_id, status, reviewed_by)
    select 'report', r.id::text, 'hidden', admin from reports r where r.post_id = pid
    union all select 'caption', pid::text, 'hidden', admin
    on conflict (kind, item_id) do update
      set status = 'hidden', reviewed_by = excluded.reviewed_by, reviewed_at = now();
  else
    delete from mod_reviews m
    where m.status = 'hidden'
      and ((m.kind = 'caption' and m.item_id = pid::text)
        or (m.kind = 'report' and m.item_id in (select r.id::text from reports r where r.post_id = pid)));
  end if;
end $$;

-- delete a post for good; returns its storage paths so the edge function can
-- remove the photos. Its reports stay (post_id becomes null) but are closed.
create or replace function public.admin_delete_post(pid uuid, admin uuid)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare paths jsonb;
begin
  insert into mod_reviews (kind, item_id, status, reviewed_by)
  select 'report', r.id::text, 'deleted', admin from reports r where r.post_id = pid
  union all select 'caption', pid::text, 'deleted', admin
  on conflict (kind, item_id) do update
    set status = 'deleted', reviewed_by = excluded.reviewed_by, reviewed_at = now();
  -- keep the reports pointing at the author, so they still count against them
  update reports set user_id = coalesce(user_id, (select user_id from posts where id = pid)) where post_id = pid;
  delete from posts where id = pid
  returning jsonb_build_array(image_path, thumb_path) into paths;
  return coalesce(paths, '[]'::jsonb);
end $$;

-- delete one comment (closes its queue item)
create or replace function public.admin_delete_comment(cid uuid, admin uuid)
returns void language sql volatile security definer set search_path = public as $$
  insert into mod_reviews (kind, item_id, status, reviewed_by) values ('comment', cid::text, 'deleted', admin)
  on conflict (kind, item_id) do update set status = 'deleted', reviewed_by = excluded.reviewed_by, reviewed_at = now();
  delete from comments where id = cid;
$$;

-- ───────── lock it all down: service role only ─────────
do $$
declare f text;
begin
  foreach f in array array[
    'admin_looks_spammy(text)', 'admin_reports_against(uuid)', 'admin_overview(int, text)',
    'admin_recent_users(int)', 'admin_queue()', 'admin_user(uuid)',
    'admin_resolve(text, text, text, uuid)', 'admin_reopen(text, text)',
    'admin_set_hidden(uuid, boolean, uuid)', 'admin_delete_post(uuid, uuid)',
    'admin_delete_comment(uuid, uuid)'
  ] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

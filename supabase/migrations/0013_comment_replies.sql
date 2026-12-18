-- phodo — replies to comments.
-- One level deep, like a little thread under each comment: replying to a reply
-- hangs it under the same top comment. Deleting a comment deletes its replies.

alter table public.comments
  add column if not exists reply_to uuid references public.comments on delete cascade;
create index if not exists comments_reply_idx on public.comments (reply_to);

-- a reply must be on the same post as the comment it answers, and replies to
-- replies are moved up to the top comment (so threads never nest deeper)
create or replace function public.comments_reply_check()
returns trigger language plpgsql set search_path = public as $$
declare
  parent_post uuid;
  parent_reply uuid;
begin
  if new.reply_to is null then return new; end if;
  -- runs as the person replying, so a comment they can't see (blocked) counts as missing
  select c.post_id, c.reply_to into parent_post, parent_reply
    from public.comments c where c.id = new.reply_to;
  if not found or parent_post <> new.post_id then
    raise exception 'bad_reply' using errcode = 'P0001';
  end if;
  if parent_reply is not null then new.reply_to := parent_reply; end if;
  return new;
end $$;

drop trigger if exists comments_reply_check on public.comments;
create trigger comments_reply_check before insert or update of reply_to on public.comments
  for each row execute function public.comments_reply_check();

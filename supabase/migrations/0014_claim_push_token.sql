-- phodo — a phone's push token follows whoever is signed in on it.
--
-- Each phone has one token (the primary key). When a different account signs in
-- on the same phone, saving the token used to fail: the row still belonged to the
-- old account, and "tokens own" only lets you change your own rows
-- ("new row violates row-level security policy … push_tokens"). Worse, the old
-- account kept getting its notifications on this phone.
--
-- claim_push_token moves the row to you (or makes it), whoever had it before.

create or replace function public.claim_push_token(p_token text, p_sandbox boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'sign in first' using errcode = '42501';
  end if;
  insert into public.push_tokens (token, user_id, sandbox, updated_at)
  values (p_token, auth.uid(), p_sandbox, now())
  on conflict (token) do update
    set user_id = auth.uid(), sandbox = excluded.sandbox, updated_at = now();
end $$;

revoke all on function public.claim_push_token(text, boolean) from public, anon;
grant execute on function public.claim_push_token(text, boolean) to authenticated;

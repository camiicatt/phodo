-- phodo 1.1 — draw your own trim.
--
-- A drawn trim is saved in the same name_trim column as the 6 premade ones, as its
-- pixel pattern: "custom:" then up to 6 rows of up to 12 pixels, rows split by "/".
--   "." empty · "x" your ink color · "o" your accent color
--   e.g. custom:.o..o./oxxxxo/.o..o.
-- Everyone who can see your profile sees it (around your pics and under your name),
-- like the premade ones.
--
-- Drawing one is a paid unlock in the app (a one-time in-app purchase). The database
-- only checks the pattern's shape, not the purchase: it's a cosmetic, so someone
-- going around the app to set one isn't worth a server-side receipt check.

-- drop the old list-only check (Postgres named it profiles_name_trim_check; this finds it
-- whatever it's called)
do $$
declare c record;
begin
  for c in
    select conname from pg_constraint
    where conrelid = 'public.profiles'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) like '%name_trim%'
  loop
    execute format('alter table public.profiles drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.profiles
  add constraint profiles_name_trim_check check (
    name_trim is null
    or name_trim in ('', 'hearts', 'zigzag', 'diamonds', 'scallop', 'sparkles', 'stitches')
    or (name_trim ~ '^custom:[.xo]{1,12}(/[.xo]{1,12}){0,5}$' and name_trim ~ '[xo]')
  );

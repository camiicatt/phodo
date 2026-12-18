-- phodo — a little flair on profiles: a pixel trim under your name (it also frames your
-- pics) and a kaomoji "face" next to your name. Both optional; anyone signed in can read
-- them (profiles are readable), you can only change your own (existing update policy).
-- '' means "none" (the app sends '' to clear one).

alter table public.profiles
  add column if not exists name_trim text
    check (name_trim is null or name_trim in ('', 'hearts', 'zigzag', 'diamonds', 'scallop', 'sparkles', 'stitches')),
  add column if not exists face text
    check (face is null or char_length(face) <= 24);

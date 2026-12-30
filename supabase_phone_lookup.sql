-- ============================================================
-- uniVERSE — auth lookup function
-- Run this AFTER supabase_schema.sql, in the same SQL Editor.
--
-- Why this exists: the account's real identifier is now the user's
-- real email (needed so Supabase can actually deliver password reset
-- links). But people still type their PHONE NUMBER to log in, not
-- their email. This function lets the login page look up "what email
-- goes with this phone number" BEFORE the person is signed in, so it
-- can then sign in with that resolved email + the password they typed.
--
-- It only ever returns an email address — nothing else — and only
-- for a phone number that matches an existing account.
-- ============================================================

create or replace function public.get_email_by_phone(p_phone text)
returns text
language sql
security definer
set search_path = public
as $$
  select au.email
  from auth.users au
  join public.profiles p on p.id = au.id
  where p.phone = p_phone
  limit 1;
$$;

-- Callable by anyone, including people who aren't logged in yet —
-- required, since this runs before login/reset even happens.
grant execute on function public.get_email_by_phone(text) to anon, authenticated;

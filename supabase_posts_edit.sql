-- ============================================================
-- uniVERSE — post edit support
-- Run this in the SQL Editor, after all previous SQL files.
--
-- Delete was already possible (the original schema's "Users delete
-- their own posts" policy) — this file only adds what's missing:
-- the ability to UPDATE your own post, and a column to track when a
-- post was last edited so the UI can show "(edited)".
-- ============================================================

alter table public.posts
  add column if not exists updated_at timestamptz;

drop trigger if exists posts_set_updated_at on public.posts;
create trigger posts_set_updated_at
  before update on public.posts
  for each row execute procedure public.set_updated_at();

drop policy if exists "Users update their own posts" on public.posts;
create policy "Users update their own posts"
  on public.posts for update
  to authenticated
  using (auth.uid() = author_id)
  with check (auth.uid() = author_id);

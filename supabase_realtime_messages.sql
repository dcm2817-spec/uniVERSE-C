-- ============================================================
-- uniVERSE — real-time messaging
-- Run this in the SQL Editor, after all previous SQL files.
--
-- This adds the messages table to Supabase's realtime publication,
-- which is what allows the frontend to subscribe to new rows as they
-- happen (instead of only seeing new messages on next reload).
-- RLS still applies to realtime subscriptions — a client can only
-- receive change events for rows they're already allowed to SELECT,
-- so this doesn't loosen any existing permission.
-- ============================================================

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
    and schemaname = 'public'
    and tablename = 'messages'
  ) then
    alter publication supabase_realtime add table public.messages;
  end if;
end;
$$;

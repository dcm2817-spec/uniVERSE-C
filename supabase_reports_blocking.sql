-- ============================================================
-- uniVERSE — reporting and blocking
-- Run this in the SQL Editor, after all previous SQL files.
--
-- No admin panel is built for this — reviewing reports means opening
-- the `reports` table directly in Supabase's dashboard table editor.
-- That's deliberate: it gives real visibility without building and
-- maintaining a whole moderation UI before there's real volume to
-- justify one.
-- ============================================================

-- ------------------------------------------------------------
-- REPORTS — covers posts (general + group posts share one table),
-- messages, and profiles (reporting a person directly), via a
-- target_type discriminator rather than a foreign key, since the
-- target can be one of several tables.
-- ------------------------------------------------------------

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('post', 'message', 'profile')),
  target_id uuid not null,
  reason text not null,
  details text,
  status text not null default 'open' check (status in ('open', 'reviewed', 'dismissed')),
  created_at timestamptz not null default now()
);

create index if not exists idx_reports_status on public.reports (status, created_at desc);

alter table public.reports enable row level security;

drop policy if exists "Users submit their own reports" on public.reports;
create policy "Users submit their own reports"
  on public.reports for insert
  to authenticated
  with check (auth.uid() = reporter_id);

drop policy if exists "Users view their own submitted reports" on public.reports;
create policy "Users view their own submitted reports"
  on public.reports for select
  to authenticated
  using (auth.uid() = reporter_id);

-- No broader select policy — reviewing all reports happens via the
-- Supabase dashboard directly (as the project owner, bypassing RLS),
-- not through the app.


-- ------------------------------------------------------------
-- BLOCKED USERS
-- ------------------------------------------------------------

create table if not exists public.blocked_users (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);

alter table public.blocked_users enable row level security;

drop policy if exists "Users manage their own block list" on public.blocked_users;
create policy "Users manage their own block list"
  on public.blocked_users for all
  to authenticated
  using (auth.uid() = blocker_id)
  with check (auth.uid() = blocker_id);

-- Enforce blocks at the database level: a blocked pair (in either
-- direction) can no longer message each other, regardless of what
-- the frontend does or doesn't filter.
drop policy if exists "Users message their connections" on public.messages;
create policy "Users message their connections"
  on public.messages for insert
  to authenticated
  with check (
    auth.uid() = sender_id
    and exists (
      select 1 from public.connections c
      where c.status = 'accepted'
      and (
        (c.requester_id = auth.uid() and c.receiver_id = messages.receiver_id)
        or (c.receiver_id = auth.uid() and c.requester_id = messages.receiver_id)
      )
    )
    and not exists (
      select 1 from public.blocked_users b
      where (b.blocker_id = auth.uid() and b.blocked_id = messages.receiver_id)
      or (b.blocker_id = messages.receiver_id and b.blocked_id = auth.uid())
    )
  );

-- ============================================================
-- uniVERSE — in-app notifications
-- Run this in the SQL Editor, after all previous SQL files.
--
-- What this adds:
--   1. notifications table — one row per notification
--   2. Triggers that auto-create a notification when:
--      - someone sends you a connection request
--      - someone accepts your connection request
--      - someone likes your post
--      - someone posts in a group you're a member of
--   No manual "create notification" call is ever made from the
--   frontend — the database creates them the moment the underlying
--   event happens, so they can never get out of sync.
-- ============================================================

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  type text not null check (type in ('connection_request', 'connection_accepted', 'like', 'group_post')),
  content text not null,
  related_id uuid,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists idx_notifications_recipient on public.notifications (recipient_id, created_at desc);

alter table public.notifications enable row level security;

drop policy if exists "Users view their own notifications" on public.notifications;
create policy "Users view their own notifications"
  on public.notifications for select
  to authenticated
  using (auth.uid() = recipient_id);

drop policy if exists "Users mark their own notifications read" on public.notifications;
create policy "Users mark their own notifications read"
  on public.notifications for update
  to authenticated
  using (auth.uid() = recipient_id);

-- No insert policy for regular users — every notification is created
-- by a trigger below, running as security definer.


-- ------------------------------------------------------------
-- 1. Connection request received
-- ------------------------------------------------------------

create or replace function public.notify_connection_request()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  requester_name text;
begin
  select full_name into requester_name from public.profiles where id = new.requester_id;

  insert into public.notifications (recipient_id, type, content, related_id)
  values (new.receiver_id, 'connection_request', coalesce(requester_name, 'Someone') || ' sent you a connection request', new.id);

  return new;
end;
$$;

drop trigger if exists on_connection_request on public.connections;
create trigger on_connection_request
  after insert on public.connections
  for each row execute procedure public.notify_connection_request();


-- ------------------------------------------------------------
-- 2. Connection request accepted
-- ------------------------------------------------------------

create or replace function public.notify_connection_accepted()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  accepter_name text;
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted' then
    select full_name into accepter_name from public.profiles where id = new.receiver_id;

    insert into public.notifications (recipient_id, type, content, related_id)
    values (new.requester_id, 'connection_accepted', coalesce(accepter_name, 'Someone') || ' accepted your connection request', new.id);
  end if;

  return new;
end;
$$;

drop trigger if exists on_connection_accepted on public.connections;
create trigger on_connection_accepted
  after update on public.connections
  for each row execute procedure public.notify_connection_accepted();


-- ------------------------------------------------------------
-- 3. Post liked
-- ------------------------------------------------------------

create or replace function public.notify_post_liked()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  liker_name text;
  post_author_id uuid;
begin
  if new.type <> 'like' then
    return new;
  end if;

  select author_id into post_author_id from public.posts where id = new.post_id;

  -- Don't notify people about liking their own post.
  if post_author_id is null or post_author_id = new.profile_id then
    return new;
  end if;

  select full_name into liker_name from public.profiles where id = new.profile_id;

  insert into public.notifications (recipient_id, type, content, related_id)
  values (post_author_id, 'like', coalesce(liker_name, 'Someone') || ' liked your post', new.post_id);

  return new;
end;
$$;

drop trigger if exists on_post_liked on public.post_reactions;
create trigger on_post_liked
  after insert on public.post_reactions
  for each row execute procedure public.notify_post_liked();


-- ------------------------------------------------------------
-- 4. New post in a group you're a member of
-- ------------------------------------------------------------

create or replace function public.notify_group_post()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  group_name text;
begin
  if new.group_id is null then
    return new;
  end if;

  select name into group_name from public.groups where id = new.group_id;

  insert into public.notifications (recipient_id, type, content, related_id)
  select gm.profile_id, 'group_post', 'New post in ' || coalesce(group_name, 'a group you joined'), new.id
  from public.group_members gm
  where gm.group_id = new.group_id
  and gm.profile_id <> new.author_id;

  return new;
end;
$$;

drop trigger if exists on_group_post on public.posts;
create trigger on_group_post
  after insert on public.posts
  for each row execute procedure public.notify_group_post();

-- ============================================================
-- uniVERSE — 1:1 messaging
-- Run this in the SQL Editor, after all previous SQL files.
--
-- Core rule enforced at the database level: you can only message
-- someone you have an ACCEPTED connection with — the same principle
-- already used for posting inside a group (membership checked via
-- RLS, not trusted from the frontend).
-- ============================================================

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  content text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_messages_sender on public.messages (sender_id, created_at desc);
create index if not exists idx_messages_receiver on public.messages (receiver_id, created_at desc);

alter table public.messages enable row level security;

drop policy if exists "Users view their own messages" on public.messages;
create policy "Users view their own messages"
  on public.messages for select
  to authenticated
  using (auth.uid() = sender_id or auth.uid() = receiver_id);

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
  );

drop policy if exists "Receiver can mark messages read" on public.messages;
create policy "Receiver can mark messages read"
  on public.messages for update
  to authenticated
  using (auth.uid() = receiver_id)
  with check (auth.uid() = receiver_id);


-- ------------------------------------------------------------
-- Notifications: allow the 'message' type, and notify on new message
-- ------------------------------------------------------------

alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check
  check (type in ('connection_request', 'connection_accepted', 'like', 'group_post', 'message'));

create or replace function public.notify_new_message()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  sender_name text;
begin
  select full_name into sender_name from public.profiles where id = new.sender_id;

  insert into public.notifications (recipient_id, type, content, related_id)
  values (new.receiver_id, 'message', coalesce(sender_name, 'Someone') || ' sent you a message', new.sender_id);

  return new;
end;
$$;

drop trigger if exists on_new_message on public.messages;
create trigger on_new_message
  after insert on public.messages
  for each row execute procedure public.notify_new_message();

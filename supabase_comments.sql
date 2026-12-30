-- ============================================================
-- uniVERSE — comments on posts
-- Run this in the SQL Editor, after all previous SQL files.
--
-- Works on both general feed posts and group posts — same posts
-- table both already share, so comments do too.
-- ============================================================

create table if not exists public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  content text not null,
  created_at timestamptz not null default now()
);

create index if not exists idx_comments_post on public.comments (post_id, created_at asc);

alter table public.comments enable row level security;

drop policy if exists "Comments are viewable by authenticated users" on public.comments;
create policy "Comments are viewable by authenticated users"
  on public.comments for select
  to authenticated
  using (true);

drop policy if exists "Users create their own comments" on public.comments;
create policy "Users create their own comments"
  on public.comments for insert
  to authenticated
  with check (auth.uid() = author_id);

-- Either the comment's own author, or the post's author (basic
-- moderation over replies on your own post), can delete a comment.
drop policy if exists "Comment or post author can delete" on public.comments;
create policy "Comment or post author can delete"
  on public.comments for delete
  to authenticated
  using (
    auth.uid() = author_id
    or auth.uid() = (select author_id from public.posts where id = comments.post_id)
  );


-- ------------------------------------------------------------
-- Notifications: allow the 'comment' type, and notify on new comment
-- ------------------------------------------------------------

alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check
  check (type in ('connection_request', 'connection_accepted', 'like', 'group_post', 'message', 'comment'));

create or replace function public.notify_post_commented()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  commenter_name text;
  post_author_id uuid;
begin
  select author_id into post_author_id from public.posts where id = new.post_id;

  -- Don't notify people about comments on their own post by themselves.
  if post_author_id is null or post_author_id = new.author_id then
    return new;
  end if;

  select full_name into commenter_name from public.profiles where id = new.author_id;

  insert into public.notifications (recipient_id, type, content, related_id)
  values (post_author_id, 'comment', coalesce(commenter_name, 'Someone') || ' commented on your post', new.post_id);

  return new;
end;
$$;

drop trigger if exists on_post_commented on public.comments;
create trigger on_post_commented
  after insert on public.comments
  for each row execute procedure public.notify_post_commented();

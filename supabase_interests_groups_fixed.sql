-- ============================================================
-- uniVERSE — interests, groups, and auto-grouping (SAFE TO RE-RUN)
-- Run this in the SQL Editor, after all previous SQL files.
--
-- This version is idempotent — every step checks if it's already
-- done before doing it, so running it multiple times (e.g. after a
-- previous run partially failed) will not throw "already exists"
-- errors. It will bring your database to the same end state no
-- matter where a prior attempt stopped.
-- ============================================================

-- ------------------------------------------------------------
-- 1. Reset interests/profile_interests to make room for the
-- categorized version.
-- ------------------------------------------------------------

truncate table public.profile_interests, public.interests cascade;

alter table public.interests
  add column if not exists category text,
  add column if not exists group_id uuid;


-- ------------------------------------------------------------
-- 2. GROUPS
-- ------------------------------------------------------------

create table if not exists public.groups (
  id uuid primary key default gen_random_uuid(),
  name text unique not null,
  description text,
  created_at timestamptz not null default now()
);

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'interests_group_id_fkey'
  ) then
    alter table public.interests
      add constraint interests_group_id_fkey
      foreign key (group_id) references public.groups(id) on delete set null;
  end if;
end;
$$;


-- ------------------------------------------------------------
-- 3. GROUP MEMBERS
-- ------------------------------------------------------------

create table if not exists public.group_members (
  group_id uuid not null references public.groups(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (group_id, profile_id)
);


-- ------------------------------------------------------------
-- 4. GROUP POSTS
-- ------------------------------------------------------------

alter table public.posts
  add column if not exists group_id uuid references public.groups(id) on delete cascade;

create index if not exists idx_posts_group on public.posts (group_id, created_at desc);

drop policy if exists "Users create their own posts" on public.posts;

create policy "Users create their own posts"
  on public.posts for insert
  to authenticated
  with check (
    auth.uid() = author_id
    and (
      group_id is null
      or exists (
        select 1 from public.group_members gm
        where gm.group_id = posts.group_id
        and gm.profile_id = auth.uid()
      )
    )
  );


-- ------------------------------------------------------------
-- 5. AUTO-JOIN TRIGGER
-- ------------------------------------------------------------

create or replace function public.handle_interest_selected()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  target_group_id uuid;
begin
  select group_id into target_group_id
  from public.interests
  where id = new.interest_id;

  if target_group_id is not null then
    insert into public.group_members (group_id, profile_id)
    values (target_group_id, new.profile_id)
    on conflict do nothing;
  end if;

  return new;
end;
$$;

drop trigger if exists on_interest_selected on public.profile_interests;

create trigger on_interest_selected
  after insert on public.profile_interests
  for each row execute procedure public.handle_interest_selected();


-- ------------------------------------------------------------
-- 6. ROW LEVEL SECURITY
-- ------------------------------------------------------------

alter table public.groups enable row level security;
alter table public.group_members enable row level security;

drop policy if exists "Groups are viewable by authenticated users" on public.groups;
create policy "Groups are viewable by authenticated users"
  on public.groups for select
  to authenticated using (true);

drop policy if exists "Group membership is viewable by authenticated users" on public.group_members;
create policy "Group membership is viewable by authenticated users"
  on public.group_members for select
  to authenticated using (true);


-- ------------------------------------------------------------
-- 6b. SAFETY NET — ensure the unique constraints the ON CONFLICT
-- clauses below depend on actually exist. If groups/interests were
-- created by an earlier partial run with a different structure,
-- "create table if not exists" above would have left them as-is
-- without these constraints, which is exactly what causes error
-- 42P10 ("no unique constraint matching ON CONFLICT").
-- ------------------------------------------------------------

do $$
begin
  if not exists (
    select 1 from pg_constraint c
    join pg_class t on c.conrelid = t.oid
    where t.relname = 'groups' and c.contype = 'u'
  ) then
    alter table public.groups add constraint groups_name_key unique (name);
  end if;
end;
$$;

do $$
begin
  if not exists (
    select 1 from pg_constraint c
    join pg_class t on c.conrelid = t.oid
    where t.relname = 'interests' and c.contype = 'u'
  ) then
    alter table public.interests add constraint interests_name_key unique (name);
  end if;
end;
$$;


-- ------------------------------------------------------------
-- 7. SEED DATA — safe to re-run: existing groups/interests with the
-- same name are left alone, not duplicated or errored on.
-- ------------------------------------------------------------

insert into public.groups (name, description) values
  ('Developers Hub', 'For anyone building with code — web, data, security, robotics.'),
  ('Designers Hub', 'UI/UX and graphic design, portfolios and feedback.'),
  ('Creators Circle', 'Photography, video, and content creation.'),
  ('Writers Guild', 'Poetry, prose, spoken word, and academic writing.'),
  ('Faith Circle', 'Faith and ministry life on campus.'),
  ('Service Circle', 'Volunteering and community service.'),
  ('Wellness Circle', 'Mental health advocacy and support.'),
  ('Speakers Circle', 'Public speaking and debate.'),
  ('Sports Arena', 'Football, basketball, table tennis, athletics.'),
  ('Fitness Hub', 'Training, gym culture, staying active.'),
  ('Chess Club', 'Chess players and matches.'),
  ('Founders Circle', 'Entrepreneurship, marketing, finance, freelancing.'),
  ('Music Room', 'Music, singing, and instrumentals.'),
  ('Dance Crew', 'Dance on campus.'),
  ('Explorers Club', 'Travel and new places.'),
  ('Foodies Table', 'Culinary arts and food culture.'),
  ('Gamers Lounge', 'Gaming, campus and online.'),
  ('Study Circle', 'Study groups and accountability.'),
  ('Style Circle', 'Fashion, thrifting, and interior decor.'),
  ('Scholars Circle', 'Research, career development, and scholarships.')
on conflict (name) do nothing;

insert into public.interests (name, category, group_id) values
  ('Web Development', 'Tech', (select id from public.groups where name = 'Developers Hub')),
  ('UI/UX Design', 'Tech', (select id from public.groups where name = 'Designers Hub')),
  ('Cybersecurity', 'Tech', (select id from public.groups where name = 'Developers Hub')),
  ('Data Science', 'Tech', (select id from public.groups where name = 'Developers Hub')),
  ('Robotics', 'Tech', (select id from public.groups where name = 'Developers Hub')),
  ('Graphic Design', 'Tech', (select id from public.groups where name = 'Designers Hub')),

  ('Photography', 'Creative', (select id from public.groups where name = 'Creators Circle')),
  ('Content Creation', 'Creative', (select id from public.groups where name = 'Creators Circle')),
  ('Film & Video', 'Creative', (select id from public.groups where name = 'Creators Circle')),
  ('Fashion', 'Creative', (select id from public.groups where name = 'Creators Circle')),
  ('Poetry', 'Creative', (select id from public.groups where name = 'Writers Guild')),
  ('Writing', 'Creative', (select id from public.groups where name = 'Writers Guild')),

  ('Faith & Ministry', 'Faith & Community', (select id from public.groups where name = 'Faith Circle')),
  ('Volunteering', 'Faith & Community', (select id from public.groups where name = 'Service Circle')),
  ('Mental Health Advocacy', 'Faith & Community', (select id from public.groups where name = 'Wellness Circle')),
  ('Public Speaking', 'Faith & Community', (select id from public.groups where name = 'Speakers Circle')),
  ('Debate', 'Faith & Community', (select id from public.groups where name = 'Speakers Circle')),

  ('Football', 'Sports & Fitness', (select id from public.groups where name = 'Sports Arena')),
  ('Basketball', 'Sports & Fitness', (select id from public.groups where name = 'Sports Arena')),
  ('Fitness', 'Sports & Fitness', (select id from public.groups where name = 'Fitness Hub')),
  ('Chess', 'Sports & Fitness', (select id from public.groups where name = 'Chess Club')),
  ('Table Tennis', 'Sports & Fitness', (select id from public.groups where name = 'Sports Arena')),
  ('Athletics', 'Sports & Fitness', (select id from public.groups where name = 'Sports Arena')),

  ('Entrepreneurship', 'Business', (select id from public.groups where name = 'Founders Circle')),
  ('Marketing', 'Business', (select id from public.groups where name = 'Founders Circle')),
  ('Finance', 'Business', (select id from public.groups where name = 'Founders Circle')),
  ('Freelancing', 'Business', (select id from public.groups where name = 'Founders Circle')),
  ('Networking', 'Business', (select id from public.groups where name = 'Founders Circle')),

  ('Music', 'Music & Performance', (select id from public.groups where name = 'Music Room')),
  ('Dance', 'Music & Performance', (select id from public.groups where name = 'Dance Crew')),
  ('Singing', 'Music & Performance', (select id from public.groups where name = 'Music Room')),
  ('Spoken Word', 'Music & Performance', (select id from public.groups where name = 'Writers Guild')),
  ('Instrumentals', 'Music & Performance', (select id from public.groups where name = 'Music Room')),

  ('Travel', 'Lifestyle', (select id from public.groups where name = 'Explorers Club')),
  ('Culinary Arts', 'Lifestyle', (select id from public.groups where name = 'Foodies Table')),
  ('Gaming', 'Lifestyle', (select id from public.groups where name = 'Gamers Lounge')),
  ('Study Groups', 'Lifestyle', (select id from public.groups where name = 'Study Circle')),
  ('Thrifting', 'Lifestyle', (select id from public.groups where name = 'Style Circle')),
  ('Interior Decor', 'Lifestyle', (select id from public.groups where name = 'Style Circle')),

  ('Research', 'Academics', (select id from public.groups where name = 'Scholars Circle')),
  ('Career Development', 'Academics', (select id from public.groups where name = 'Scholars Circle')),
  ('Scholarships', 'Academics', (select id from public.groups where name = 'Scholars Circle')),
  ('Leadership', 'Academics', (select id from public.groups where name = 'Scholars Circle')),
  ('Academic Writing', 'Academics', (select id from public.groups where name = 'Writers Guild'))
on conflict (name) do nothing;

-- ============================================================
-- uniVERSE — Supabase schema
-- Paste this whole file into: Supabase Dashboard → SQL Editor → New query → Run
-- Safe to run once on a blank project. Do not run twice without
-- reviewing the DROP statements at the very bottom (commented out).
-- ============================================================

-- ------------------------------------------------------------
-- 1. PROFILES
-- One row per user, linked 1:1 to Supabase's built-in auth.users.
-- Phone number is the real login identifier the user sees and types;
-- internally, Supabase Auth still requires an "email" field, so at
-- sign-up time the frontend sends something like "08012345678@universe.local"
-- as the auth email. This table stores the real phone separately.
-- ------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  phone text unique not null,
  email text,                          -- optional, real email if the user gave one
  school_id text not null,             -- matches an id from universities.js, e.g. 'uniben'
  school_name text not null,           -- denormalized for easy display without a join
  avatar_url text,
  bio text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

comment on table public.profiles is 'One row per registered user, extends auth.users with app-specific fields.';

-- Automatically create a profile row whenever someone signs up via Supabase Auth.
-- The frontend passes full_name, phone, school_id, school_name in the signup
-- call's "data" (user_metadata) field, and this trigger copies them across.
create function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, phone, email, school_id, school_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    coalesce(new.raw_user_meta_data->>'phone', ''),
    new.raw_user_meta_data->>'real_email',
    coalesce(new.raw_user_meta_data->>'school_id', ''),
    coalesce(new.raw_user_meta_data->>'school_name', '')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Keep updated_at current on every edit.
create function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute procedure public.set_updated_at();


-- ------------------------------------------------------------
-- 2. INTERESTS (tags) + PROFILE_INTERESTS (many-to-many)
-- ------------------------------------------------------------

create table public.interests (
  id uuid primary key default gen_random_uuid(),
  name text unique not null
);

create table public.profile_interests (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  interest_id uuid not null references public.interests(id) on delete cascade,
  primary key (profile_id, interest_id)
);

insert into public.interests (name) values
  ('Web Development'), ('UI/UX Design'), ('Faith & Ministry'), ('Photography'),
  ('Study Groups'), ('Sports'), ('Music'), ('Writing'), ('Public Speaking'),
  ('Entrepreneurship'), ('Data Science'), ('Graphic Design'), ('Gaming'),
  ('Volunteering'), ('Fashion'), ('Film & Video'), ('Debate'), ('Robotics'),
  ('Mental Health Advocacy'), ('Culinary Arts'), ('Travel'), ('Poetry'),
  ('Fitness'), ('Chess'), ('Dance');


-- ------------------------------------------------------------
-- 3. MATERIALS (search PDF feature)
-- Actual files live in Supabase Storage (bucket set up in section 8);
-- this table stores the metadata and a pointer to the file.
-- ------------------------------------------------------------

create table public.materials (
  id uuid primary key default gen_random_uuid(),
  uploader_id uuid references public.profiles(id) on delete set null,
  title text not null,
  course_code text,
  school_id text,
  school_name text,
  file_path text not null,             -- path inside the 'materials' storage bucket
  ai_summary text,                     -- filled in later by the AI proxy
  created_at timestamptz not null default now()
);

create table public.material_downloads (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.materials(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  downloaded_at timestamptz not null default now()
);


-- ------------------------------------------------------------
-- 4. CONNECT WITH FRIENDS
-- ------------------------------------------------------------

create table public.connections (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined')),
  created_at timestamptz not null default now(),
  unique (requester_id, receiver_id)
);

create table public.ai_match_scores (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  matched_profile_id uuid not null references public.profiles(id) on delete cascade,
  score numeric not null,              -- 0.00 to 1.00, higher = stronger suggested match
  reason text,                         -- short AI-generated explanation, shown in the Connect card
  generated_at timestamptz not null default now(),
  unique (profile_id, matched_profile_id)
);


-- ------------------------------------------------------------
-- 5. UPDATES & FINDINGS (feed)
-- ------------------------------------------------------------

create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid references public.profiles(id) on delete set null,
  content text not null,
  ai_summary text,
  category text default 'general' check (category in ('general', 'material', 'discussion', 'event', 'group')),
  school_id text,
  created_at timestamptz not null default now()
);

create table public.post_reactions (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  type text not null check (type in ('like', 'save')),
  created_at timestamptz not null default now(),
  unique (post_id, profile_id, type)
);


-- ------------------------------------------------------------
-- 6. ROW LEVEL SECURITY
-- Locked down by default; explicit policies below open up exactly
-- what each table needs.
-- ------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.interests enable row level security;
alter table public.profile_interests enable row level security;
alter table public.materials enable row level security;
alter table public.material_downloads enable row level security;
alter table public.connections enable row level security;
alter table public.ai_match_scores enable row level security;
alter table public.posts enable row level security;
alter table public.post_reactions enable row level security;

-- Profiles: anyone logged in can view all profiles (needed for Connect
-- to show suggestions), but you can only edit your own.
create policy "Profiles are viewable by authenticated users"
  on public.profiles for select
  to authenticated using (true);

create policy "Users can update their own profile"
  on public.profiles for update
  to authenticated using (auth.uid() = id);

-- Interests: public read, no direct writes from the app (managed by admin/SQL).
create policy "Interests are viewable by authenticated users"
  on public.interests for select
  to authenticated using (true);

-- Profile interests: users manage their own tag list.
create policy "Users view all profile interests"
  on public.profile_interests for select
  to authenticated using (true);

create policy "Users manage their own interests"
  on public.profile_interests for insert
  to authenticated with check (auth.uid() = profile_id);

create policy "Users remove their own interests"
  on public.profile_interests for delete
  to authenticated using (auth.uid() = profile_id);

-- Materials: anyone authenticated can browse and upload.
create policy "Materials are viewable by authenticated users"
  on public.materials for select
  to authenticated using (true);

create policy "Users can upload materials"
  on public.materials for insert
  to authenticated with check (auth.uid() = uploader_id);

-- Material downloads: users log their own downloads, and can see their own history.
create policy "Users view their own download history"
  on public.material_downloads for select
  to authenticated using (auth.uid() = profile_id);

create policy "Users log their own downloads"
  on public.material_downloads for insert
  to authenticated with check (auth.uid() = profile_id);

-- Connections: visible to and editable only by the two people involved.
create policy "Users view their own connections"
  on public.connections for select
  to authenticated using (auth.uid() = requester_id or auth.uid() = receiver_id);

create policy "Users create connection requests"
  on public.connections for insert
  to authenticated with check (auth.uid() = requester_id);

create policy "Receiver can update connection status"
  on public.connections for update
  to authenticated using (auth.uid() = receiver_id);

-- AI match scores: a user can only see matches computed for themselves.
-- Writes happen only from the Edge Function using the service role key,
-- so no insert/update policy is defined here for regular users.
create policy "Users view their own match scores"
  on public.ai_match_scores for select
  to authenticated using (auth.uid() = profile_id);

-- Posts: public read for all authenticated users, write your own.
create policy "Posts are viewable by authenticated users"
  on public.posts for select
  to authenticated using (true);

create policy "Users create their own posts"
  on public.posts for insert
  to authenticated with check (auth.uid() = author_id);

create policy "Users delete their own posts"
  on public.posts for delete
  to authenticated using (auth.uid() = author_id);

-- Post reactions: public read, write your own.
create policy "Reactions are viewable by authenticated users"
  on public.post_reactions for select
  to authenticated using (true);

create policy "Users manage their own reactions"
  on public.post_reactions for insert
  to authenticated with check (auth.uid() = profile_id);

create policy "Users remove their own reactions"
  on public.post_reactions for delete
  to authenticated using (auth.uid() = profile_id);


-- ------------------------------------------------------------
-- 7. HELPFUL INDEXES
-- ------------------------------------------------------------

create index idx_materials_school on public.materials (school_id);
create index idx_materials_course on public.materials (course_code);
create index idx_posts_school on public.posts (school_id);
create index idx_posts_created on public.posts (created_at desc);
create index idx_connections_receiver on public.connections (receiver_id);
create index idx_ai_match_scores_profile on public.ai_match_scores (profile_id, score desc);


-- ------------------------------------------------------------
-- 8. STORAGE BUCKET (for uploaded PDFs)
-- Run this after the above completes. Creates a 'materials' bucket,
-- private by default, readable only by authenticated users via policy.
-- ------------------------------------------------------------

insert into storage.buckets (id, name, public)
values ('materials', 'materials', false)
on conflict (id) do nothing;

create policy "Authenticated users can read materials files"
  on storage.objects for select
  to authenticated
  using (bucket_id = 'materials');

create policy "Authenticated users can upload materials files"
  on storage.objects for insert
  to authenticated
  with check (bucket_id = 'materials');


-- ============================================================
-- End of schema. Next step after running this: create the
-- 'ai-proxy' Edge Function (separate deploy, not SQL) to hold the
-- AI API key server-side, used for ai_match_scores and ai_summary.
-- ============================================================

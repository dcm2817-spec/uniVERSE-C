-- ============================================================
-- uniVERSE — typed groups (university / faculty / department)
-- Run this in the SQL Editor, after supabase_interests_groups.sql.
--
-- What this adds:
--   1. groups gets a "type" (university | faculty | department |
--      interest | national) and scoping fields (university_id,
--      faculty, department, level) plus a unique "slug" so the same
--      real-world group is never accidentally created twice.
--   2. profiles gets faculty, department, level fields (all optional,
--      filled in later via Profile edit — not at registration).
--   3. A reusable "ensure_group" helper: given a type + scope, it
--      finds the matching group or creates it on the spot.
--   4. Auto-join on registration: everyone is automatically added to
--      their university's group (e.g. "UNIBEN Students Hub").
--   5. Auto-join on profile update: filling in faculty/department/
--      level later auto-joins the matching faculty/department groups.
--   6. A one-time backfill so existing users (registered before this
--      migration) get their university group membership too.
-- ============================================================

-- ------------------------------------------------------------
-- 1. GROUPS — add type + scoping columns
-- ------------------------------------------------------------

alter table public.groups
  add column if not exists type text not null default 'interest'
    check (type in ('university', 'faculty', 'department', 'interest', 'national')),
  add column if not exists university_id text,
  add column if not exists faculty text,
  add column if not exists department text,
  add column if not exists level text,
  add column if not exists slug text;

-- Give every existing (interest/national) group a slug so the unique
-- constraint below can be added safely.
update public.groups
set slug = lower(regexp_replace(name, '[^a-zA-Z0-9]+', '_', 'g'))
where slug is null;

alter table public.groups
  alter column slug set not null;

create unique index if not exists idx_groups_slug on public.groups (slug);


-- ------------------------------------------------------------
-- 2. PROFILES — add academic fields (all optional, filled in later
-- via Profile edit, not at registration)
-- ------------------------------------------------------------

alter table public.profiles
  add column if not exists faculty text,
  add column if not exists department text,
  add column if not exists level text;


-- ------------------------------------------------------------
-- 3. ensure_group HELPER
-- Finds a group matching the given slug, or creates it. Returns the
-- group's id either way. Used by both triggers below.
-- ------------------------------------------------------------

create or replace function public.ensure_group(
  p_type text,
  p_slug text,
  p_name text,
  p_description text,
  p_university_id text default null,
  p_faculty text default null,
  p_department text default null,
  p_level text default null
)
returns uuid
language plpgsql
security definer set search_path = public
as $$
declare
  result_id uuid;
begin
  insert into public.groups (type, slug, name, description, university_id, faculty, department, level)
  values (p_type, p_slug, p_name, p_description, p_university_id, p_faculty, p_department, p_level)
  on conflict (slug) do update set name = excluded.name
  returning id into result_id;

  return result_id;
end;
$$;


-- ------------------------------------------------------------
-- 4. AUTO-JOIN: university group on registration
-- ------------------------------------------------------------

create or replace function public.handle_university_group()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  target_group_id uuid;
begin
  if new.school_id is null or new.school_id = '' then
    return new;
  end if;

  target_group_id := public.ensure_group(
    'university',
    'uni_' || new.school_id,
    coalesce(new.school_name, new.school_id) || ' Students Hub',
    'Everyone from ' || coalesce(new.school_name, new.school_id) || ' on uniVERSE.',
    new.school_id
  );

  insert into public.group_members (group_id, profile_id)
  values (target_group_id, new.id)
  on conflict do nothing;

  return new;
end;
$$;

create trigger on_profile_created_university_group
  after insert on public.profiles
  for each row execute procedure public.handle_university_group();


-- ------------------------------------------------------------
-- 5. AUTO-JOIN: faculty / department groups when profile is updated
-- (these fields are filled in later via Profile edit, not at signup)
-- ------------------------------------------------------------

create or replace function public.handle_academic_groups()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  faculty_slug text;
  department_slug text;
  target_group_id uuid;
begin
  -- Faculty group
  if new.faculty is not null and new.faculty <> ''
     and (old.faculty is distinct from new.faculty) then
    faculty_slug := 'faculty_' || new.school_id || '_' || lower(regexp_replace(new.faculty, '[^a-zA-Z0-9]+', '_', 'g'));
    target_group_id := public.ensure_group(
      'faculty', faculty_slug,
      coalesce(new.school_name, new.school_id) || ' ' || new.faculty || ' Faculty',
      'Students in the ' || new.faculty || ' faculty at ' || coalesce(new.school_name, new.school_id) || '.',
      new.school_id, new.faculty
    );
    insert into public.group_members (group_id, profile_id) values (target_group_id, new.id) on conflict do nothing;
  end if;

  -- Department group
  if new.department is not null and new.department <> ''
     and (old.department is distinct from new.department) then
    department_slug := 'dept_' || new.school_id || '_' || lower(regexp_replace(new.department, '[^a-zA-Z0-9]+', '_', 'g'));
    target_group_id := public.ensure_group(
      'department', department_slug,
      coalesce(new.school_name, new.school_id) || ' ' || new.department,
      'Students in ' || new.department || ' at ' || coalesce(new.school_name, new.school_id) || '.',
      new.school_id, new.faculty, new.department
    );
    insert into public.group_members (group_id, profile_id) values (target_group_id, new.id) on conflict do nothing;

    -- Department + level group (e.g. "UNIBEN Geomatics 200L"), only
    -- once both department and level are known.
    if new.level is not null and new.level <> '' then
      target_group_id := public.ensure_group(
        'department',
        department_slug || '_' || lower(regexp_replace(new.level, '[^a-zA-Z0-9]+', '_', 'g')),
        coalesce(new.school_name, new.school_id) || ' ' || new.department || ' ' || new.level,
        new.level || ' students in ' || new.department || ' at ' || coalesce(new.school_name, new.school_id) || '.',
        new.school_id, new.faculty, new.department, new.level
      );
      insert into public.group_members (group_id, profile_id) values (target_group_id, new.id) on conflict do nothing;
    end if;
  end if;

  return new;
end;
$$;

create trigger on_profile_updated_academic_groups
  after update on public.profiles
  for each row execute procedure public.handle_academic_groups();


-- ------------------------------------------------------------
-- 6. BACKFILL — existing users registered before this migration
-- didn't fire the university-group trigger (it only runs on INSERT).
-- Run it for them once, now.
-- ------------------------------------------------------------

do $$
declare
  p record;
  target_group_id uuid;
begin
  for p in select id, school_id, school_name from public.profiles where school_id is not null and school_id <> '' loop
    target_group_id := public.ensure_group(
      'university',
      'uni_' || p.school_id,
      coalesce(p.school_name, p.school_id) || ' Students Hub',
      'Everyone from ' || coalesce(p.school_name, p.school_id) || ' on uniVERSE.',
      p.school_id
    );
    insert into public.group_members (group_id, profile_id)
    values (target_group_id, p.id)
    on conflict do nothing;
  end loop;
end;
$$;

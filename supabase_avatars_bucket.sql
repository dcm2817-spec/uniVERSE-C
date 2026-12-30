-- ============================================================
-- uniVERSE — avatars storage bucket
-- Run this in the SQL Editor, after supabase_schema.sql and
-- supabase_phone_lookup.sql.
--
-- This bucket is PUBLIC (unlike the private 'materials' bucket),
-- because profile photos are meant to be visible to everyone browsing
-- the app, the same way a photo on any social profile would be.
-- ============================================================

insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true)
on conflict (id) do nothing;

-- Anyone can view avatars (the bucket is public, but an explicit
-- policy is still required for storage.objects reads).
create policy "Anyone can view avatars"
  on storage.objects for select
  using (bucket_id = 'avatars');

-- A user can only upload/replace their own avatar. Files are expected
-- to be stored at a path starting with the user's own id, e.g.
-- "<user-id>/avatar.jpg" — this policy checks that the first folder
-- in the path matches the uploader's own auth id.
create policy "Users can upload their own avatar"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "Users can replace their own avatar"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

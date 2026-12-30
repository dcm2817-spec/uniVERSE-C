# uniVERSE: Supabase setup order

Run these in the SQL Editor, in this order. Each file is safe to re-run.

1. supabase_schema.sql
2. supabase_phone_lookup.sql
3. supabase_avatars_bucket.sql
4. supabase_interests_groups_fixed.sql   (not the file without "_fixed")
5. supabase_typed_groups.sql
6. supabase_notifications.sql
7. supabase_posts_edit.sql
8. supabase_messages.sql
9. supabase_reports_blocking.sql
10. supabase_comments.sql
11. supabase_realtime_messages.sql

Edge Functions (Dashboard > Edge Functions > create, paste, deploy):

- delete-account.ts        no secrets needed
- ai-match.ts              secret: ANTHROPIC_API_KEY
- ai-summarize-post.ts     secret: ANTHROPIC_API_KEY

Also set: Authentication > Providers > Email > "Confirm email" off, and add
https://project-1-seven-self.vercel.app/reset-password to Authentication > URL
Configuration > Redirect URLs.

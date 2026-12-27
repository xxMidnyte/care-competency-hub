# RLS baseline (proposed, not applied)

`0001_baseline_rls.sql` was written from the app code alone. **Do not run it on production first.**

1. Run the schema-export query (in the review thread) and compare columns/policies with the assumptions at the top of the SQL.
2. Apply to a Supabase branch / staging project; click through login, org creation, policies, drills, staff, assignments.
3. Add policies for the tables listed under "NOT COVERED", then move the file into `supabase/migrations/`.
4. Apply this **before or together with** the `create-org` page change that calls `create_organization()`.

Known follow-ups:
- `policies` PDFs are uploaded to a **public** storage bucket and shared by public URL. Make the bucket private and serve signed URLs.
- `/api/*` routes use the service role after checking membership in code; RLS is the second layer for direct browser queries.

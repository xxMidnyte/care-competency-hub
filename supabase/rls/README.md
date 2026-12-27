# RLS baseline (proposed — NOT applied)

`0001_baseline_rls.sql` was written against the live schema export, but has not been run.
It is a single transaction: if anything is wrong it rolls back and changes nothing.

## Apply order
1. Apply to a **Supabase branch / staging project** first.
2. Deploy the matching app code (this repo's `main`) — it already includes:
   - `/api/drills/stations/[stationId]` (public check-in no longer reads `drill_stations` directly)
   - `create-org` calling `create_organization()` (required once RLS is on)
3. Click through: login, create org, policies (list/upload/edit), staff, facilities, drills + QR check-in,
   assignments, tracks, talent DNA, admin feature toggles (dev org).
4. Apply to production, then re-run the schema export and confirm no public table has `rls = false`.

## Behaviour changes to expect
- `staff_members`: managers see the org's staff; staff see only their own row (was: every org member saw everyone).
- `tracks`/`competencies`/`dashboard_widgets` with `org_id IS NULL` are shared content for every signed-in user; anon can read nothing.
- `anon` has no direct table access at all (all public pages use `/api`).
- Org admins can no longer change `feature_flags`, `plan`, `staff_limit`, etc. Only a `dev` member of an `is_dev_org` org can.
- Users can no longer edit `profiles.role / org_role / is_org_admin`, or point `org_id`/`default_org_id` at an org they aren't in.
- Role resolution = highest of `organization_members` (active) or a linked `staff_members` row (`is_manager` → manager). `instructor` counts as manager.

## Not changed by this script (review separately)
- Storage bucket `policies` is **public** — policy PDFs are reachable by URL. Make it private and serve signed URLs.
- Existing RPCs (`assignment_*`, `mark_assignment_complete`, `verify_assignment`) are callable by `anon` unless they check `auth.uid()`; review their bodies.
- The `send_competency_assignment` / `quick-function` edge functions are not in this repo.
- `/api/*` routes use the service role after checking membership in code; RLS is the second layer for direct browser queries.

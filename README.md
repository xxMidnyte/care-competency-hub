# Care Competency Hub

Competency tracking, policies, drills and survey-readiness tools for care facilities
(carecompetencyhub.com). Next.js (App Router) + Supabase + Gemini.

## Develop

```bash
npm install
cp .env.example .env.local   # fill in values (see below)
npm run dev
```

Scripts: `npm run typecheck`, `npm run lint`, `npm test`, `npm run build`. CI runs all four on every push/PR.

### Environment variables

| Variable | Where | Purpose |
| --- | --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY` | browser + server | Supabase client |
| `SUPABASE_SERVICE_ROLE_KEY` | **server only** | admin client used by API routes after they check the caller |
| `GEMINI_API_KEY` | server only | AI generation |

Edge functions (set as Supabase secrets): `EDGE_FUNCTION_SECRET` (required by `emit_event`,
`process_event`, `generate_overdue_events`; they refuse to run without it).

## Security model

- Every `app/api/**` route authenticates the caller (`Authorization: Bearer <token>`, see
  `lib/serverAuth.ts`) and resolves org/facility membership on the server. Client code calls
  them through `lib/apiFetch.ts`. Never trust an `org_id` from a request body.
- Row Level Security is on for every table; policies live in `supabase/rls/`
  (read `supabase/rls/README.md` first). Run the numbered scripts in order in the SQL editor.
- Policy PDFs are in a **private** bucket and served via short-lived signed URLs.
- Assignment completion rules and quiz scoring are enforced in the database
  (`0005_assignment_integrity.sql`), not just the UI.
- `supabase/rls/tests/` holds a local Postgres test harness for those functions.

## Assignments

One table: `staff_competency_assignments`. Create rows with `buildAssignmentRows()` (`lib/assignments.ts`)
so the competency content (and its quiz) is saved with the assignment. `competency_assignments` and
`assignments` are read-only history after `supabase/rls/0006_unify_assignments.sql`; don't use them.

## Features (plan entitlements)

`lib/features.ts` is the only definition. Values are stored in `organizations.feature_flags`; dev orgs
have everything on. Check with `hasFeature(org, key)` or wrap a route in `<PremiumFeatureGuard>`.
Only platform devs (role `dev` in an `is_dev_org` org) can switch them, from `/dashboard/admin`.
These checks hide pages; they are not enforced by API routes or RLS.

## Known tech debt

- ~120 lint warnings (`any` types, React-compiler hook rules) — downgraded from errors so CI gates new real errors.
- Rate limiting is in-memory per server instance (use a shared store such as Upstash for strict limits).

-- =============================================================================
-- 0001_baseline_rls.sql  —  PROPOSED baseline Row Level Security. NOT APPLIED.
--
-- Written from how the app code uses the database, WITHOUT seeing the live
-- schema. Review against the real schema, run on a staging/branch database
-- first, then move into supabase/migrations/.
--
-- Assumptions (verify!):
--   * organization_members(organization_id, user_id, role)   <- as in lib/userContext.ts
--   * roles: dev | owner | admin | manager | staff           (owner ranks as admin)
--   * organizations(id, name, created_by, is_dev_org, feature_flags)
--   * org-scoped tables have an org_id column; staff_members has auth_user_id
--   * drills / drill_stations / drill_checkins link via drill_id
-- The whole script runs in ONE transaction: any wrong assumption fails loudly
-- and rolls everything back instead of half-applying.
--
-- Tables NOT covered (columns unknown) are listed at the bottom. Any table
-- without RLS is readable AND writable by anyone holding the public anon key.
-- =============================================================================
begin;

-- ---------- helpers ----------------------------------------------------------
create or replace function public.app_role_rank(r text) returns int
language sql immutable as $$
  select case lower(coalesce(r,''))
    when 'dev' then 4 when 'owner' then 3 when 'admin' then 3
    when 'manager' then 2 when 'staff' then 1 else 0 end
$$;

create or replace function public.app_has_role(org uuid, min_role text default 'staff')
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.organization_members m
    where m.user_id = auth.uid()
      and m.organization_id = org
      and public.app_role_rank(m.role) >= public.app_role_rank(min_role))
$$;

-- Platform operator: 'dev' member of an org flagged is_dev_org.
create or replace function public.app_is_dev() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.organization_members m
    join public.organizations o on o.id = m.organization_id
    where m.user_id = auth.uid() and lower(m.role) = 'dev' and coalesce(o.is_dev_org,false))
$$;

grant execute on function public.app_role_rank(text), public.app_has_role(uuid,text),
  public.app_is_dev() to anon, authenticated;

-- ---------- atomic org creation (replaces 3 client-side writes) --------------
create or replace function public.create_organization(org_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); new_id uuid;
begin
  if uid is null then raise exception 'Not signed in'; end if;
  if length(trim(coalesce(org_name,''))) = 0 or length(org_name) > 200 then
    raise exception 'Invalid organization name';
  end if;
  insert into public.organizations(name, created_by) values (trim(org_name), uid)
    returning id into new_id;
  insert into public.organization_members(organization_id, user_id, role)
    values (new_id, uid, 'admin');
  update public.profiles set default_org_id = new_id where id = uid;
  return new_id;
end $$;
revoke all on function public.create_organization(text) from public, anon;
grant execute on function public.create_organization(text) to authenticated;

-- ---------- generic org-scoped table policies --------------------------------
-- (table, org column, min role to read, min role to write, min role to delete, extra read predicate)
-- NULL write/delete role = no client writes (service role / edge functions only).
create or replace function pg_temp.apply_org_policies(
  tbl text, col text, read_role text, write_role text, delete_role text, extra_read text default 'false')
returns void language plpgsql as $$
declare p text;
begin
  execute format('alter table public.%I enable row level security', tbl);
  for p in select policyname from pg_policies where schemaname='public' and tablename=tbl and policyname like 'app\_%' loop
    execute format('drop policy %I on public.%I', p, tbl);
  end loop;

  execute format($f$create policy app_select on public.%I for select to authenticated
    using (public.app_has_role(%I, %L) or (%s))$f$, tbl, col, read_role, extra_read);

  if write_role is not null then
    execute format($f$create policy app_insert on public.%I for insert to authenticated
      with check (public.app_has_role(%I, %L))$f$, tbl, col, write_role);
    execute format($f$create policy app_update on public.%I for update to authenticated
      using (public.app_has_role(%I, %L)) with check (public.app_has_role(%I, %L))$f$,
      tbl, col, write_role, col, write_role);
  end if;
  if delete_role is not null then
    execute format($f$create policy app_delete on public.%I for delete to authenticated
      using (public.app_has_role(%I, %L))$f$, tbl, col, delete_role);
  end if;
end $$;

-- "own row" helpers for staff who are linked to an auth user
-- staff_members.auth_user_id = auth.uid()
select pg_temp.apply_org_policies('facilities',            'org_id','staff',  'admin',  'admin');
select pg_temp.apply_org_policies('staff_members',         'org_id','manager','manager','manager',
  $$(to_jsonb(staff_members)->>'auth_user_id') = auth.uid()::text$$);
select pg_temp.apply_org_policies('policies',              'org_id','staff',  'manager','admin');
select pg_temp.apply_org_policies('drills',                'org_id','staff',  'manager','manager');
select pg_temp.apply_org_policies('competency_templates',  'org_id','staff',  'manager','manager');
select pg_temp.apply_org_policies('survey_deficiencies',   'org_id','manager','manager','manager');
select pg_temp.apply_org_policies('survey_pocs',           'org_id','manager','manager','manager');
select pg_temp.apply_org_policies('policy_ingest_batches', 'org_id','manager','manager','manager');
select pg_temp.apply_org_policies('org_events',            'org_id','staff',  null,     null);
select pg_temp.apply_org_policies('activity_feed',         'org_id','staff',  null,     null);
select pg_temp.apply_org_policies('org_features',          'org_id','staff',  null,     null);
-- assignments: managers manage; a staff member may read their own rows
select pg_temp.apply_org_policies('competency_assignments','org_id','manager','manager','manager',
  $$(to_jsonb(competency_assignments)->>'staff_id') in
     (select s.id::text from public.staff_members s where (to_jsonb(s)->>'auth_user_id') = auth.uid()::text)$$);
select pg_temp.apply_org_policies('staff_competencies',    'org_id','manager','manager','manager',
  $$(to_jsonb(staff_competencies)->>'staff_id') in
     (select s.id::text from public.staff_members s where (to_jsonb(s)->>'auth_user_id') = auth.uid()::text)$$);

-- ---------- drill children (scoped through the parent drill) -----------------
alter table public.drill_stations enable row level security;
alter table public.drill_checkins enable row level security;
drop policy if exists app_select on public.drill_stations;
drop policy if exists app_write  on public.drill_stations;
drop policy if exists app_select on public.drill_checkins;
drop policy if exists app_write  on public.drill_checkins;
create policy app_select on public.drill_stations for select to authenticated
  using (exists (select 1 from public.drills d where d.id = drill_id and public.app_has_role(d.org_id,'staff')));
create policy app_write on public.drill_stations for all to authenticated
  using (exists (select 1 from public.drills d where d.id = drill_id and public.app_has_role(d.org_id,'manager')))
  with check (exists (select 1 from public.drills d where d.id = drill_id and public.app_has_role(d.org_id,'manager')));
-- Check-ins are written by /api/drills/checkin with the service role (anon gets nothing).
create policy app_select on public.drill_checkins for select to authenticated
  using (exists (select 1 from public.drills d where d.id = drill_id and public.app_has_role(d.org_id,'staff')));

-- ---------- organizations / membership ---------------------------------------
alter table public.organizations enable row level security;
drop policy if exists app_select on public.organizations;
drop policy if exists app_update on public.organizations;
create policy app_select on public.organizations for select to authenticated
  using (public.app_has_role(id,'staff') or public.app_is_dev());
create policy app_update on public.organizations for update to authenticated
  using (public.app_has_role(id,'admin') or public.app_is_dev())
  with check (public.app_has_role(id,'admin') or public.app_is_dev());
-- no insert/delete policy: creation goes through create_organization()

-- Org admins must not be able to switch on paid features for themselves.
create or replace function public.app_guard_org_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;  -- service role / SQL editor
  if (new.feature_flags is distinct from old.feature_flags
      or new.is_dev_org is distinct from old.is_dev_org
      or new.created_by is distinct from old.created_by) and not public.app_is_dev() then
    raise exception 'Only platform admins can change feature flags or org ownership';
  end if;
  return new;
end $$;
drop trigger if exists app_guard_org_columns on public.organizations;
create trigger app_guard_org_columns before update on public.organizations
  for each row execute function public.app_guard_org_columns();

alter table public.organization_members enable row level security;
drop policy if exists app_select on public.organization_members;
drop policy if exists app_insert on public.organization_members;
drop policy if exists app_update on public.organization_members;
drop policy if exists app_delete on public.organization_members;
create policy app_select on public.organization_members for select to authenticated
  using (user_id = auth.uid() or public.app_has_role(organization_id,'admin') or public.app_is_dev());
create policy app_insert on public.organization_members for insert to authenticated
  with check (public.app_has_role(organization_id,'admin') and (lower(role) <> 'dev' or public.app_is_dev()));
create policy app_update on public.organization_members for update to authenticated
  using (public.app_has_role(organization_id,'admin'))
  with check (public.app_has_role(organization_id,'admin') and (lower(role) <> 'dev' or public.app_is_dev()));
create policy app_delete on public.organization_members for delete to authenticated
  using (public.app_has_role(organization_id,'admin'));

-- ---------- profiles / talent dna (per-user) ---------------------------------
alter table public.profiles enable row level security;
drop policy if exists app_select on public.profiles;
drop policy if exists app_insert on public.profiles;
drop policy if exists app_update on public.profiles;
create policy app_select on public.profiles for select to authenticated using (id = auth.uid());
create policy app_insert on public.profiles for insert to authenticated with check (id = auth.uid());
create policy app_update on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

-- profiles.role is read by client-side gating; users must not self-promote.
create or replace function public.app_guard_profile_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if (to_jsonb(new)->'role') is distinct from (to_jsonb(old)->'role') and not public.app_is_dev() then
    raise exception 'profiles.role can only be changed by a platform admin';
  end if;
  return new;
end $$;
drop trigger if exists app_guard_profile_columns on public.profiles;
create trigger app_guard_profile_columns before update on public.profiles
  for each row execute function public.app_guard_profile_columns();

alter table public.talent_dna_results enable row level security;
drop policy if exists app_own on public.talent_dna_results;
create policy app_own on public.talent_dna_results for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------- service-role only -------------------------------------------------
-- RLS on with NO policies = only the service role can touch it (used by /api/contact).
alter table public.contact_requests enable row level security;

-- ---------- NOT COVERED (need column info; currently unprotected if RLS is off) ----
--  tracks, track_sections, track_modules, track_assignments, user_track_progress,
--  staff_competency_assignments, staff_competency_progress, assignments, automations,
--  automation_runs, notifications, staff, competencies, care_hub_questions
--  and the views facility_dashboard_snapshot, facility_assignment_stats,
--  staff_compliance_summary (views bypass RLS unless created with security_invoker = true).
-- Find unprotected tables with:
--   select relname from pg_class where relkind='r' and relnamespace='public'::regnamespace and not relrowsecurity;

commit;

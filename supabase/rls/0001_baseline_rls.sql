-- =============================================================================
-- 0001_baseline_rls.sql — PROPOSED baseline Row Level Security (NOT APPLIED)
--
-- Written against the live schema export (tables/columns/policies/RLS flags).
-- Run on a Supabase branch / staging project first. One transaction: any error
-- rolls everything back.
--
-- What it fixes (found in the live DB):
--  * RLS was OFF on: organization_members, facilities, drills, drill_stations,
--    drill_checkins, staff_competencies, survey_deficiencies, survey_pocs,
--    org_features, competencies(+sections/questions/options), assignments,
--    staff_roles, training_*, dashboard_*, quizzes, contact_requests, ...
--    (some had policies defined that were NOT being enforced).
--  * Wide-open policies: "Allow all ... true" on competency_assignments,
--    staff_members, track_assignments; ANY authenticated user could update or
--    delete ANY org's policies; tracks readable by anon.
--  * Users could edit their own profiles.org_id / role / org_role / is_org_admin,
--    and many policies trust those columns -> join any org / self-promote.
--  * organization_members: any user could insert/alter their own membership.
--  * Org admins could change their own plan/feature flags/staff_limit.
--  * 8 compliance views ignored RLS (readable by anon, all orgs).
-- All existing policies on tables this script manages are dropped first
-- (permissive policies are OR'd, so leaving the old ones would defeat these).
--
-- Left as-is (already reasonable): competency_versions, assignment_attempts,
-- question_answers, skill_observations, staff_competency_assignments,
-- notifications, automations, automation_runs, staff_documents, user_track_progress.
-- =============================================================================
begin;

-- ---------- role helpers -----------------------------------------------------
create or replace function public.app_role_rank(r text) returns int
language sql immutable as $$
  select case lower(coalesce(r,''))
    when 'dev' then 4 when 'owner' then 3 when 'admin' then 3
    when 'manager' then 2 when 'instructor' then 2 when 'staff' then 1 else 0 end
$$;

-- Highest role the caller holds in an org: via organization_members, or via a
-- staff_members row linked to their auth user (is_manager => manager, else staff).
create or replace function public.app_org_rank(org uuid) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(max(x.rk), 0) from (
    select public.app_role_rank(m.role) as rk
      from public.organization_members m
     where m.user_id = auth.uid() and m.organization_id = org and m.is_active
    union all
    select case when sm.is_manager then 2 else 1 end
      from public.staff_members sm
     where sm.auth_user_id = auth.uid() and sm.org_id = org
  ) x
$$;

create or replace function public.app_has_role(org uuid, min_role text default 'staff')
returns boolean language sql stable security definer set search_path = public as $$
  select org is not null and public.app_org_rank(org) >= public.app_role_rank(min_role)
$$;

create or replace function public.app_is_dev() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.organization_members m
    join public.organizations o on o.id = m.organization_id
    where m.user_id = auth.uid() and m.is_active and lower(m.role) = 'dev' and o.is_dev_org)
$$;

create or replace function public.app_staff_org(staff uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select org_id from public.staff_members where id = staff
$$;

create or replace function public.app_is_self_staff(staff uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.staff_members
                  where id = staff and auth_user_id = auth.uid())
$$;

revoke all on function public.app_role_rank(text), public.app_org_rank(uuid),
  public.app_has_role(uuid,text), public.app_is_dev(), public.app_staff_org(uuid),
  public.app_is_self_staff(uuid) from public, anon;
grant execute on function public.app_role_rank(text), public.app_org_rank(uuid),
  public.app_has_role(uuid,text), public.app_is_dev(), public.app_staff_org(uuid),
  public.app_is_self_staff(uuid) to authenticated;

-- ---------- atomic org creation ---------------------------------------------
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

  perform set_config('app.bypass_guard', '1', true);  -- let the profile guard through
  insert into public.profiles(id, default_org_id, org_id, org_name, role, org_role, is_org_admin)
    values (uid, new_id, new_id, trim(org_name), 'admin', 'admin', true)
  on conflict (id) do update
    set default_org_id = excluded.default_org_id, org_id = excluded.org_id,
        org_name = excluded.org_name, role = 'admin', org_role = 'admin', is_org_admin = true;
  perform set_config('app.bypass_guard', '', true);
  return new_id;
end $$;
revoke all on function public.create_organization(text) from public, anon;
grant execute on function public.create_organization(text) to authenticated;

-- ---------- policy applier ---------------------------------------------------
-- Drops EVERY existing policy on the table, enables RLS, then creates:
-- select(r) insert(i) update(u) delete(d). NULL = no such policy (service role only).
create or replace function pg_temp.apply(tbl text, r text, i text, u text, d text)
returns void language plpgsql as $$
declare p record;
begin
  execute format('alter table public.%I enable row level security', tbl);
  for p in select policyname from pg_policies where schemaname='public' and tablename=tbl loop
    execute format('drop policy %I on public.%I', p.policyname, tbl);
  end loop;
  if r is not null then execute format('create policy app_select on public.%I for select to authenticated using (%s)', tbl, r); end if;
  if i is not null then execute format('create policy app_insert on public.%I for insert to authenticated with check (%s)', tbl, i); end if;
  if u is not null then execute format('create policy app_update on public.%I for update to authenticated using (%s) with check (%s)', tbl, u, u); end if;
  if d is not null then execute format('create policy app_delete on public.%I for delete to authenticated using (%s)', tbl, d); end if;
end $$;

-- shorthand predicates
-- (evaluated inside each table's policy; org_id etc. refer to that table's columns)

-- ===== tables with org_id =====================================================
select pg_temp.apply('facilities', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'admin')$$, $$public.app_has_role(org_id,'admin')$$, $$public.app_has_role(org_id,'admin')$$);

select pg_temp.apply('staff_members',
  $$public.app_has_role(org_id,'manager') or auth_user_id = auth.uid()$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

select pg_temp.apply('policies', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'admin')$$);

select pg_temp.apply('drills', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

-- CCH Library (shared templates) lives in org 00000000-0000-0000-0000-000000000001
select pg_temp.apply('competency_templates',
  $$org_id = '00000000-0000-0000-0000-000000000001'::uuid or public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

select pg_temp.apply('survey_deficiencies', $$public.app_has_role(org_id,'manager')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);
select pg_temp.apply('survey_pocs', $$public.app_has_role(org_id,'manager')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);
select pg_temp.apply('policy_ingest_batches', $$public.app_has_role(org_id,'manager')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

-- events / feed / features: read-only to clients (edge functions use the service role)
select pg_temp.apply('org_events',    $$public.app_has_role(org_id,'staff')$$, null, null, null);
select pg_temp.apply('activity_feed', $$public.app_has_role(org_id,'staff')$$, null, null, null);
select pg_temp.apply('org_features',  $$public.app_has_role(org_id,'staff')$$, null, null, null);

-- assignments: org members read; managers manage; the assignee may update their own row
select pg_temp.apply('competency_assignments', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$,
  $$public.app_has_role(org_id,'manager') or (staff_id is not null and public.app_is_self_staff(staff_id))
    or exists (select 1 from public.organization_members m where m.id = assignee_id and m.user_id = auth.uid())$$,
  $$public.app_has_role(org_id,'manager')$$);

select pg_temp.apply('assignments',
  $$public.app_has_role(org_id,'manager') or public.app_is_self_staff(staff_id)$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

select pg_temp.apply('track_assignments',
  $$public.app_has_role(org_id,'manager') or public.app_is_self_staff(staff_id)$$,
  $$public.app_has_role(org_id,'manager')$$,
  $$public.app_has_role(org_id,'manager') or public.app_is_self_staff(staff_id)$$,
  $$public.app_has_role(org_id,'manager')$$);

select pg_temp.apply('staff_roles', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'admin')$$, $$public.app_has_role(org_id,'admin')$$, $$public.app_has_role(org_id,'admin')$$);
select pg_temp.apply('training_events', $$public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

-- org_id may be NULL = global/shared content readable by every signed-in user
select pg_temp.apply('competencies', $$org_id is null or public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);
select pg_temp.apply('tracks', $$org_id is null or public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);
select pg_temp.apply('dashboard_widgets', $$org_id is null or public.app_has_role(org_id,'staff')$$,
  $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$, $$public.app_has_role(org_id,'manager')$$);

-- ===== child tables (scoped through a parent) ================================
select pg_temp.apply('track_sections',
  $$exists (select 1 from public.tracks t where t.id = track_sections.track_id and (t.org_id is null or public.app_has_role(t.org_id,'staff')))$$,
  $$exists (select 1 from public.tracks t where t.id = track_sections.track_id and public.app_has_role(t.org_id,'manager'))$$,
  $$exists (select 1 from public.tracks t where t.id = track_sections.track_id and public.app_has_role(t.org_id,'manager'))$$,
  $$exists (select 1 from public.tracks t where t.id = track_sections.track_id and public.app_has_role(t.org_id,'manager'))$$);

select pg_temp.apply('track_modules',
  $$exists (select 1 from public.track_sections s join public.tracks t on t.id = s.track_id where s.id = track_modules.section_id and (t.org_id is null or public.app_has_role(t.org_id,'staff')))$$,
  $$exists (select 1 from public.track_sections s join public.tracks t on t.id = s.track_id where s.id = track_modules.section_id and public.app_has_role(t.org_id,'manager'))$$,
  $$exists (select 1 from public.track_sections s join public.tracks t on t.id = s.track_id where s.id = track_modules.section_id and public.app_has_role(t.org_id,'manager'))$$,
  $$exists (select 1 from public.track_sections s join public.tracks t on t.id = s.track_id where s.id = track_modules.section_id and public.app_has_role(t.org_id,'manager'))$$);

select pg_temp.apply('drill_stations',
  $$exists (select 1 from public.drills d where d.id = drill_stations.drill_id and public.app_has_role(d.org_id,'staff'))$$,
  $$exists (select 1 from public.drills d where d.id = drill_stations.drill_id and public.app_has_role(d.org_id,'manager'))$$,
  $$exists (select 1 from public.drills d where d.id = drill_stations.drill_id and public.app_has_role(d.org_id,'manager'))$$,
  $$exists (select 1 from public.drills d where d.id = drill_stations.drill_id and public.app_has_role(d.org_id,'manager'))$$);

-- check-ins are written by /api/drills/checkin (service role); clients may only read
select pg_temp.apply('drill_checkins',
  $$exists (select 1 from public.drills d where d.id = drill_checkins.drill_id and public.app_has_role(d.org_id,'staff'))$$,
  null, null, null);

-- staff_* tables have no org_id: resolve it via staff_members
select pg_temp.apply('staff_competencies',
  $$public.app_has_role(public.app_staff_org(staff_id),'manager') or public.app_is_self_staff(staff_id)$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$);
select pg_temp.apply('staff_role_assignments',
  $$public.app_has_role(public.app_staff_org(staff_id),'manager') or public.app_is_self_staff(staff_id)$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$,
  $$public.app_has_role(public.app_staff_org(staff_id),'manager')$$);

select pg_temp.apply('role_competency_requirements',
  $$exists (select 1 from public.staff_roles r where r.id = role_competency_requirements.role_id and public.app_has_role(r.org_id,'staff'))$$,
  $$exists (select 1 from public.staff_roles r where r.id = role_competency_requirements.role_id and public.app_has_role(r.org_id,'admin'))$$,
  $$exists (select 1 from public.staff_roles r where r.id = role_competency_requirements.role_id and public.app_has_role(r.org_id,'admin'))$$,
  $$exists (select 1 from public.staff_roles r where r.id = role_competency_requirements.role_id and public.app_has_role(r.org_id,'admin'))$$);

select pg_temp.apply('facility_competency_overrides',
  $$exists (select 1 from public.facilities f where f.id = facility_competency_overrides.facility_id and public.app_has_role(f.org_id,'staff'))$$,
  $$exists (select 1 from public.facilities f where f.id = facility_competency_overrides.facility_id and public.app_has_role(f.org_id,'manager'))$$,
  $$exists (select 1 from public.facilities f where f.id = facility_competency_overrides.facility_id and public.app_has_role(f.org_id,'manager'))$$,
  $$exists (select 1 from public.facilities f where f.id = facility_competency_overrides.facility_id and public.app_has_role(f.org_id,'manager'))$$);

select pg_temp.apply('training_event_attendance',
  $$public.app_is_self_staff(staff_id) or exists (select 1 from public.training_events e where e.id = training_event_attendance.event_id and public.app_has_role(e.org_id,'manager'))$$,
  $$exists (select 1 from public.training_events e where e.id = training_event_attendance.event_id and public.app_has_role(e.org_id,'manager'))$$,
  $$exists (select 1 from public.training_events e where e.id = training_event_attendance.event_id and public.app_has_role(e.org_id,'manager'))$$,
  $$exists (select 1 from public.training_events e where e.id = training_event_attendance.event_id and public.app_has_role(e.org_id,'manager'))$$);

-- competency content engine (competency_versions already has RLS; these did not)
select pg_temp.apply('competency_sections',
  $$exists (select 1 from public.competencies c where c.id = competency_sections.competency_id and (c.org_id is null or public.app_has_role(c.org_id,'staff')))$$,
  $$exists (select 1 from public.competencies c where c.id = competency_sections.competency_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competencies c where c.id = competency_sections.competency_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competencies c where c.id = competency_sections.competency_id and public.app_has_role(c.org_id,'manager'))$$);

select pg_temp.apply('questions',
  $$exists (select 1 from public.competency_versions v join public.competencies c on c.id = v.competency_id where v.id = questions.competency_version_id and (c.org_id is null or public.app_has_role(c.org_id,'staff')))$$,
  $$exists (select 1 from public.competency_versions v join public.competencies c on c.id = v.competency_id where v.id = questions.competency_version_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competency_versions v join public.competencies c on c.id = v.competency_id where v.id = questions.competency_version_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competency_versions v join public.competencies c on c.id = v.competency_id where v.id = questions.competency_version_id and public.app_has_role(c.org_id,'manager'))$$);

select pg_temp.apply('question_options',
  $$exists (select 1 from public.questions q where q.id = question_options.question_id)$$,
  $$exists (select 1 from public.questions q join public.competency_versions v on v.id = q.competency_version_id join public.competencies c on c.id = v.competency_id where q.id = question_options.question_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.questions q join public.competency_versions v on v.id = q.competency_version_id join public.competencies c on c.id = v.competency_id where q.id = question_options.question_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.questions q join public.competency_versions v on v.id = q.competency_version_id join public.competencies c on c.id = v.competency_id where q.id = question_options.question_id and public.app_has_role(c.org_id,'manager'))$$);

select pg_temp.apply('quizzes',
  $$competency_id is null or exists (select 1 from public.competencies c where c.id = quizzes.competency_id)$$,
  $$exists (select 1 from public.competencies c where c.id = quizzes.competency_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competencies c where c.id = quizzes.competency_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.competencies c where c.id = quizzes.competency_id and public.app_has_role(c.org_id,'manager'))$$);
select pg_temp.apply('quiz_questions',
  $$exists (select 1 from public.quizzes z where z.id = quiz_questions.quiz_id)$$,
  $$exists (select 1 from public.quizzes z join public.competencies c on c.id = z.competency_id where z.id = quiz_questions.quiz_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.quizzes z join public.competencies c on c.id = z.competency_id where z.id = quiz_questions.quiz_id and public.app_has_role(c.org_id,'manager'))$$,
  $$exists (select 1 from public.quizzes z join public.competencies c on c.id = z.competency_id where z.id = quiz_questions.quiz_id and public.app_has_role(c.org_id,'manager'))$$);
select pg_temp.apply('quiz_attempts', $$user_id = auth.uid()$$, $$user_id = auth.uid()$$, null, null);

-- dashboards
select pg_temp.apply('dashboard_layouts',
  $$user_id = auth.uid() or public.app_has_role(org_id,'staff')$$,
  $$user_id = auth.uid() or public.app_has_role(org_id,'manager')$$,
  $$user_id = auth.uid() or public.app_has_role(org_id,'manager')$$,
  $$user_id = auth.uid() or public.app_has_role(org_id,'manager')$$);
select pg_temp.apply('dashboard_widget_overrides',
  $$exists (select 1 from public.dashboard_layouts l where l.id = dashboard_widget_overrides.layout_id)$$,
  $$exists (select 1 from public.dashboard_layouts l where l.id = dashboard_widget_overrides.layout_id and (l.user_id = auth.uid() or public.app_has_role(l.org_id,'manager')))$$,
  $$exists (select 1 from public.dashboard_layouts l where l.id = dashboard_widget_overrides.layout_id and (l.user_id = auth.uid() or public.app_has_role(l.org_id,'manager')))$$,
  $$exists (select 1 from public.dashboard_layouts l where l.id = dashboard_widget_overrides.layout_id and (l.user_id = auth.uid() or public.app_has_role(l.org_id,'manager')))$$);

-- legacy table: not used by the app; users may only see their own rows
select pg_temp.apply('org_memberships', $$user_id = auth.uid()$$, null, null, null);

-- static reference data for the Talent DNA quiz: read-only for signed-in users
select pg_temp.apply('care_hub_questions',   $$true$$, null, null, null);
select pg_temp.apply('care_hub_themes',      $$true$$, null, null, null);
select pg_temp.apply('track_recommendations',$$true$$, null, null, null);

-- Talent DNA: own results; managers see results of people in their own org(s) only
select pg_temp.apply('talent_dna_results',
  $$user_id = auth.uid() or exists (
      select 1 from public.organization_members t
      join public.organization_members v on v.organization_id = t.organization_id
      where t.user_id = talent_dna_results.user_id and v.user_id = auth.uid()
        and v.is_active and public.app_role_rank(v.role) >= 2)$$,
  $$user_id = auth.uid()$$, $$user_id = auth.uid()$$, null);

-- contact form storage: service role only (no policies)
alter table public.contact_requests enable row level security;
do $$ declare p record; begin
  for p in select policyname from pg_policies where schemaname='public' and tablename='contact_requests' loop
    execute format('drop policy %I on public.contact_requests', p.policyname);
  end loop; end $$;

-- ===== organizations & membership ============================================
select pg_temp.apply('organizations',
  $$created_by = auth.uid() or public.app_has_role(id,'staff') or public.app_is_dev()$$,
  null,  -- creation only via create_organization()
  $$public.app_has_role(id,'admin') or public.app_is_dev()$$,
  $$public.app_has_role(id,'admin') or public.app_is_dev()$$);

-- Org admins must not edit their own plan / entitlements / ownership.
create or replace function public.app_guard_org_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;  -- service role / SQL editor
  if (new.feature_flags is distinct from old.feature_flags
      or new.is_dev_org is distinct from old.is_dev_org
      or new.is_internal is distinct from old.is_internal
      or new.is_internal_dev is distinct from old.is_internal_dev
      or new.plan is distinct from old.plan
      or new.plan_tier is distinct from old.plan_tier
      or new.staff_limit is distinct from old.staff_limit
      or new.track_builder_enabled is distinct from old.track_builder_enabled
      or new.ai_builder_enabled is distinct from old.ai_builder_enabled
      or new.multi_facility_enabled is distinct from old.multi_facility_enabled
      or new.created_by is distinct from old.created_by)
     and not public.app_is_dev() then
    raise exception 'Only platform admins can change plan, entitlements or ownership';
  end if;
  return new;
end $$;
drop trigger if exists app_guard_org_columns on public.organizations;
create trigger app_guard_org_columns before update on public.organizations
  for each row execute function public.app_guard_org_columns();

select pg_temp.apply('organization_members',
  $$user_id = auth.uid() or public.app_has_role(organization_id,'admin') or public.app_is_dev()$$,
  $$public.app_has_role(organization_id,'admin') and lower(role) in ('owner','admin','manager','instructor','staff')$$,
  $$public.app_has_role(organization_id,'admin') and lower(role) in ('owner','admin','manager','instructor','staff')$$,
  $$public.app_has_role(organization_id,'admin')$$);
-- ('dev' memberships can only be created with the service role / SQL editor.)

-- ===== profiles: keep existing own-row policies, block self-promotion ========
-- Policies elsewhere used profiles.org_id / role as the source of truth, so users
-- must not be able to point them at another org or grant themselves a role.
create or replace function public.app_guard_profile_columns() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or current_setting('app.bypass_guard', true) = '1' then return new; end if;
  if public.app_is_dev() then return new; end if;

  if new.role is distinct from old.role
     or new.org_role is distinct from old.org_role
     or new.is_org_admin is distinct from old.is_org_admin then
    raise exception 'Role fields can only be changed by an administrator';
  end if;
  if (new.org_id is distinct from old.org_id and new.org_id is not null
        and not public.app_has_role(new.org_id,'staff'))
     or (new.default_org_id is distinct from old.default_org_id and new.default_org_id is not null
        and not public.app_has_role(new.default_org_id,'staff')) then
    raise exception 'You are not a member of that organization';
  end if;
  return new;
end $$;
drop trigger if exists app_guard_profile_columns on public.profiles;
create trigger app_guard_profile_columns before update on public.profiles
  for each row execute function public.app_guard_profile_columns();

-- profiles.insert: a new profile must not carry privileged values
drop policy if exists "Profiles - user can insert own" on public.profiles;
create policy "Profiles - user can insert own" on public.profiles for insert to authenticated
  with check (id = auth.uid() and role is null and org_role is null
              and coalesce(is_org_admin,false) = false and org_id is null);

-- ===== views: enforce the caller's RLS and hide from anon =====================
do $$ declare v text; begin
  foreach v in array array['staff_compliance_summary','staff_competency_progress',
    'facility_assignment_stats','facility_dashboard_snapshot','facility_high_risk_competencies',
    'staff_profile_stats','org_compliance_overview','facility_compliance_overview'] loop
    execute format('alter view public.%I set (security_invoker = true)', v);
  end loop; end $$;

-- ===== anon should reach nothing directly (all public access goes via /api) ===
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;

commit;

-- After applying, re-run the schema export; every table should show rls = true:
--   select relname from pg_class where relkind='r' and relnamespace='public'::regnamespace and not relrowsecurity;

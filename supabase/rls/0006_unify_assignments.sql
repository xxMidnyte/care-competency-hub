-- =============================================================================
-- 0006_unify_assignments.sql — one assignments table: staff_competency_assignments.
--
-- Copies rows from the two older tables, then makes those read-only:
--   competency_assignments  (old manager dashboard / My Competencies)
--   assignments             (automations; old overdue reminders)
--
-- Run AFTER 0005 and after the matching app code is live. Nothing is deleted.
-- Safe to re-run: copied rows keep their id and are not copied twice.
--
-- A row is copied when its staff member (same org) and competency still exist, and
-- the staff member doesn't already have that competency in the same state
-- (open / completed). Completed rows stay completed, without quiz or evidence.
-- The result lists every old row and what happened to it, summarised by outcome.
-- =============================================================================
begin;

do $$ begin
  if to_regprocedure('public.app_quiz_question_count(text)') is null then
    raise exception 'Run 0005_assignment_integrity.sql first';
  end if;
end $$;

drop table if exists pg_temp.old_rows;
create temp table old_rows as
with src as (
  select 'competency_assignments' as source, ca.id, ca.org_id,
         -- some rows point at an organization_members row instead of a staff row
         coalesce(ca.staff_id, (
           select sm.id from public.organization_members om
           join public.staff_members sm on sm.auth_user_id = om.user_id and sm.org_id = ca.org_id
           where om.id = ca.assignee_id limit 1)) as staff_id,
         ca.facility_id, ca.competency_id, ca.assigned_by, ca.status,
         ca.due_date::date as due_date, ca.created_at,
         coalesce(ca.completed_at, ca.last_status_change_at, ca.created_at) as done_at,
         (lower(ca.status) = 'completed' or ca.completed_at is not null) as done
    from public.competency_assignments ca
  union all
  select 'assignments', a.id, a.org_id, a.staff_id, a.facility_id, a.competency_id, null::uuid,
         a.status, a.due_date, a.created_at, coalesce(a.completed_at, a.created_at),
         (lower(a.status) = 'completed' or a.completed_at is not null)
    from public.assignments a
)
select src.*, t.title, t.content, coalesce(t.risk_level, t.risk) as risk,
       coalesce((select f.id from public.facilities f where f.id = src.facility_id), sm.facility_id) as fac,
       (select u.id from auth.users u where u.id = src.assigned_by) as assigner,
       case
         when sm.id is null then 'not copied: staff member not found'
         when t.id is null then 'not copied: competency not found'
         when exists (select 1 from public.staff_competency_assignments x where x.id = src.id)
           then 'already copied'
         when exists (select 1 from public.staff_competency_assignments x
                       where x.staff_id = src.staff_id and x.competency_id = src.competency_id
                         and (lower(x.status) = 'completed') = src.done)
           then 'not copied: already assigned in the main table'
         when row_number() over (partition by src.staff_id, src.competency_id, src.done
                                 order by src.created_at desc, src.id) > 1
           then 'not copied: duplicate of a newer old row'
         else 'copied'
       end as outcome
  from src
  left join public.staff_members sm on sm.id = src.staff_id and sm.org_id = src.org_id
  left join public.competency_templates t on t.id = src.competency_id;

with ins as (
  insert into public.staff_competency_assignments
    (id, org_id, staff_id, facility_id, competency_id, competency_title, competency_content,
     competency_risk, assigned_by, assigned_at, due_date, status, completed_at)
  select id, org_id, staff_id, fac, competency_id, title, content, risk, assigner, created_at,
         due_date, case when done then 'completed' else 'assigned' end,
         case when done then done_at end
    from old_rows where outcome = 'copied'
  on conflict do nothing
  returning id
)
update old_rows o set outcome = 'not copied: blocked by a unique rule on the main table'
 where o.outcome = 'copied' and not exists (select 1 from ins where ins.id = o.id);

-- Assignments made from the library were saved without title/content, so their quiz never
-- showed. Fill those in; content only for open ones, so finished records don't change.
update public.staff_competency_assignments a
   set competency_title   = coalesce(a.competency_title, t.title),
       competency_risk    = coalesce(a.competency_risk, t.risk_level, t.risk),
       competency_content = case when lower(a.status) = 'completed' or a.verified_at is not null
                                 then a.competency_content
                                 else coalesce(a.competency_content, t.content) end
  from public.competency_templates t
 where t.id = a.competency_id
   and (a.competency_title is null or a.competency_risk is null or a.competency_content is null);

-- Old tables become read-only for app users (the select policy stays).
do $$
declare p record;
begin
  for p in select tablename, policyname from pg_policies
            where schemaname = 'public' and tablename in ('competency_assignments','assignments')
              and cmd <> 'SELECT' loop
    execute format('drop policy %I on public.%I', p.policyname, p.tablename);
  end loop;
end $$;

commit;

select source, outcome, count(*) as rows from old_rows group by 1, 2 order by 1, 2;

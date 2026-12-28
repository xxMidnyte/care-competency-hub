-- Tests 0006 against the mock schema: run setup.sql, 0002, 0005, then this file from this folder.
\set ON_ERROR_STOP on
set client_min_messages = warning;
create table auth.users(id uuid primary key);
create table facilities(id uuid primary key);
alter table staff_members add column facility_id uuid;
create table competency_templates(id uuid primary key, title text, content text not null, risk text, risk_level text);
create table competency_assignments(id uuid primary key default gen_random_uuid(), org_id uuid not null, staff_id uuid,
  assignee_id uuid, facility_id uuid, competency_id uuid, assigned_by uuid, status text not null, due_date timestamptz,
  created_at timestamptz not null default now(), last_status_change_at timestamptz not null default now(), completed_at timestamptz);
create table assignments(id uuid primary key default gen_random_uuid(), org_id uuid not null, staff_id uuid not null,
  facility_id uuid, competency_id uuid, status text not null, due_date date, created_at timestamptz not null default now(), completed_at timestamptz);
alter table competency_assignments enable row level security;
alter table assignments enable row level security;
grant all on competency_assignments, assignments to authenticated;
create policy app_select on competency_assignments for select to authenticated using (true);
create policy app_insert on competency_assignments for insert to authenticated with check (true);
create policy app_update on competency_assignments for update to authenticated using (true);

create function pg_temp.u(n text) returns uuid language sql immutable as $$ select md5(n)::uuid $$;
insert into auth.users values (pg_temp.u('mgr'));
insert into facilities values (pg_temp.u('fac'));
insert into organization_members(id, organization_id, user_id, role) values (pg_temp.u('om2'), pg_temp.u('org'), pg_temp.u('user2'), 'staff');
insert into staff_members(id, org_id, auth_user_id, facility_id) values
 (pg_temp.u('s1'), pg_temp.u('org'), pg_temp.u('user1'), pg_temp.u('fac')),
 (pg_temp.u('s2'), pg_temp.u('org'), pg_temp.u('user2'), null),
 (pg_temp.u('s3'), pg_temp.u('org'), null, null);
insert into competency_templates values
 (pg_temp.u('c1'), 'One', '{"quiz":"1. Q"}', 'High', null), (pg_temp.u('c2'), 'Two', '{}', 'Low', 'Medium'),
 (pg_temp.u('c3'), 'Three', '{}', null, null);
insert into competency_assignments(id, org_id, staff_id, assignee_id, competency_id, assigned_by, status, due_date, created_at, completed_at) values
 (pg_temp.u('a-open'),    pg_temp.u('org'),  pg_temp.u('s1'), null, pg_temp.u('c1'), pg_temp.u('mgr'),   'assigned',  '2030-01-02', now(), null),
 (pg_temp.u('a-older'),   pg_temp.u('org'),  pg_temp.u('s1'), null, pg_temp.u('c1'), null,               'assigned',  null, now() - interval '9 days', null),
 (pg_temp.u('a-done'),    pg_temp.u('org'),  pg_temp.u('s1'), null, pg_temp.u('c2'), pg_temp.u('ghost'), 'completed', null, now(), '2025-05-05'),
 (pg_temp.u('a-member'),  pg_temp.u('org'),  null, pg_temp.u('om2'), pg_temp.u('c2'), null,              'assigned',  null, now(), null),
 (pg_temp.u('a-exists'),  pg_temp.u('org'),  pg_temp.u('s3'), null, pg_temp.u('c1'), null,               'assigned',  null, now(), null),
 (pg_temp.u('a-history'), pg_temp.u('org'),  pg_temp.u('s3'), null, pg_temp.u('c1'), null,               'completed', null, now(), '2024-01-01'),
 (pg_temp.u('a-nocomp'),  pg_temp.u('org'),  pg_temp.u('s1'), null, pg_temp.u('gone'), null,             'assigned',  null, now(), null),
 (pg_temp.u('a-xorg'),    pg_temp.u('org2'), pg_temp.u('s1'), null, pg_temp.u('c3'), null,               'assigned',  null, now(), null);
insert into assignments(id, org_id, staff_id, competency_id, status, due_date) values
 (pg_temp.u('b-auto'), pg_temp.u('org'), pg_temp.u('s1'), pg_temp.u('c3'), 'assigned', '2020-01-01');
insert into staff_competency_assignments(id, org_id, staff_id, competency_id, status, completed_at) values
 (pg_temp.u('m-open'), pg_temp.u('org'), pg_temp.u('s3'), pg_temp.u('c1'), 'assigned', null),
 (pg_temp.u('m-done'), pg_temp.u('org'), pg_temp.u('s3'), pg_temp.u('c2'), 'completed', now());

\ir ../0006_unify_assignments.sql
create temp table first_run as select * from staff_competency_assignments;
\ir ../0006_unify_assignments.sql

\echo ===== RESULTS =====
select case when ok then 'PASS' else 'FAIL' end as r, name from (values
 ('exactly the right rows copied', (select array_agg(id order by id) from staff_competency_assignments) =
   (select array_agg(pg_temp.u(n) order by pg_temp.u(n)) from unnest(array['m-open','m-done','a-open','a-done','a-member','a-history','b-auto']) n)),
 ('snapshot, risk, due date, facility, assigner', (select competency_title='One' and competency_content='{"quiz":"1. Q"}' and competency_risk='High'
     and due_date='2030-01-02' and facility_id=pg_temp.u('fac') and assigned_by=pg_temp.u('mgr') and completed_at is null
   from staff_competency_assignments where id=pg_temp.u('a-open'))),
 ('completed keeps its date; unknown assigner dropped', (select status='completed' and completed_at='2025-05-05' and assigned_by is null
     and competency_risk='Medium' from staff_competency_assignments where id=pg_temp.u('a-done'))),
 ('member-based row mapped to staff', (select staff_id=pg_temp.u('s2') from staff_competency_assignments where id=pg_temp.u('a-member'))),
 ('open library row gets its quiz back', (select app_quiz_question_count(competency_content)=1 from staff_competency_assignments where id=pg_temp.u('m-open'))),
 ('completed row content untouched', (select competency_content is null and competency_title='Two' from staff_competency_assignments where id=pg_temp.u('m-done'))),
 ('re-run changes nothing', not exists (select to_jsonb(s) from staff_competency_assignments s except select to_jsonb(f) from first_run f)
     and (select count(*) from first_run) = (select count(*) from staff_competency_assignments)),
 ('old rows kept', (select count(*) from competency_assignments)=8),
 ('old table: only the select policy left', (select array_agg(cmd) from pg_policies where tablename='competency_assignments') = array['SELECT'])
) v(name, ok);

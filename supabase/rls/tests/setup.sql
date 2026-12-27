drop database if exists t5; create database t5;
\c t5
do $$ begin if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if; if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if; end $$;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
grant usage on schema public, auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;

create table organization_members(id uuid primary key default gen_random_uuid(), organization_id uuid, user_id uuid, role text, is_active boolean default true);
create table staff_members(id uuid primary key default gen_random_uuid(), org_id uuid, auth_user_id uuid, is_manager boolean default false);
create table staff_competency_assignments(
  id uuid primary key default gen_random_uuid(), org_id uuid, staff_id uuid, facility_id uuid, due_date date,
  assigned_at timestamptz default now(), assigned_by uuid, notes text, competency_id uuid, competency_title text,
  competency_risk text, competency_content text, status text default 'assigned', completed_at timestamptz,
  verified_at timestamptz, verified_by uuid, review_acknowledged_at timestamptz, quiz_score int,
  quiz_completed_at timestamptz, quiz_answers jsonb, evidence_type text, evidence_notes text, updated_at timestamptz default now());
grant all on all tables in schema public to anon, authenticated;

-- production versions as pasted by the user
create function public.is_org_manager(p_org_id uuid) returns boolean language sql stable security definer as $$
  select exists (select 1 from public.organization_members om where om.organization_id = p_org_id
    and om.user_id = auth.uid() and om.is_active = true and om.role in ('dev','admin','manager')); $$;
create function public.mark_assignment_complete(uuid) returns void language sql as $$ select 1 $$;
create function public.verify_assignment(uuid) returns void language sql as $$ select 1 $$;
create function public.assignment_verify(p_assignment_id uuid) returns void language plpgsql security definer set search_path to 'public' as $f$
declare v_org_id uuid; begin
  select org_id into v_org_id from public.staff_competency_assignments where id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if not public.is_org_manager(v_org_id) then raise exception 'Not allowed'; end if;
  update public.staff_competency_assignments set verified_at = now(), verified_by = auth.uid() where id = p_assignment_id;
end; $f$;
create function public.assignment_ack_review(uuid) returns void language sql as $$ select 1 $$;
create function public.assignment_mark_complete(uuid) returns void language sql as $$ select 1 $$;
create function public.assignment_save_evidence(uuid,text,text) returns void language sql as $$ select 1 $$;
create function public.assignment_save_quiz(uuid,jsonb,integer) returns void language sql as $$ select 1 $$;
-- the old trigger function, exactly as in production (not attached)
create function public.enforce_sca_staff_update() returns trigger language plpgsql as $$ begin return new; end $$;

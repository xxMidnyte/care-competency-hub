-- 0002_function_hardening.sql — security fixes for assignment RPCs (found in live DB).
-- Applied manually to production by the project owner from the SQL editor; kept here for the record.
--
-- 1. assignment_ack_review / _mark_complete / _save_evidence / _save_quiz:
--    `if not (auth.uid() = v_staff_auth or is_org_manager(...))` evaluates to NULL
--    (not false) when auth.uid() or v_staff_auth is NULL, and `if NULL` does not raise.
--    => anonymous callers passed the check. Now: require auth.uid() and coalesce to false.
-- 2. mark_assignment_complete / verify_assignment had NO permission check and were
--    executable by anon (unused by the app) => execute revoked from everyone but service_role.
-- 3. is_org_manager: pinned search_path, now counts 'owner'.
-- 4. EXECUTE revoked from anon/public on the rest.
--
-- Follow-up (not done): assignment_save_quiz trusts the client-supplied quiz_score.
-- Statements below are idempotent (create or replace / revoke).

begin;

create or replace function public.assignment_ack_review(p_assignment_id uuid)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz;
begin
  select a.org_id, s.auth_user_id, a.verified_at into v_org_id, v_staff_auth, v_verified_at
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;
  update public.staff_competency_assignments set review_acknowledged_at = now() where id = p_assignment_id;
end; $function$;

create or replace function public.assignment_mark_complete(p_assignment_id uuid)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz;
begin
  select a.org_id, s.auth_user_id, a.verified_at into v_org_id, v_staff_auth, v_verified_at
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;
  update public.staff_competency_assignments set status = 'completed', completed_at = now() where id = p_assignment_id;
end; $function$;

create or replace function public.assignment_save_evidence(p_assignment_id uuid, p_evidence_type text, p_evidence_notes text)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz;
begin
  select a.org_id, s.auth_user_id, a.verified_at into v_org_id, v_staff_auth, v_verified_at
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;
  update public.staff_competency_assignments
  set evidence_type = nullif(p_evidence_type,''), evidence_notes = nullif(p_evidence_notes,'')
  where id = p_assignment_id;
end; $function$;

create or replace function public.assignment_save_quiz(p_assignment_id uuid, p_quiz_answers jsonb, p_quiz_score integer)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz;
begin
  select a.org_id, s.auth_user_id, a.verified_at into v_org_id, v_staff_auth, v_verified_at
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;
  update public.staff_competency_assignments
  set quiz_answers = p_quiz_answers, quiz_completed_at = now(), quiz_score = p_quiz_score
  where id = p_assignment_id;
end; $function$;

create or replace function public.is_org_manager(p_org_id uuid)
 returns boolean language sql stable security definer set search_path to 'public' as $function$
  select exists (
    select 1 from public.organization_members om
    where om.organization_id = p_org_id and om.user_id = auth.uid()
      and om.is_active = true and om.role in ('dev','owner','admin','manager'));
$function$;

revoke all on function public.mark_assignment_complete(uuid) from public, anon, authenticated;
revoke all on function public.verify_assignment(uuid)        from public, anon, authenticated;

revoke all on function public.assignment_ack_review(uuid)                 from public, anon;
revoke all on function public.assignment_mark_complete(uuid)              from public, anon;
revoke all on function public.assignment_save_evidence(uuid,text,text)    from public, anon;
revoke all on function public.assignment_save_quiz(uuid,jsonb,integer)    from public, anon;
revoke all on function public.assignment_verify(uuid)                     from public, anon;
revoke all on function public.is_org_manager(uuid)                        from public, anon;
grant execute on function public.assignment_ack_review(uuid),
  public.assignment_mark_complete(uuid), public.assignment_save_evidence(uuid,text,text),
  public.assignment_save_quiz(uuid,jsonb,integer), public.assignment_verify(uuid),
  public.is_org_manager(uuid) to authenticated;

commit;

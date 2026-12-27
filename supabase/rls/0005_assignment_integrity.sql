-- =============================================================================
-- 0005_assignment_integrity.sql — server-side enforcement for assignment completion.
--
-- Problems fixed (staff_competency_assignments):
--  1. assignment_save_quiz saved a score computed in the browser (any value).
--  2. assignment_mark_complete did not check review / quiz / evidence — the
--     "required steps" rule only existed in the UI.
--  3. RLS policy sca_update_staff_own let staff PATCH their own row directly
--     through the REST API (quiz_score, status, ...), skipping the functions.
--     The enforce_sca_staff_update trigger only blocked some columns and may not
--     have been attached at all.
--
-- New rules:
--  * Quiz score is computed here: % of the competency's quiz questions that have a
--    non-blank answer (same meaning the UI showed). Client-sent score is ignored.
--  * Staff can mark complete only when: review acknowledged, quiz fully answered
--    (if the competency has a quiz), and evidence type/notes present.
--    Managers (is_org_manager) may complete on a staff member's behalf.
--  * Staff can no longer UPDATE their assignment row directly; only the
--    assignment_* functions (which set a transaction-local flag) may change it.
--  * Service role / SQL editor (auth.uid() is null) is unaffected.
--
-- Safe to re-run. Deploy the app change (it stops sending p_quiz_score and uses a
-- stricter "quiz passed" check) before or together with this.
-- =============================================================================
begin;

-- Mirrors extractQuizQuestions() in app/dashboard/assignments/[id]/page.tsx
create or replace function public.app_quiz_question_count(p_content text) returns int
language plpgsql immutable set search_path = public as $$
declare j jsonb; q text; n int := 0; line text;
begin
  begin
    j := p_content::jsonb;
  exception when others then
    return 0;
  end;
  -- (jsonb_typeof of a missing key is NULL, so compare null-safely)
  if jsonb_typeof(j) is distinct from 'object' or jsonb_typeof(j->'quiz') is distinct from 'string' then return 0; end if;
  q := j->>'quiz';
  foreach line in array regexp_split_to_array(q, E'\n') loop
    line := btrim(line);
    line := regexp_replace(line, '^\d+\.\s*', '');
    line := regexp_replace(line, '^[-•]\s*', '');
    if btrim(line) <> '' then n := n + 1; end if;
  end loop;
  return n;
end $$;

-- ---------- staff-facing actions ---------------------------------------------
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

  perform set_config('app.sca_rpc', '1', true);
  update public.staff_competency_assignments set review_acknowledged_at = now() where id = p_assignment_id;
  perform set_config('app.sca_rpc', '', true);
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
  if length(coalesce(p_evidence_type,'')) > 200 or length(coalesce(p_evidence_notes,'')) > 10000 then
    raise exception 'Evidence is too long';
  end if;

  perform set_config('app.sca_rpc', '1', true);
  update public.staff_competency_assignments
  set evidence_type = nullif(btrim(p_evidence_type),''), evidence_notes = nullif(btrim(p_evidence_notes),'')
  where id = p_assignment_id;
  perform set_config('app.sca_rpc', '', true);
end; $function$;

-- p_quiz_score is kept (with a default) so older clients don't break, but it is IGNORED.
create or replace function public.assignment_save_quiz(
  p_assignment_id uuid, p_quiz_answers jsonb, p_quiz_score integer default null)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare
  v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz; v_content text;
  v_total int; v_answered int := 0; v_i int; v_val text; v_clean jsonb := '{}'::jsonb;
begin
  select a.org_id, s.auth_user_id, a.verified_at, a.competency_content
    into v_org_id, v_staff_auth, v_verified_at, v_content
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;

  v_total := public.app_quiz_question_count(v_content);
  if v_total = 0 then raise exception 'This competency has no quiz'; end if;
  if p_quiz_answers is null or jsonb_typeof(p_quiz_answers) <> 'object'
     or pg_column_size(p_quiz_answers) > 500000 then
    raise exception 'Invalid quiz answers';
  end if;

  -- Only keep answers for real question numbers "1".."n"; count the non-blank ones.
  for v_i in 1..v_total loop
    v_val := p_quiz_answers ->> v_i::text;
    if v_val is not null and btrim(v_val) <> '' then
      v_clean := v_clean || jsonb_build_object(v_i::text, left(btrim(v_val), 5000));
      v_answered := v_answered + 1;
    end if;
  end loop;

  perform set_config('app.sca_rpc', '1', true);
  update public.staff_competency_assignments
  set quiz_answers = v_clean,
      quiz_completed_at = now(),
      quiz_score = round(v_answered * 100.0 / v_total)::int
  where id = p_assignment_id;
  perform set_config('app.sca_rpc', '', true);
end; $function$;

create or replace function public.assignment_mark_complete(p_assignment_id uuid)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare
  v_org_id uuid; v_staff_auth uuid; v_verified_at timestamptz;
  v_review timestamptz; v_quiz_at timestamptz; v_quiz_score int;
  v_ev_type text; v_ev_notes text; v_content text;
begin
  select a.org_id, s.auth_user_id, a.verified_at, a.review_acknowledged_at, a.quiz_completed_at,
         a.quiz_score, a.evidence_type, a.evidence_notes, a.competency_content
    into v_org_id, v_staff_auth, v_verified_at, v_review, v_quiz_at,
         v_quiz_score, v_ev_type, v_ev_notes, v_content
  from public.staff_competency_assignments a
  left join public.staff_members s on s.id = a.staff_id
  where a.id = p_assignment_id;
  if v_org_id is null then raise exception 'Assignment not found'; end if;
  if v_verified_at is not null then raise exception 'Assignment is verified (locked)'; end if;
  if auth.uid() is null
     or not (coalesce(auth.uid() = v_staff_auth, false) or public.is_org_manager(v_org_id)) then
    raise exception 'Not allowed';
  end if;

  -- Required steps are enforced here, not just in the UI. Managers may override.
  if not public.is_org_manager(v_org_id) then
    if v_review is null then
      raise exception 'Acknowledge the review before completing';
    end if;
    if public.app_quiz_question_count(v_content) > 0
       and (v_quiz_at is null or coalesce(v_quiz_score, 0) < 100) then
      raise exception 'Answer every quiz question before completing';
    end if;
    if nullif(btrim(coalesce(v_ev_type,'')), '') is null
       and nullif(btrim(coalesce(v_ev_notes,'')), '') is null then
      raise exception 'Add evidence before completing';
    end if;
  end if;

  perform set_config('app.sca_rpc', '1', true);
  update public.staff_competency_assignments
  set status = 'completed', completed_at = now()
  where id = p_assignment_id;
  perform set_config('app.sca_rpc', '', true);
end; $function$;

-- assignment_verify (managers only) is unchanged; managers pass the trigger below.

-- ---------- block direct edits by staff ----------------------------------------
create or replace function public.enforce_sca_staff_update() returns trigger
language plpgsql set search_path = public as $$
declare is_owner_row boolean;
begin
  if auth.uid() is null then return new; end if;                          -- service role / SQL editor
  if current_setting('app.sca_rpc', true) = '1' then return new; end if;  -- set by assignment_* after checks
  if public.is_org_manager(old.org_id) then return new; end if;           -- managers may edit freely

  is_owner_row := exists (
    select 1 from public.staff_members sm
    where sm.id = old.staff_id and sm.auth_user_id = auth.uid());
  if not is_owner_row then raise exception 'Not allowed'; end if;

  -- Staff may not change anything directly (updated_at aside); they use the assignment_* actions.
  if (to_jsonb(new) - 'updated_at') is distinct from (to_jsonb(old) - 'updated_at') then
    raise exception 'Use the assignment actions to update this assignment.';
  end if;
  return new;
end $$;

-- Make sure exactly one trigger uses it (it may not have been attached before).
do $$
declare t record;
begin
  for t in
    select tgname from pg_trigger
     where tgrelid = 'public.staff_competency_assignments'::regclass
       and tgfoid = 'public.enforce_sca_staff_update'::regproc and not tgisinternal
  loop
    execute format('drop trigger %I on public.staff_competency_assignments', t.tgname);
  end loop;
end $$;
create trigger enforce_sca_staff_update before update on public.staff_competency_assignments
  for each row execute function public.enforce_sca_staff_update();

-- grants (create or replace keeps existing ones; restate for clarity)
revoke all on function public.app_quiz_question_count(text) from public, anon;
grant execute on function public.app_quiz_question_count(text) to authenticated;

commit;

\c t5
\set A '00000000-0000-4000-8000-00000000000a'
\set B '00000000-0000-4000-8000-00000000000b'
\set M '00000000-0000-4000-8000-00000000000d'
\set X '00000000-0000-4000-8000-0000000000c1'
\set Y '00000000-0000-4000-8000-0000000000c2'
\set Z '00000000-0000-4000-8000-0000000000c3'

-- question counting
select test.val('count X (numbered+bullet, blanks ignored)=3', format($q$select public.app_quiz_question_count(competency_content)::text from staff_competency_assignments where id=%L$q$, :'X'), '3');
select test.val('count Y (no quiz)=0', format($q$select public.app_quiz_question_count(competency_content)::text from staff_competency_assignments where id=%L$q$, :'Y'), '0');
select test.val('count Z (not json)=0', format($q$select public.app_quiz_question_count(competency_content)::text from staff_competency_assignments where id=%L$q$, :'Z'), '0');

-- anonymous / wrong user
select test.run('anon cannot save quiz', null, 'anon', format($q$select public.assignment_save_quiz(%L,'{"1":"a"}'::jsonb,100)$q$, :'X'), 'permission denied');
select test.run('anon cannot ack even if granted-ish', null, 'authenticated', format($q$select public.assignment_ack_review(%L)$q$, :'X'), 'Not allowed');
select test.run('anon(no uid) cannot mark complete', null, 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Not allowed');
select test.run('other staff cannot save quiz', :'B', 'authenticated', format($q$select public.assignment_save_quiz(%L,'{"1":"a"}'::jsonb,100)$q$, :'X'), 'Not allowed');
select test.run('other staff cannot ack', :'B', 'authenticated', format($q$select public.assignment_ack_review(%L)$q$, :'X'), 'Not allowed');

-- completion rules for the assigned staff member (A)
select test.run('A: complete before review blocked', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Acknowledge the review');
select test.run('A: ack review', :'A', 'authenticated', format($q$select public.assignment_ack_review(%L)$q$, :'X'), null);
select test.run('A: complete without quiz blocked', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Answer every quiz question');
select test.run('A: partial quiz w/ forged score=100', :'A', 'authenticated', format($q$select public.assignment_save_quiz(%L,'{"1":"a","2":"   ","3":"c","9":"junk"}'::jsonb,100)$q$, :'X'), null);
select test.val('score recomputed server-side = 67', format($q$select quiz_score::text from staff_competency_assignments where id=%L$q$, :'X'), '67');
select test.val('only real answered keys stored', format($q$select (select string_agg(k,',' order by k) from jsonb_object_keys(quiz_answers) k) from staff_competency_assignments where id=%L$q$, :'X'), '1,3');
select test.run('A: complete with partial quiz blocked', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Answer every quiz question');
select test.run('A: full quiz', :'A', 'authenticated', format($q$select public.assignment_save_quiz(%L,'{"1":"a","2":"b","3":"c"}'::jsonb,0)$q$, :'X'), null);
select test.val('score = 100 (client sent 0)', format($q$select quiz_score::text from staff_competency_assignments where id=%L$q$, :'X'), '100');
select test.run('A: complete without evidence blocked', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Add evidence');
select test.run('A: blank evidence still blocked', :'A', 'authenticated', format($q$select public.assignment_save_evidence(%L,'  ','')$q$, :'X'), null);
select test.run('A: complete with blank evidence blocked', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), 'Add evidence');
select test.run('A: save evidence', :'A', 'authenticated', format($q$select public.assignment_save_evidence(%L,'Direct observation','Observed by RN')$q$, :'X'), null);
select test.run('A: complete succeeds', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'X'), null);
select test.val('status completed', format($q$select status from staff_competency_assignments where id=%L$q$, :'X'), 'completed');

-- direct table edits (REST path) by staff are blocked
select test.run('A: direct UPDATE quiz_score blocked', :'A', 'authenticated', format($q$update staff_competency_assignments set quiz_score=100 where id=%L$q$, :'Y'), 'Use the assignment actions');
select test.run('A: direct UPDATE status blocked', :'A', 'authenticated', format($q$update staff_competency_assignments set status='completed' where id=%L$q$, :'Y'), 'Use the assignment actions');
select test.run('A: direct UPDATE verified_at blocked', :'A', 'authenticated', format($q$update staff_competency_assignments set verified_at=now() where id=%L$q$, :'Y'), 'Use the assignment actions');
select test.run('B: direct UPDATE of A''s row blocked', :'B', 'authenticated', format($q$update staff_competency_assignments set notes='x' where id=%L$q$, :'Y'), 'Not allowed');

-- assignment with no quiz
select test.run('A: save quiz on no-quiz competency blocked', :'A', 'authenticated', format($q$select public.assignment_save_quiz(%L,'{"1":"a"}'::jsonb,100)$q$, :'Y'), 'no quiz');
select test.run('A: ack Y', :'A', 'authenticated', format($q$select public.assignment_ack_review(%L)$q$, :'Y'), null);
select test.run('A: evidence Y', :'A', 'authenticated', format($q$select public.assignment_save_evidence(%L,'x',null)$q$, :'Y'), null);
select test.run('A: complete Y (no quiz needed)', :'A', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'Y'), null);

-- manager
select test.run('M: direct edit allowed (status modal)', :'M', 'authenticated', format($q$update staff_competency_assignments set status='in_progress', due_date='2030-01-01' where id=%L$q$, :'Z'), null);
select test.run('M: complete on behalf w/o steps', :'M', 'authenticated', format($q$select public.assignment_mark_complete(%L)$q$, :'Z'), null);
select test.run('M: verify', :'M', 'authenticated', format($q$select public.assignment_verify(%L)$q$, :'Z'), null);
select test.run('A: cannot ack verified (locked)', :'A', 'authenticated', format($q$select public.assignment_ack_review(%L)$q$, :'Z'), 'locked');

-- service role / SQL editor (no uid) not blocked by the trigger
select test.run('service role update allowed', null, 'pgtest', format($q$update staff_competency_assignments set notes='svc' where id=%L$q$, :'Y'), null);

-- function privileges
select test.val('anon cannot execute save_quiz', $q$select has_function_privilege('anon','public.assignment_save_quiz(uuid,jsonb,integer)','execute')::text$q$, 'false');
select test.val('anon cannot execute mark_assignment_complete', $q$select has_function_privilege('anon','public.mark_assignment_complete(uuid)','execute')::text$q$, 'false');
select test.val('authenticated cannot execute verify_assignment', $q$select has_function_privilege('authenticated','public.verify_assignment(uuid)','execute')::text$q$, 'false');
select test.val('authenticated can execute save_quiz', $q$select has_function_privilege('authenticated','public.assignment_save_quiz(uuid,jsonb,integer)','execute')::text$q$, 'true');

\echo ===== RESULTS =====
select case when ok then 'PASS' else 'FAIL' end as r, name, case when ok then '' else detail end as detail from test.results order by ctid;
select count(*) filter (where ok) as passed, count(*) filter (where not ok) as failed from test.results;

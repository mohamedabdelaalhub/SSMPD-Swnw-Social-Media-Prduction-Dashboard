-- Rule 9 live check for 20261206400000 «رجع بدري من الإجازة». One transaction, ends in ROLLBACK, writes nothing.
-- Before the migration is live:
--   sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261206400000_hr_leave_early_return.sql > /tmp/lr_body.sql
--   psql -v ON_ERROR_STOP=1 -v body=/tmp/lr_body.sql -f tests/hr-leave-return-live-rollback.sql
-- After it is live: -v body=/dev/null.
-- Actors are throw-away logins created in the transaction (see below); two temporary approved leaves are created on the first
-- active non-doctor employee. Everything is rolled back.
-- Prints the checks (all t).
begin;
\i :body
-- Actors: three throw-away logins created inside this rolled-back transaction (live has no plain HR login without a privileged
-- extra role; same pattern as tests/instinct-assistant-live-rollback.sql / masa-archive-money-scope): HR 1 and HR 2 = role
-- 'reception' + has_hr_access, a plain reception login without HR access. The owner is the real super admin.
do $a$
declare u uuid; k text;
begin
  if not exists (select 1 from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and user_id is not null) then raise exception 'حساب المالك مالوش user_id'; end if;
  if not exists (select 1 from clinic_people.people where status = 'active' and kind <> 'doctor') then raise exception 'مفيش موظف نشط للاختبار'; end if;
  -- act as the owner while creating the throw-away logins (any guard on admins sees a super admin)
  perform set_config('request.jwt.claims', json_build_object('sub', (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), 'role', 'authenticated')::text, true);
  foreach k in array array['hr1', 'hr2', 'rec'] loop
    u := case k when 'hr1' then '7e000000-0000-4000-8000-0000000000a1' when 'hr2' then '7e000000-0000-4000-8000-0000000000a2' else '7e000000-0000-4000-8000-0000000000a3' end;
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'lr-' || k || '-dryrun@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active, has_hr_access)
      values (u, u, 'lr-' || k || '-dryrun@invalid.test', 'تجربة رجع بدري ' || k || ' (rollback)', 'reception', true, k <> 'rec');
  end loop;
end $a$;
\set hr1_user 7e000000-0000-4000-8000-0000000000a1
\set hr1_id 7e000000-0000-4000-8000-0000000000a1
\set hr2_user 7e000000-0000-4000-8000-0000000000a2
\set rec_user 7e000000-0000-4000-8000-0000000000a3
select a.user_id as owner_user from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' \gset
select p.id as person from clinic_people.people p where p.status = 'active' and p.kind <> 'doctor' order by p.code limit 1 \gset
create temp table lx(k text primary key, ok boolean, v text) on commit drop;
grant all on lx to authenticated;
-- two temporary approved leaves (the leave rules trigger needs a reason for a back-dated one)
insert into clinic_people.requests(id, person_id, kind, from_date, to_date, units, note, status, created_by, reviewed_by, leave_type, notice_reason)
values ('7e000000-0000-4000-8000-000000000001', :'person', 'leave', date '2027-02-01', date '2027-02-10', 10, 'اختبار — بيترجع', 'approved', :'hr1_id', :'hr1_id', 'annual', 'اختبار'),
       ('7e000000-0000-4000-8000-000000000002', :'person', 'leave', date '2027-03-01', date '2027-03-06', 6, 'اختبار — بيترجع', 'approved', :'hr1_id', :'hr1_id', 'annual', 'اختبار');

-- reception: refused
select set_config('request.jwt.claims', json_build_object('sub', :'rec_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ begin perform public.hr_leave_return('list', '{}'); insert into lx values ('reception_refused', false, 'not refused');
exception when others then insert into lx values ('reception_refused', sqlerrm like '%للموارد البشرية%', sqlerrm); end $$;
reset role;

-- HR 1: list + request (pending); cannot approve own
select set_config('request.jwt.claims', json_build_object('sub', :'hr1_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare l jsonb := public.hr_leave_return('list', '{}'); r jsonb; begin
  insert into lx values ('hr1_list', (l->>'can_manage')::boolean and exists (select 1 from jsonb_array_elements(l->'leaves') x where x->>'id' = '7e000000-0000-4000-8000-000000000001'), left(l::text, 120));
  r := public.hr_leave_return('request', '{"id":"7e000000-0000-4000-8000-000000000001","return_date":"2027-02-06","reason":"اختبار رجع بدري"}');
  insert into lx values ('hr1_request_pending', r->>'status' = 'pending' and (r->>'units_back')::numeric = 5, r::text);
  begin perform public.hr_leave_return('review', '{"id":"7e000000-0000-4000-8000-000000000001","decision":"approved"}'); insert into lx values ('hr1_no_self_approve', false, 'approved own');
  exception when others then insert into lx values ('hr1_no_self_approve', sqlerrm like '%حد تاني%', sqlerrm); end;
end $$;
reset role;
insert into lx select 'unchanged_while_pending', to_date = date '2027-02-10' and units = 10 and return_status = 'pending', to_date::text from clinic_people.requests where id = '7e000000-0000-4000-8000-000000000001';

-- HR 2 approves → cut
select set_config('request.jwt.claims', json_build_object('sub', :'hr2_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare r jsonb := public.hr_leave_return('review', '{"id":"7e000000-0000-4000-8000-000000000001","decision":"approved","note":"اختبار"}'); begin
  insert into lx values ('hr2_approve', r->>'status' = 'approved' and r->>'to_date' = '2027-02-05', r::text); end $$;
reset role;
insert into lx select 'cut', to_date = date '2027-02-05' and units = 5 and original_to_date = date '2027-02-10' and original_units = 10, to_date || ' ' || units from clinic_people.requests where id = '7e000000-0000-4000-8000-000000000001';
insert into lx select 'audited', exists (select 1 from clinic_people.audit where action = 'leave_return' and record_id = '7e000000-0000-4000-8000-000000000001'), '';

-- owner (super admin): applied at once
select set_config('request.jwt.claims', json_build_object('sub', :'owner_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare r jsonb := public.hr_leave_return('request', '{"id":"7e000000-0000-4000-8000-000000000002","return_date":"2027-03-04","reason":"اختبار سوبر أدمن"}'); begin
  insert into lx values ('owner_direct', r->>'status' = 'approved' and r->>'to_date' = '2027-03-03' and (r->>'units')::numeric = 3, r::text); end $$;
reset role;

select 'result' as part, k, ok, left(v, 200) as v from lx order by k;
select 'all_ok' as part, bool_and(ok), count(*) from lx;
rollback;

-- Rule 9 live check for 20261205130000 «الخروج بدري». One transaction, ends in ROLLBACK, writes nothing.
-- Before the migration is live:
--   sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261205130000_hr_early_leave.sql > /tmp/el_body.sql
--   psql -v ON_ERROR_STOP=1 -v body=/tmp/el_body.sql -f tests/hr-early-leave-live-rollback.sql
-- After it is live: -v body=/dev/null.
-- Actors (picked automatically, no names printed):
--   OWNER = an active login in public.report_target_approvers;
--   HR    = another active login with HR access (has_hr_access / super_admin / general_manager) that is NOT an approver;
--   NURSE = an active login with role nursing linked to an HR file.
-- Fixture (inside this transaction only): one HR file «اختبار خروج بدري» with a weekly shift on an existing template, a fingerprint
-- mapping on device 'ELTEST', punches yesterday (in at the shift start, out 83 minutes before its end), an approved employment
-- contract (6000) + pay rule (late_minute 2, grace 15) for December 2026 and approved attendance rows:
--   12-07 out 20 min early → 5 · 12-08 10 early → 0 · 12-09 83 early + approved permission → 0 · 12-10 83 early → 68.
-- Expected: early_leave_minutes 73, early_leave_deduction 146, salary_deduction + 146, pre_tax_net − 146.
-- Paste every 'part' row back; every 'ok' must be t.
begin;
\i :body

select (select a.id from public.admins a join public.report_target_approvers t on t.admin_id = a.id where a.active and a.user_id is not null order by a.id limit 1) owner_admin \gset
select user_id owner_user from public.admins where id = :'owner_admin' \gset
select (select a.id from public.admins a where a.active and a.user_id is not null and a.id <> :'owner_admin'
          and (a.has_hr_access or a.role in ('super_admin', 'general_manager'))
          and not exists (select 1 from public.report_target_approvers t where t.admin_id = a.id) order by a.has_hr_access desc, a.id limit 1) hr_admin \gset
select user_id hr_user from public.admins where id = :'hr_admin' \gset
select (select a.id from public.admins a join clinic_people.people p on p.admin_id = a.id and p.status <> 'ended'
         where a.active and a.user_id is not null and a.role = 'nursing' order by a.id limit 1) nurse_admin \gset
select user_id nurse_user from public.admins where id = :'nurse_admin' \gset
select (select t.id from clinic_people.shift_templates t where t.active and t.end_time > t.start_time + interval '2 hours' order by t.start_time, t.id limit 1) tpl \gset
select ((now() at time zone 'Africa/Cairo')::date - 1)::text d \gset
select 'actors' part, json_build_object('owner', :'owner_admin' <> '', 'hr', :'hr_admin' <> '', 'nurse', :'nurse_admin' <> '', 'template', :'tpl' <> '', 'd', :'d',
  'd_closed', clinic_people.center_closed_on(:'d'::date))::text;

create temp table mx(k text primary key, ok boolean, v text) on commit drop;
grant all on mx to authenticated;

-- fixture (as postgres)
insert into clinic_people.people(full_name, created_by, kind, status, finance_subject) values ('اختبار خروج بدري', :'owner_admin', 'employee', 'active', 'ELTEST-EMP') returning id fx \gset
insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from, created_by) select :'fx', k, :'tpl', :'d'::date - 7, :'owner_admin' from generate_series(0, 6) k;
insert into clinic_people.device_user_map(device_id, device_user_id, person_id) values ('ELTEST', 999901, :'fx');
insert into clinic_people.device_punches(device_id, device_user_id, ts, punch)
select 'ELTEST', 999901, (:'d'::date + t.start_time) at time zone 'Africa/Cairo', 0 from clinic_people.shift_templates t where t.id = :'tpl'
union all select 'ELTEST', 999901, (:'d'::date + t.end_time) at time zone 'Africa/Cairo' - interval '83 minutes', 1 from clinic_people.shift_templates t where t.id = :'tpl';
update clinic_people.early_leave_settings set start_day = :'d'::date;
select set_config('el.fx', :'fx', true), set_config('el.d', :'d', true);

-- 1. owner: list shows the fixture (83 early → 68), settings change is logged
select set_config('request.jwt.claims', json_build_object('sub', :'owner_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare L jsonb; r jsonb; s jsonb; begin
  L := public.hr_early_leave('list', jsonb_build_object('from', current_setting('el.d'), 'to', current_setting('el.d')));
  select x into r from jsonb_array_elements(L->'rows') x where x->>'person_id' = current_setting('el.fx');
  insert into mx values ('owner_list', r is not null and (r->>'early_min')::int = 83 and (r->>'deduct_min')::int = 68 and not (r->>'permitted')::boolean, coalesce(r::text, 'missing'));
  insert into mx values ('owner_can_settings', (L->>'can_settings')::boolean, L->>'can_settings');
  s := public.hr_early_leave('settings_set', '{"grace_min": 20}');
  insert into mx values ('owner_settings_set', (s->>'grace_min')::int = 20, s::text);
  s := public.hr_early_leave('settings_set', '{"grace_min": 15}');
  insert into mx values ('owner_notice', exists (select 1 from jsonb_array_elements(public.personal_home_inbox()->'notices') n where n->>'type' = 'hr_early'), 'bell');
end $$;
reset role;
insert into mx select 'settings_logged', count(*) = 2, count(*)::text from clinic_people.early_leave_settings_log;

-- 2. HR: list + «اطّلعت»; settings refused
select set_config('request.jwt.claims', json_build_object('sub', :'hr_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare L jsonb; begin
  perform public.hr_early_leave('ack', jsonb_build_object('person_id', current_setting('el.fx'), 'day', current_setting('el.d')));
  L := public.hr_early_leave('list', jsonb_build_object('from', current_setting('el.d'), 'to', current_setting('el.d')));
  insert into mx values ('hr_ack', exists (select 1 from jsonb_array_elements(L->'rows') x where x->>'person_id' = current_setting('el.fx') and (x->>'acked')::boolean), 'ack');
  begin perform public.hr_early_leave('settings_set', '{"grace_min": 5}'); insert into mx values ('hr_settings_refused', false, 'accepted');
  exception when others then insert into mx values ('hr_settings_refused', true, sqlerrm); end;
end $$;
reset role;

-- 3. nurse: list refused, own card readable
select set_config('request.jwt.claims', json_build_object('sub', :'nurse_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare M jsonb; begin
  begin perform public.hr_early_leave('list', '{}'); insert into mx values ('nurse_list_refused', false, 'accepted');
  exception when others then insert into mx values ('nurse_list_refused', true, sqlerrm); end;
  M := public.hr_early_leave('mine', '{}');
  insert into mx values ('nurse_mine', jsonb_typeof(M->'rows') = 'array' and (M->>'grace')::int = 15, M::text);
  perform public.personal_home_inbox();
  insert into mx values ('nurse_inbox_ok', true, 'inbox loads');
end $$;
reset role;

-- 4. payroll before / after on the December fixture (start_day back to 2026-12-06)
update clinic_people.early_leave_settings set start_day = date '2026-12-06';
insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by, review_note)
values ('employment', 'ELTEST-EMP', 'ELTEST-CONTRACT', 6000, '{"from":"2026-01-01","to":"2026-12-31","employee_name":"اختبار خروج بدري"}', :'owner_admin', gen_random_uuid(), 'approved', :'hr_admin', 'اختبار');
insert into clinic_people.pay_rules(person_id, valid_from, valid_to, late_grace, late_minute, absence_day, overtime_hour, note, status, created_by, reviewed_by)
values (:'fx', '2026-12-01', '2026-12-31', 15, 2, 200, 50, 'اختبار خروج بدري', 'approved', :'owner_admin', :'hr_admin');
delete from clinic_people.attendance where person_id = :'fx';
insert into clinic_people.attendance(person_id, day, scheduled_start, scheduled_end, actual_start, actual_end, note, status, created_by, reviewed_by)
select :'fx', x.d, (x.d + time '09:00') at time zone 'Africa/Cairo', (x.d + time '17:00') at time zone 'Africa/Cairo', (x.d + time '09:00') at time zone 'Africa/Cairo',
       (x.d + x.out_t) at time zone 'Africa/Cairo', 'اختبار', 'approved', :'owner_admin', :'hr_admin'
  from (values (date '2026-12-03', time '16:00'), (date '2026-12-07', time '16:40'), (date '2026-12-08', time '16:50'), (date '2026-12-09', time '15:37'),
               (date '2026-12-10', time '15:37'), (date '2026-12-12', time '17:00')) x(d, out_t);
insert into clinic_people.requests(person_id, kind, from_date, to_date, units, note, status, created_by, reviewed_by)
values (:'fx', 'permission', '2026-12-09', '2026-12-09', 1.4, 'إذن اختبار', 'approved', :'owner_admin', :'hr_admin');
select set_config('request.jwt.claims', json_build_object('sub', :'hr_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ begin insert into mx values ('payroll_after_raw', true, public.hr_payroll_calculate(current_setting('el.fx')::uuid, date '2026-12-01')::text); end $$;
reset role;
do $$ declare b jsonb; a jsonb; begin
  select v::jsonb into a from mx where k = 'payroll_after_raw';
  b := clinic_people.payroll_before_early_leave(current_setting('el.fx')::uuid, date '2026-12-01');
  insert into mx values ('payroll_minutes', (a->>'early_leave_minutes')::int = 73, a->>'early_leave_minutes');
  insert into mx values ('payroll_amount', (a->>'early_leave_deduction')::numeric = 146, a->>'early_leave_deduction');
  insert into mx values ('payroll_deduction', (a->>'salary_deduction')::numeric = least((b->>'salary_deduction')::numeric + 146, (b->>'base')::numeric + (b->>'allowance')::numeric),
    'before ' || (b->>'salary_deduction') || ' → after ' || (a->>'salary_deduction'));
  insert into mx values ('payroll_net', (a->>'pre_tax_net')::numeric = (b->>'pre_tax_net')::numeric - ((a->>'salary_deduction')::numeric - (b->>'salary_deduction')::numeric),
    'before ' || (b->>'pre_tax_net') || ' → after ' || (a->>'pre_tax_net'));
end $$;
delete from mx where k = 'payroll_after_raw';

select 'result' part, k, ok, left(v, 300) v from mx order by k;
select 'all_ok' part, bool_and(ok) from mx;
rollback;

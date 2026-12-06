-- Rule 9 live check for 20261206600000 «حضور بالموبايل». One transaction, ends in ROLLBACK, writes nothing.
-- Before the migration is live:
--   sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261206600000_hr_phone_attendance.sql > /tmp/pa_body.sql
--   psql -v ON_ERROR_STOP=1 -v body=/tmp/pa_body.sql -f tests/hr-phone-attendance-live-rollback.sql
-- After it is live: -v body=/dev/null.
-- Actors: a throw-away HR login (role 'reception' + has_hr_access) and a throw-away plain reception login, created inside this
-- rolled-back transaction (pattern of tests/instinct-assistant-live-rollback.sql); the employee is the first active person who has
-- a fingerprint-device code and a signed-in login without a privileged extra role (docs/LIVE-TESTS.md). The request IP is set in
-- request.headers like the gateway does (cf-connecting-ip). Prints the checks (all t).
begin;
\i :body
do $a$
declare u uuid; k text;
begin
  if not exists (select 1 from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and user_id is not null) then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'), 'role', 'authenticated')::text, true);
  foreach k in array array['hr', 'rec'] loop
    u := case k when 'hr' then '7f000000-0000-4000-8000-0000000000a1' else '7f000000-0000-4000-8000-0000000000a2' end;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pa-' || k || '-dryrun@invalid.test', now(), now());
    insert into public.admins(id, user_id, email, name, role, active, has_hr_access)
      values (u, u, 'pa-' || k || '-dryrun@invalid.test', 'تجربة حضور بالموبايل ' || k || ' (rollback)', 'reception', true, k = 'hr');
  end loop;
  if not exists (select 1 from clinic_people.people xr_p join public.admins xr_a on xr_a.id = xr_p.admin_id
                  where xr_p.status = 'active' and xr_a.active and xr_a.user_id is not null
                    and exists (select 1 from clinic_people.device_user_map m where m.person_id = xr_p.id)
                    and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                                     and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))) then
    raise exception 'مفيش موظف مربوط بكود جهاز البصمة وله حساب للتجربة'; end if;
end $a$;
\set hr_user 7f000000-0000-4000-8000-0000000000a1
\set rec_user 7f000000-0000-4000-8000-0000000000a2
select xr_p.id as emp_person, xr_a.user_id as emp_user from clinic_people.people xr_p join public.admins xr_a on xr_a.id = xr_p.admin_id
 where xr_p.status = 'active' and xr_a.active and xr_a.user_id is not null
   and exists (select 1 from clinic_people.device_user_map m where m.person_id = xr_p.id)
   and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                    and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
 order by xr_p.code limit 1 \gset
create temp table px(k text primary key, ok boolean, v text) on commit drop;
grant all on px to authenticated;
create temp table pn on commit drop as select count(*) n from clinic_people.device_punches;
grant all on pn to authenticated;

-- HR (from «the center»: 203.0.113.7)
select set_config('request.jwt.claims', json_build_object('sub', :'hr_user', 'role', 'authenticated')::text, true),
       set_config('request.headers', '{"cf-connecting-ip":"203.0.113.7","x-forwarded-for":"203.0.113.7, 172.16.0.1"}', true);
set local role authenticated;
do $$ declare r jsonb; begin
  r := public.hr_phone_attendance('whoami');
  insert into px values ('hr_whoami_ip', r->>'ip' = '203.0.113.7', r::text);
  perform public.hr_phone_attendance('settings_set', '{"lat":29.9792,"lng":31.1342}');
  perform public.hr_phone_attendance('network_add', '{"label":"تجربة شبكة المركز"}');
  insert into px values ('hr_admin', (public.hr_phone_attendance('admin')->>'my_network_ok')::boolean, 'admin');
end $$;
reset role;
select set_config('pa.person', :'emp_person', false);
set local role authenticated;
do $$ begin perform public.hr_phone_attendance('set_person', jsonb_build_object('person_id', current_setting('pa.person'), 'enabled', true));
  insert into px values ('hr_reason_required', false, 'no reason accepted');
exception when others then insert into px values ('hr_reason_required', sqlerrm like '%السبب%', sqlerrm); end $$;
do $$ begin perform public.hr_phone_attendance('set_person', jsonb_build_object('person_id', current_setting('pa.person'), 'enabled', true, 'reason', 'اختبار — الجهاز مش بيقرا البصمة'));
  insert into px values ('hr_switch_on', true, ''); end $$;
reset role;

-- the employee: off the center network → refused (logged, no punch); far → refused; OK → punch; other phone → refused
select set_config('request.jwt.claims', json_build_object('sub', :'emp_user', 'role', 'authenticated')::text, true),
       set_config('request.headers', '{"cf-connecting-ip":"198.51.100.9"}', true);
set local role authenticated;
do $$ declare r jsonb := public.hr_phone_attendance('punch', '{"kind":"in","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"dryrun-key-aaaaaaaaaaaa"}'); begin
  insert into px values ('emp_off_network_refused', not (r->>'ok')::boolean and r->>'reason' like '%واي فاي%', r::text); end $$;
reset role;
select set_config('request.headers', '{"cf-connecting-ip":"203.0.113.7"}', true);
set local role authenticated;
do $$ declare r jsonb; begin
  r := public.hr_phone_attendance('punch', '{"kind":"in","lat":29.99,"lng":31.1342,"accuracy":15,"device_key":"dryrun-key-aaaaaaaaaaaa"}');
  insert into px values ('emp_far_refused', not (r->>'ok')::boolean and r->>'reason' like '%على بعد%', r::text);
  r := public.hr_phone_attendance('punch', '{"kind":"in","lat":29.97935,"lng":31.1342,"accuracy":15,"device_key":"dryrun-key-aaaaaaaaaaaa"}');
  insert into px values ('emp_punch_ok', (r->>'ok')::boolean, r::text);
  r := public.hr_phone_attendance('status');
  insert into px values ('emp_status_today', jsonb_array_length(r->'today') = 1 and (r->>'bound')::boolean, r::text);
end $$;
reset role;
insert into px select 'punch_row_on_device_code', (select count(*) from clinic_people.device_punches) = (select n from pn) + 1, '';
update clinic_people.phone_att_log set at = at - interval '2 minutes';
set local role authenticated;
do $$ declare r jsonb := public.hr_phone_attendance('punch', '{"kind":"out","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"dryrun-key-bbbbbbbbbbbb"}'); begin
  insert into px values ('emp_other_phone_refused', not (r->>'ok')::boolean and r->>'reason' like '%الموبايل المربوط%', r::text); end $$;
reset role;

-- plain reception: no HR setup
select set_config('request.jwt.claims', json_build_object('sub', :'rec_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ begin perform public.hr_phone_attendance('admin'); insert into px values ('reception_refused', false, 'not refused');
exception when others then insert into px values ('reception_refused', sqlerrm like '%للموارد البشرية%', sqlerrm); end $$;
reset role;

-- HR unbinds
select set_config('request.jwt.claims', json_build_object('sub', :'hr_user', 'role', 'authenticated')::text, true);
set local role authenticated;
do $$ declare r jsonb := public.hr_phone_attendance('unbind', jsonb_build_object('person_id', current_setting('pa.person'), 'reason', 'اختبار فك الربط')); begin
  insert into px values ('hr_unbind', not (r->>'bound')::boolean, r::text); end $$;
reset role;
insert into px select 'audited', (select count(*) >= 4 from clinic_people.audit where action like 'phone_att_%' and created_at >= now() - interval '1 minute'), '';
insert into px select 'log_rows', (select count(*) = 4 from clinic_people.phone_att_log), (select count(*)::text from clinic_people.phone_att_log);

select 'result' as part, k, ok, left(v, 200) as v from px order by k;
select 'all_ok' as part, bool_and(ok), count(*) from px;
rollback;

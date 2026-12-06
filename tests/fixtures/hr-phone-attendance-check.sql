create temp table res(k text, ok boolean, v text);
create function pg_temp.as_(u text, ip text) returns void language sql as $$ select set_config('t.me', u, false), set_config('request.headers', json_build_object('cf-connecting-ip', ip, 'x-forwarded-for', ip||', 10.0.0.1')::text, false) $$;
create function pg_temp.err(q text) returns text language plpgsql as $$ begin execute q; return null; exception when others then return sqlerrm; end $$;
-- HR sets up from the center
select pg_temp.as_('00000000-0000-0000-0000-0000000000a1','41.33.1.1');
insert into res select 'whoami_ip', public.hr_phone_attendance('whoami')->>'ip' = '41.33.1.1', public.hr_phone_attendance('whoami')::text;
insert into res select 'bad_center_refused', pg_temp.err($$select public.hr_phone_attendance('settings_set','{"lat":0,"lng":0}')$$) like '%مكان المركز%', '';
select public.hr_phone_attendance('settings_set','{"lat":29.9792,"lng":31.1342}');
insert into res select 'network_add', (public.hr_phone_attendance('network_add','{"label":"المركز — الاستقبال"}')->>'id') is not null, '';
insert into res select 'network_dup_refused', pg_temp.err($$select public.hr_phone_attendance('network_add','{"label":"تاني"}')$$) like '%بالفعل%', '';
insert into res select 'set_needs_reason', pg_temp.err($$select public.hr_phone_attendance('set_person','{"person_id":"00000000-0000-0000-0000-00000000000e","enabled":true}')$$) like '%السبب%', '';
select public.hr_phone_attendance('set_person','{"person_id":"00000000-0000-0000-0000-00000000000e","enabled":true,"reason":"الجهاز مش بيقرا بصمتها"}');
insert into res select 'admin_list', (select bool_or((x->>'enabled')::boolean and (x->>'mapped')::boolean) from jsonb_array_elements(public.hr_phone_attendance('admin')->'people') x), '';
-- employee not HR cannot admin
select pg_temp.as_('00000000-0000-0000-0000-0000000000a2','41.33.1.1');
insert into res select 'emp_no_admin', pg_temp.err($$select public.hr_phone_attendance('admin')$$) like '%للموارد البشرية%', '';
insert into res select 'status', (public.hr_phone_attendance('status')->>'network_ok')::boolean and (public.hr_phone_attendance('status')->>'enabled')::boolean, public.hr_phone_attendance('status')::text;
-- refusals (logged, no punch)
select pg_temp.as_('00000000-0000-0000-0000-0000000000a2','156.1.1.1');
insert into res select 'off_network', not (r->>'ok')::boolean and r->>'reason' like '%واي فاي%', r::text from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
select pg_temp.as_('00000000-0000-0000-0000-0000000000a2','41.33.1.1');
insert into res select 'far_away', not (r->>'ok')::boolean and r->>'reason' like '%على بعد%', r::text from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.99,"lng":31.1342,"accuracy":15,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
insert into res select 'zero_accuracy', not (r->>'ok')::boolean and r->>'reason' like '%مش طبيعي%', '' from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.9792,"lng":31.1342,"accuracy":0,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
insert into res select 'inaccurate', not (r->>'ok')::boolean and r->>'reason' like '%مش دقيق%', '' from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.9792,"lng":31.1342,"accuracy":300,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
insert into res select 'no_punch_yet', (select count(*)=0 from clinic_people.device_punches), '';
-- OK: within 25 m on center network → punch on the person's device code, binds the phone
insert into res select 'punch_in_ok', (r->>'ok')::boolean and (r->>'bound_now')::boolean, r::text from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.97938,"lng":31.1342,"accuracy":15,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
insert into res select 'punch_row', (select count(*)=1 from clinic_people.device_punches where device_id='k14pro-205' and device_user_id=26 and punch=0), '';
insert into res select 'rate_limited', not (r->>'ok')::boolean and r->>'reason' like '%دقيقة%', '' from (select public.hr_phone_attendance('punch','{"kind":"out","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
update clinic_people.phone_att_log set at = at - interval '2 minutes';
insert into res select 'other_phone_refused', not (r->>'ok')::boolean and r->>'reason' like '%الموبايل المربوط%', '' from (select public.hr_phone_attendance('punch','{"kind":"out","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"bbbbbbbbbbbbbbbbbbbb"}') r) z;
insert into res select 'punch_out_ok', (r->>'ok')::boolean, '' from (select public.hr_phone_attendance('punch','{"kind":"out","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"aaaaaaaaaaaaaaaaaaaa"}') r) z;
insert into res select 'out_row', (select count(*)=1 from clinic_people.device_punches where punch=1), '';
-- employee not enabled / not mapped
select pg_temp.as_('00000000-0000-0000-0000-0000000000a3','41.33.1.1');
insert into res select 'not_enabled', not (r->>'ok')::boolean and r->>'reason' like '%مش متفعّل%', '' from (select public.hr_phone_attendance('punch','{"kind":"in","lat":29.9792,"lng":31.1342,"accuracy":15,"device_key":"cccccccccccccccccccc"}') r) z;
-- HR unbind
select pg_temp.as_('00000000-0000-0000-0000-0000000000a1','41.33.1.1');
insert into res select 'unbind', (public.hr_phone_attendance('unbind','{"person_id":"00000000-0000-0000-0000-00000000000e","reason":"غيّرت موبايلها"}')->>'bound')::boolean = false, '';
insert into res select 'log_count', (select count(*) = 9 from clinic_people.phone_att_log), (select count(*)::text from clinic_people.phone_att_log);
insert into res select 'audited', (select count(*) >= 4 from clinic_people.audit), (select string_agg(action, ',') from clinic_people.audit);
select k, ok, left(v,120) from res order by k;
select bool_and(ok), count(*) from res;

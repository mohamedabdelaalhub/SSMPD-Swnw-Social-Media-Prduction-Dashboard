-- LIVE dry-run of 20270104221000_refund_report_close: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 10 rows, all ok.
-- a report «الفلوس هترجع» is closed only when the money left the credit
-- The body and the way back are the files themselves, word for word.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table t_who(k text primary key, id uuid, u uuid) on commit drop;
create temp table t_v(k text primary key, v text) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.put(p_k text, p_v text) returns text language sql as $f$ insert into t_v values (p_k, p_v) on conflict (k) do update set v = excluded.v returning v $f$;
create function pg_temp.val(p_k text) returns text language sql stable as $f$ select v from t_v where k = p_k $f$;
create function pg_temp.act(p_k text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from t_who where k = p_k $f$;
-- runs one statement as that person: its value, or «no: » and the server's message
create function pg_temp.try(p_k text, p_sql text) returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act(p_k); execute p_sql into r; return coalesce(r, '-'); exception when others then return 'no: ' || sqlerrm; end $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices', 'clinic_people', 'clinic_inventory') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || case x.k when 'owner' then 'مالك' when 'gm' then 'مدير عام' when 'fm' then 'مدير مالي' when 'acc' then 'محاسب' when 'desk' then 'استقبال أول' else 'استقبال ثان' end, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
create temp table t_keep_s on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
create temp table t_keep_l on commit drop as select count(*) n, coalesce(sum(l.debit), 0) d, coalesce(sum(l.credit), 0) c, coalesce(max(e.event_no), 0) e from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id;
do $s$ declare w uuid; p uuid; d uuid; s uuid; a uuid; who uuid := (select id from t_who where k = 'desk'); e uuid; begin
  select id into w from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'ZZ-CF', 'مريض تجربة استرداد', '', who) returning id into p;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (w, 'طبيب تجربة استرداد', 'قسم', 'فرع') returning id into d;
  insert into clinic_reception.services(workspace_id, code, name, department, minutes, price) values (w, 'ZZ-CF', 'خدمة تجربة', 'قسم', 10, 1000) returning id into s;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (w, p, d, s, now(), now() + interval '10 min', 'completed', who) returning id into a;
  insert into clinic_reception.error_reports(workspace_id, appointment_id, kind, description, reported_by, status, settle, impact, handled_at, decided_at)
    values (w, a, 'service', 'تجربة cf بلاغ', who, 'refund_due', 'refund', '{"credit":1000}', now() - interval '2 hours', now() - interval '1 hour') returning id into e;
  perform pg_temp.act('fm');
  perform clinic_reception.post(w, 'cf_trial', gen_random_uuid(), 'تجربة', '4110', '2150', 1000, jsonb_build_object('patient_id', p));
  perform pg_temp.put('w', w::text), pg_temp.put('p', p::text), pg_temp.put('e', e::text);
end $s$;
create function pg_temp.cl(p_more jsonb default '{}') returns text language sql as $f$ select pg_temp.try('fm', format('select public.clinic_finance_corrections(''close'', %L::jsonb, null)->>''status''', jsonb_build_object('id', pg_temp.val('e'), 'workspace_id', pg_temp.val('w'), 'note', 'تمام') || p_more)) $f$;
create function pg_temp.again() returns void language sql as $f$ update clinic_reception.error_reports set status = 'refund_due', closed_at = null, closed_by = null where id = pg_temp.val('e')::uuid $f$;
select pg_temp.say(1, 'before: closed with a note while 1,000 is still the patient''s credit', x = 'done', x) from pg_temp.cl() x; select pg_temp.again();
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a report waiting for a refund closes with a note
create function clinic_finance.refund_report_checked_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.refund_report_checked_on() from public, anon, authenticated;
-- what a «refund due» report still has to give back: its amount, when the patient's credit still covers it and nothing of that size left the credit since the approval; else 0
create function clinic_reception.report_credit_left(p_report uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select x.owed from (
    select (e.impact->>'credit')::numeric owed, -clinic_reception.balance(e.workspace_id, '2150', 'patient_id', a.patient_id::text) credit,
           (select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
             where j.workspace_id = e.workspace_id and l.account = '2150' and j.dimensions->>'patient_id' = a.patient_id::text and j.created_at > coalesce(e.decided_at, e.handled_at)) gone
      from clinic_reception.error_reports e join clinic_reception.appointments a on a.id = e.appointment_id
     where e.id = p_report and e.status = 'refund_due') x where x.owed > 0 and x.credit >= x.owed and x.gone < x.owed), 0) $$;
revoke all on function clinic_reception.report_credit_left(uuid) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array['9c61e2bdacd986e9a7994d98a0154277'], array['35764fbc18c199c13da3e18d4762c51d'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$,
     $q$    if clinic_finance.refund_report_checked_on() and e.status = 'refund_due' and not coalesce((p->>'keep_credit')::boolean, false) and clinic_reception.report_credit_left(e.id) > 0 then
      raise exception 'الفلوس لسه ما اترجعتش: % جنيه لسه رصيد للمريض. رجّعها من الاستقبال الأول، أو علّم إن المريض سايبها رصيد', trim_scale(clinic_reception.report_credit_left(e.id)) using hint = 'still_credit'; end if;
    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$'step', case when e.status = 'open' then 'no_fix' else 'refunded' end,$q$,
     $q$'step', case when e.status = 'open' then 'no_fix' when coalesce((p->>'keep_credit')::boolean, false) then 'kept_credit' else 'refunded' end,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(6, 'the setting is off: closed with a note, as today', x = 'done', x) from pg_temp.cl() x; select pg_temp.again();
create or replace function clinic_finance.refund_report_checked_on() returns boolean language sql stable set search_path = pg_catalog as $$ select true $$;
select pg_temp.say(2, 'after: refused, with the amount', x like 'no: الفلوس لسه ما اترجعتش: 1000%', x) from pg_temp.cl() x;
select pg_temp.put('x', pg_temp.cl('{"keep_credit":true}'));
select pg_temp.say(3, 'the patient leaves it as credit: closed, and the history says so', pg_temp.val('x') = 'done' and history->-1->>'step' = 'kept_credit', history->-1->>'step') from clinic_reception.error_reports where id = pg_temp.val('e')::uuid;
select pg_temp.again();
do $r$ begin perform pg_temp.act('fm'); perform clinic_reception.post(pg_temp.val('w')::uuid, 'cf_trial', gen_random_uuid(), 'دفعة تانية', '4110', '2150', 5000, jsonb_build_object('patient_id', pg_temp.val('p')));
  perform clinic_reception.post(pg_temp.val('w')::uuid, 'cf_trial', gen_random_uuid(), 'رد', '2150', '4110', 1000, jsonb_build_object('patient_id', pg_temp.val('p'))); end $r$;
select pg_temp.put('x', pg_temp.cl());
select pg_temp.say(4, 'after the 1,000 went back it closes, even when the patient has another 5,000 of credit', pg_temp.val('x') = 'done' and history->-1->>'step' = 'refunded', pg_temp.val('x')) from clinic_reception.error_reports where id = pg_temp.val('e')::uuid;
update clinic_reception.error_reports set status = 'open', closed_at = null, closed_by = null where id = pg_temp.val('e')::uuid;
select pg_temp.say(5, '«مفيش غلطة» on an open report is as before', x = 'no_fix', x) from pg_temp.cl() x;
create or replace function clinic_finance.refund_report_checked_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.refund_report_checked_on', 'clinic_reception.corrections_before_case_doctor', 'clinic_reception.report_credit_left']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array['35764fbc18c199c13da3e18d4762c51d'], array['9c61e2bdacd986e9a7994d98a0154277'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$'step', case when e.status = 'open' then 'no_fix' when coalesce((p->>'keep_credit')::boolean, false) then 'kept_credit' else 'refunded' end,$q$,
     $q$'step', case when e.status = 'open' then 'no_fix' else 'refunded' end,$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$    if clinic_finance.refund_report_checked_on() and e.status = 'refund_due' and not coalesce((p->>'keep_credit')::boolean, false) and clinic_reception.report_credit_left(e.id) > 0 then
      raise exception 'الفلوس لسه ما اترجعتش: % جنيه لسه رصيد للمريض. رجّعها من الاستقبال الأول، أو علّم إن المريض سايبها رصيد', trim_scale(clinic_reception.report_credit_left(e.id)) using hint = 'still_credit'; end if;
    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$,
     $q$    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.report_credit_left(uuid);
drop function clinic_finance.refund_report_checked_on();
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;

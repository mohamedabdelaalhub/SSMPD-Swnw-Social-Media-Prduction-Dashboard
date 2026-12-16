-- Live dry-run of 20261215560000_correction_service_swap («تبديل الخدمة» from «بلاغات الغلطات») — ONE transaction ending in ROLLBACK
-- (nothing kept, nothing posted, nothing sent). Requires 20261214140000 + 20261215540000 + 20261215550000 on the server. Fixture inside
-- the transaction only: a THROWAWAY patient + a finished visit (2 days old) with one executed service (price 0) + its invoice + an
-- «خدمة غلط» report; another live service is the correct one (catalog read only). Real roles (docs/LIVE-TESTS.md snippet): a plain
-- RECEPTION member cannot prepare; an ACCOUNTANT runs impact (the REAL service_void impact of the old line) and prepare. The approval is
-- the existing #1441 chain (proven by tests/service-swap-live-rollback.sql), not repeated. Output: one table + «999 all checks» + timings.
begin;
set local statement_timeout = '120s';
create temp table la_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table la_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.la_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = u), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id from public.admins where id = u)::text, true); end $f$;
create function pg_temp.la_corr(a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_finance_corrections(a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.sw_rx(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_service_swap(ws, a, p);
  perform set_config('role', 'postgres', true); return coalesce(r, '[]'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ra uuid; ac uuid; prov uuid; s1 uuid; s2 uuid; pt uuid; ap uuid; vi uuid; od uuid; inv uuid; rep uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id into ra from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'collect' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.id into ac from public.admins a where a.active and a.user_id is not null and a.role = 'accountant'
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by a.created_at limit 1;
  select o.provider_id, o.service_id into prov, s1 from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id and s.active
   where o.workspace_id = ws and o.status = 'completed' and o.provider_id is not null and o.entitlement_id is null order by o.created_at desc limit 1;
  select s.id into s2 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.id <> s1 order by s.name limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '2 days', now() - interval '2 days' + interval '20 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '2 days', now() - interval '2 days' + interval '1 hour') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, s1, prov, 0, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (ws, pt, vi, od, 'service', 1, 'تجربة — تتلغي') returning id into inv;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by)
      values (ws, ap, vi, 'service', 'تجربة — الخدمة اتسجلت غلط', ra) returning id into rep;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 150); end;
  insert into la_res(chk, ok, detail) values ('00 fixture (throwaway patient / finished visit / invoice / report; reception + accountant)',
    err is null and rep is not null and ra is not null and ac is not null and s2 is not null,
    coalesce(err, 'rx ' || left(coalesce(ra::text, '-'), 8) || ' ac ' || left(coalesce(ac::text, '-'), 8) || ' ac-collect ' ||
      exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = ac and 'collect' = any(m.capabilities))));
  if rep is null or ra is null or ac is null or s2 is null then return; end if;
  insert into la_ctx values ('ra', ra), ('ac', ac), ('inv', inv), ('rep', rep), ('s1', s1), ('s2', s2), ('od', od);
  insert into la_res(chk, ok, detail) values ('01 before: no swap correction yet', to_regprocedure('clinic_reception.corrections_before_swap(text,jsonb,uuid)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_service_swap(uuid,text,jsonb)') is null then raise exception 'طبّق «تبديل الخدمة» (20261214140000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_late_add(text,jsonb,uuid)') is null then raise exception 'طبّق «خدمة اتاخدت ونُسيت» (20261215540000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_swap(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.correction_swap_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.correction_swap_saved_defs enable row level security;
revoke all on clinic_reception.correction_swap_saved_defs from public, anon, authenticated;

do $$ declare d text; c text; begin
  select conname, pg_get_constraintdef(oid) into c, d from pg_constraint where conrelid = 'clinic_reception.error_reports'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%correction_kind%';
  if c is null or position('''late_add''::text' in d) = 0 then raise exception 'error_reports correction_kind check غير متوقع'; end if;
  insert into clinic_reception.correction_swap_saved_defs values ('constraint:' || c, d);
  execute format('alter table clinic_reception.error_reports drop constraint %I', c);
  execute format('alter table clinic_reception.error_reports add constraint %I ', c) || replace(d, '''late_add''::text', '''late_add''::text, ''service_swap''::text');
end $$;

alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_swap;
alter function public.corrections_before_swap(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_swap(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_service_swap wrapper
declare p jsonb := coalesce(p_payload, '{}'); e clinic_reception.error_reports%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype;
        s clinic_reception.services%rowtype; v clinic_reception.visits%rowtype; vo jsonb; r jsonb; why text; rid uuid; age int; me uuid := public.my_admin_id();
begin
  if p_action not in ('impact', 'prepare') or coalesce(p->>'correction', '') <> 'service_swap' then
    return clinic_reception.corrections_before_swap(p_action, p_payload, p_token);
  end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  perform clinic_reception.access(e.workspace_id, 'view');
  select * into i from clinic_reception.invoices where id = nullif(p->>'subject_id', '')::uuid and workspace_id = e.workspace_id and visit_id = e.visit_id and kind = 'service';
  if not found then raise exception 'اختار الخدمة من الزيارة'; end if;
  select * into o from clinic_reception.orders where id = i.order_id;
  if not found or o.status <> 'completed' then raise exception 'الخدمة دي ما اتنفذتش'; end if;
  select * into s from clinic_reception.services where workspace_id = e.workspace_id and id = nullif(p->>'service_id', '')::uuid and coalesce(active, true);
  if not found then raise exception 'اختار الخدمة الصح من القايمة'; end if;
  if s.id = o.service_id then raise exception 'نفس الخدمة — مفيش تبديل'; end if;
  select * into v from clinic_reception.visits where id = o.visit_id;
  if v.status = 'open' then raise exception 'الزيارة لسه مفتوحة — الاستقبال يبدّل الخدمة من كارت المريض'; end if;
  -- the impact (preview AND what the report keeps — Finance 5): the swap + the old line as «إلغاء الخدمة» shows it + the new list price
  vo := clinic_reception.correction_impact(e.workspace_id, 'service_void', i.id, '{}'::jsonb);
  r := jsonb_build_object('kind', 'service_swap', 'credit', 0, 'old_void', vo, 'lines',
      jsonb_build_array(jsonb_build_object('key', 'swap', 'label', 'تبديل الخدمة', 'note', coalesce(o.snapshot->>'name', i.description) || ' ← ' || s.name))
      || coalesce(vo->'lines', '[]'::jsonb)
      || jsonb_build_array(
           jsonb_build_object('key', 'new', 'label', 'الخدمة الصح: ' || s.name || ' (سعر القائمة)', 'change', s.price),
           jsonb_build_object('key', 'how', 'label', 'إزاي', 'note', 'بعد «اعتماد التشغيل» والمدير المالي: القديمة بتتلغي واللي اتدفع بيبقى رصيد للمريض، والاستقبال ينفّذ الصح من «تبديل خدمة بعد التنفيذ» — الرصيد بيتخصم لوحده. لو الصح أرخص الفرق بيفضل رصيد للمريض ويتسوّى من الاستقبال (رصيد / استرداد)؛ لو أغلى المريض يدفع الفرق وقت التنفيذ. السعر الفعلي وقت التنفيذ')));
  if p_action = 'impact' then return r; end if;
  -- prepare
  if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
  select * into e from clinic_reception.error_reports where id = e.id for update;
  if e.status <> 'open' then raise exception 'البلاغ ده اتبعت أو اتقفل'; end if;
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) < 5 then raise exception 'اكتب سبب التعديل (5 حروف على الأقل)'; end if;
  rid := (public.clinic_reception_service_swap(e.workspace_id, 'request', jsonb_build_object('order_id', o.id, 'service_id', s.id,
         'provider_id', nullif(p->>'provider_id', ''), 'reason', 'من بلاغ الغلطات: ' || why, 'token', coalesce(p_token::text, gen_random_uuid()::text)))->>'id')::uuid;
  if rid is null then raise exception 'التبديل ما اتبعتش — جرّب تاني'; end if;
  update clinic_reception.requests set payload = payload || jsonb_build_object('report_id', e.id) where id = rid;
  age := (clinic_reception.today() - (select (a.starts_at at time zone 'Africa/Cairo')::date from clinic_reception.appointments a where a.id = e.appointment_id));
  update clinic_reception.error_reports
     set status = 'sent', correction_kind = 'service_swap', correction_id = rid, reason = left(why, 500),
         impact = r - 'old_void',
         needs_owner = coalesce(age, 0) > 30, handled_by = me, handled_at = now(),
         history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'prepared', 'kind', 'service_swap', 'id', rid, 'note', why))
   where id = e.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (e.workspace_id, me, 'correction_prepared', e.appointment_id, jsonb_build_object('report', e.id, 'kind', 'service_swap', 'request', rid, 'new_service', s.name, 'age_days', age));
  return jsonb_build_object('id', e.id, 'status', 'sent', 'correction_id', rid, 'needs_owner', coalesce(age, 0) > 30,
                            'ops_pending', (select q.ops_status = 'pending' from clinic_reception.requests q where q.id = rid));
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

-- <<< body <<<

do $post$
declare ra uuid; ac uuid; inv uuid; rep uuid; s1 uuid; s2 uuid; od uuid; r jsonb; rid uuid; t0 timestamptz; tm text := ''; dx text;
begin
  select v into ra from la_ctx where k = 'ra'; select v into ac from la_ctx where k = 'ac'; select v into inv from la_ctx where k = 'inv'; select v into rep from la_ctx where k = 'rep';
  select v into s1 from la_ctx where k = 's1'; select v into s2 from la_ctx where k = 's2'; select v into od from la_ctx where k = 'od';
  if rep is null then return; end if;
  perform pg_temp.la_as(ra);
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'service_swap', 'subject_id', inv, 'service_id', s2, 'reason', 'تجربة — الخدمة الصح'));
  insert into la_res(chk, ok, detail) values ('02 the plain reception cannot prepare', r ? 'error' and not exists (select 1 from clinic_reception.requests where subject_id = inv), left(coalesce(r->>'error', 'filed?!'), 150));
  perform pg_temp.la_as(ac);
  r := pg_temp.la_corr('impact', jsonb_build_object('id', rep, 'correction', 'service_swap', 'subject_id', inv, 'service_id', s1));
  insert into la_res(chk, ok, detail) values ('03 the same service is refused', r->>'error' like '%نفس الخدمة%', left(coalesce(r->>'error', 'ok?!'), 150));
  t0 := clock_timestamp(); r := pg_temp.la_corr('impact', jsonb_build_object('id', rep, 'correction', 'service_swap', 'subject_id', inv, 'service_id', s2)); tm := tm || 'impact ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  select concat_ws('; ', case when r ? 'error' then 'fail: ' || left(r->>'error', 100) end,
           case when (r->>'credit')::numeric is distinct from 0 then 'fail: credit=' || coalesce(r->>'credit', '-') end,
           case when (r->'lines'->0->>'key') is distinct from 'swap' then 'fail: first line=' || coalesce(r->'lines'->0->>'key', '-') end,
           case when not coalesce(r->'old_void' ? 'invoice_before', false) then 'fail: no real service_void impact' end)
    into dx;
  insert into la_res(chk, ok, detail) values ('04 impact: swap line + the REAL service_void impact of the old line, credit 0', coalesce(dx, '') = '', left(coalesce(nullif(dx, ''), 'ok'), 150));
  t0 := clock_timestamp();
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'service_swap', 'subject_id', inv, 'service_id', s2, 'reason', 'تجربة — الخدمة الصح'));
  tm := tm || 'prepare ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  rid := nullif(r->>'correction_id', '')::uuid;
  select concat_ws('; ', case when rid is null then 'fail: no request ' || left(coalesce(r->>'error', ''), 100) end,
           case when q.kind is distinct from 'service_swap' or q.status is distinct from 'pending' then 'fail: req=' || coalesce(q.kind, '-') || '/' || coalesce(q.status, '-') end,
           case when q.payload->>'report_id' is distinct from rep::text then 'fail: report_id' end,
           case when q.created_by is distinct from ac then 'fail: not in the accountant name' end,
           case when sw.status is distinct from 'pending' then 'fail: swap=' || coalesce(sw.status, '-') end,
           case when er.status is distinct from 'sent' or er.correction_kind is distinct from 'service_swap' then 'fail: report=' || coalesce(er.status, '-') || '/' || coalesce(er.correction_kind, '-') end,
           case when (select status from clinic_reception.orders where id = od) <> 'completed' then 'fail: old line touched' end)
    into dx from (select 1) z left join clinic_reception.requests q on q.id = rid left join clinic_reception.service_swaps sw on sw.request_id = rid
         left join clinic_reception.error_reports er on er.id = rep;
  insert into la_res(chk, ok, detail) values ('05 prepare files ONE #1441 swap (pending, accountant, report_id); report sent; old line untouched', coalesce(dx, '') = '', left(coalesce(nullif(dx, ''), 'ok ops=' || coalesce(r->>'ops_pending', '-')), 150));
  insert into la_res(chk, ok, detail) values ('05b the report keeps the same impact lines as the preview (old void included)',
    (select jsonb_path_exists(impact, '$.lines[*] ? (@.key == "invoice")') from clinic_reception.error_reports where id = rep), 'lines');
  perform pg_temp.la_as(ra);
  r := pg_temp.sw_rx((select workspace_id from clinic_reception.error_reports where id = rep), 'list', '{}');
  insert into la_res(chk, ok, detail) values ('05c a plain reception user sees the accountant-filed swap in «طلباتي»', coalesce(r @> jsonb_build_array(jsonb_build_object('id', rid)), false), left(coalesce(r->>'error', 'list'), 150));
  perform pg_temp.la_as(ac);
  r := pg_temp.la_corr('decide', jsonb_build_object('id', rep, 'approve', 'true', 'note', 'تجربة'));
  insert into la_res(chk, ok, detail) values ('06 the accountant who filed it cannot approve it', r ? 'error' and (select status from clinic_reception.requests where id = rid) = 'pending', left(coalesce(r->>'error', 'approved?!'), 150));
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'service_swap', 'subject_id', inv, 'service_id', s2, 'reason', 'مرة تانية'));
  insert into la_res(chk, ok, detail) values ('07 a second filing on the same report is refused', r ? 'error', left(coalesce(r->>'error', 'filed?!'), 150));
  insert into la_res(chk, ok, detail) values ('08 timings', true, tm);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into la_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 11, count(*) filter (where ok) || '/' || count(*) from la_res;
select n, chk, ok, detail from la_res order by n;
rollback;

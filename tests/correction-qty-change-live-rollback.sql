-- Live dry-run of 20261215550000_correction_qty_change («تعديل عدد الجلسات») — ONE transaction ending in ROLLBACK (nothing kept, nothing
-- posted, nothing sent). Requires 20261215540000 on the server. Fixture inside the transaction only: a THROWAWAY patient + a finished visit
-- (2 days old) with ONE executed service line of 3 sessions (order quantity 3, invoice 600) + an «خدمة غلط» report, and a second identical
-- one. Catalog read only. Real roles (docs/LIVE-TESTS.md snippet): an ACCOUNTANT runs context / impact / prepare (fewer → the existing
-- credit_note, more → late_add); a plain RECEPTION member cannot prepare. The decisions themselves are the existing credit_note / late_add
-- approvals (proven by their own dry-runs), not repeated here. Output: one table + «999 all checks» + timings. Ids / statuses only.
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
do $pre$
declare ws uuid; ra uuid; ac uuid; prov uuid; s1 uuid; pt uuid; ap uuid; vi uuid; od uuid; inv uuid; rep uuid; ap2 uuid; vi2 uuid; od2 uuid; inv2 uuid; rep2 uuid; err text;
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
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '2 days', now() - interval '2 days' + interval '20 minutes', 'completed', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap, pt, 'completed', ra, now() - interval '2 days', now() - interval '2 days' + interval '1 hour') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, status, created_by)
      values (ws, vi, s1, prov, 3, 200, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (ws, pt, vi, od, 'service', 600, 'تجربة — 3 جلسات') returning id into inv;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by)
      values (ws, ap, vi, 'service', 'تجربة — عدد الجلسات غلط', ra) returning id into rep;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, s1, now() - interval '2 days', now() - interval '2 days' + interval '20 minutes', 'completed', ra) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at, closed_at)
      values (ws, ap2, pt, 'completed', ra, now() - interval '2 days', now() - interval '2 days' + interval '1 hour') returning id into vi2;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, status, created_by)
      values (ws, vi2, s1, prov, 3, 200, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra) returning id into od2;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (ws, pt, vi2, od2, 'service', 600, 'تجربة — 3 جلسات') returning id into inv2;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by)
      values (ws, ap2, vi2, 'service', 'تجربة — عدد الجلسات غلط', ra) returning id into rep2;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into la_res(chk, ok, detail) values ('00 fixture (throwaway patient / 2 finished visits with 3 sessions / reports; reception + accountant)',
    err is null and rep2 is not null and ra is not null and ac is not null,
    coalesce(err, 'rx ' || left(coalesce(ra::text, '-'), 8) || ' ac ' || left(coalesce(ac::text, '-'), 8)));
  if rep2 is null or ra is null or ac is null then return; end if;
  insert into la_ctx values ('ra', ra), ('ac', ac), ('inv', inv), ('rep', rep), ('inv2', inv2), ('rep2', rep2), ('s1', s1), ('prov', prov);
  insert into la_res(chk, ok, detail) values ('01 before: no qty_change yet', to_regprocedure('clinic_reception.qty_effective(uuid)') is null and to_regprocedure('clinic_reception.qty_remaining(uuid)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.corrections_before_late_add(text,jsonb,uuid)') is null then raise exception 'طبّق «خدمة اتاخدت ونُسيت» (20261215540000) الأول'; end if;
  if to_regprocedure('clinic_reception.corrections_before_qty_change(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the effective session count of a service line: executed quantity minus every approved / pending «fewer sessions» on its invoice
create function clinic_reception.qty_effective(p_invoice uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select o.quantity - coalesce((select sum((q.payload->'qty_change'->>'from')::numeric - (q.payload->'qty_change'->>'to')::numeric)
                                  from clinic_reception.requests q
                                 where q.kind = 'credit_note' and q.subject_id = i.id and q.status in ('pending', 'approved') and q.payload ? 'qty_change'), 0)
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where i.id = p_invoice
$$;
revoke all on function clinic_reception.qty_effective(uuid) from public, anon, authenticated;

-- what is left of a service line's patient share after earlier approved credit_note / service_void
create function clinic_reception.qty_remaining(p_invoice uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select i.amount - coalesce(i.payer_amount, 0)
         - coalesce((select sum(q.amount) from clinic_reception.requests q where q.kind in ('credit_note', 'service_void') and q.subject_id = i.id and q.status = 'approved'), 0)
    from clinic_reception.invoices i where i.id = p_invoice
$$;
revoke all on function clinic_reception.qty_remaining(uuid) from public, anon, authenticated;

alter function public.clinic_finance_corrections(text, jsonb, uuid) rename to corrections_before_qty_change;
alter function public.corrections_before_qty_change(text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.corrections_before_qty_change(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- correction_qty_change wrapper
declare p jsonb := coalesce(p_payload, '{}'); e clinic_reception.error_reports%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype;
        r jsonb; cur numeric; tgt numeric; remain numeric; payer boolean; q2 jsonb; rid uuid;
begin
  if p_action = 'context' then
    r := clinic_reception.corrections_before_qty_change(p_action, p_payload, p_token);
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
    if not found then return r; end if;
    return r || jsonb_build_object('qty_lines', coalesce((select jsonb_agg(jsonb_build_object('id', ii.id, 'description', ii.description,
             'quantity', trim_scale(clinic_reception.qty_effective(ii.id)), 'unit', round(clinic_reception.qty_remaining(ii.id) / nullif(clinic_reception.qty_effective(ii.id), 0), 2),
             'doctor', (select pr.name from clinic_reception.providers pr where pr.id = oo.provider_id),
             'pending', exists (select 1 from clinic_reception.requests q where q.subject_id = ii.id and q.kind in ('credit_note', 'service_void') and q.status = 'pending')
                     or exists (select 1 from clinic_reception.late_adds la where la.visit_id = oo.visit_id and la.service_id = oo.service_id and la.status in ('pending', 'approved', 'reopened')))
             order by ii.created_at, ii.id)
        from clinic_reception.invoices ii join clinic_reception.orders oo on oo.id = ii.order_id
       where ii.workspace_id = e.workspace_id and ii.visit_id = e.visit_id and ii.kind = 'service' and oo.status = 'completed' and oo.entitlement_id is null
         and coalesce(ii.payer_amount, 0) = 0), '[]'::jsonb));
  end if;
  if p_action not in ('impact', 'prepare') or coalesce(p->>'correction', '') <> 'qty_change' then
    return clinic_reception.corrections_before_qty_change(p_action, p_payload, p_token);
  end if;
  select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid;
  if not found then raise exception 'البلاغ مش موجود'; end if;
  perform clinic_reception.access(e.workspace_id, 'view');
  select * into i from clinic_reception.invoices where id = nullif(p->>'subject_id', '')::uuid and workspace_id = e.workspace_id and visit_id = e.visit_id and kind = 'service';
  if not found then raise exception 'اختار الخدمة من الزيارة'; end if;
  -- two accountants filing on the same line: one at a time (the preview does not lock — Finance 5 note)
  if p_action = 'prepare' then perform 1 from clinic_reception.invoices where id = i.id for update; end if;
  select * into o from clinic_reception.orders where id = i.order_id;
  if not found or o.status <> 'completed' then raise exception 'الخدمة دي ما اتنفذتش'; end if;
  if o.entitlement_id is not null then raise exception 'جلسة باقة — اتعامل من الباقة'; end if;
  -- Finance 5: an insurer / approval-case line → the claim would still bill the old count
  payer := coalesce(i.payer_amount, 0) > 0;
  if not payer and to_regclass('clinic_reception.approval_cases') is not null then
    execute 'select exists (select 1 from clinic_reception.approval_cases c where c.order_id = $1 and c.status <> ''cancelled'')' into payer using o.id;
  end if;
  if payer then raise exception 'خدمة عليها شركة — تعديل العدد من مطالبة الشركة'; end if;
  -- no stacking: a pending price / void correction on the line, or an open «خدمة اتاخدت ونُسيت» of that service on the visit
  if exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.kind in ('credit_note', 'service_void') and q.status = 'pending')
     or exists (select 1 from clinic_reception.late_adds la where la.visit_id = o.visit_id and la.service_id = o.service_id and la.status in ('pending', 'approved', 'reopened')) then
    raise exception 'الخدمة دي عليها تعديل لسه ما خلصش — استنى اعتماده الأول'; end if;
  cur := clinic_reception.qty_effective(i.id);
  if cur <> trunc(cur) then raise exception 'العدد المسجّل مش رقم صحيح (%) — عدّله من «تخفيض السعر»', trim_scale(cur); end if;
  cur := trunc(cur);                                                               -- orders.quantity is numeric(14,3): 3.000 → 3 in texts / markers
  tgt := case when btrim(coalesce(p->>'qty_to', '')) ~ '^[0-9]{1,3}$' then btrim(p->>'qty_to')::numeric end;
  if tgt is null or tgt < 1 or tgt > 50 then raise exception 'اكتب العدد الصح (من 1 لـ 50) — لو الخدمة كلها غلط استخدم «إلغاء الخدمة»'; end if;
  if tgt = cur then raise exception 'العدد الصح زي المسجّل (%)', cur; end if;
  if tgt < cur then
    -- what is left of the line after earlier approved credits, for the sessions still counted; rounded ONCE (Finance 5)
    remain := clinic_reception.qty_remaining(i.id);
    if remain <= 0 then raise exception 'الخدمة دي اتخصمت بالكامل قبل كده'; end if;
    q2 := p || jsonb_build_object('correction', 'credit_note', 'amount', round(remain * (cur - tgt) / cur, 2)::text);
  else
    q2 := p || jsonb_build_object('correction', 'late_add', 'subject_id', o.service_id, 'qty', (tgt - cur)::int::text, 'provider_id', o.provider_id, 'again', 'true');
  end if;
  if p_action = 'prepare' then
    if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
      raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
    q2 := q2 || jsonb_build_object('reason', 'عدد الجلسات ' || cur || ' ← ' || tgt || ': ' || btrim(coalesce(p->>'reason', '')));
  end if;
  r := clinic_reception.corrections_before_qty_change(p_action, q2, p_token);
  if p_action = 'impact' then
    return r || jsonb_build_object('qty_from', cur, 'qty_to', tgt, 'via', q2->>'correction',
      'lines', jsonb_build_array(jsonb_build_object('key', 'qty', 'label', 'عدد الجلسات (' || i.description || ')', 'before', cur::text, 'after', tgt::text,
                 'note', cur::text || ' ← ' || tgt::text || case when tgt < cur then ' — الفرق بيرجع للمريض بـ«تخفيض السعر»' else ' — الزيادة بيضيفها الاستقبال بعد الاعتماد' end))
               || coalesce(r->'lines', '[]'::jsonb)
               || case when tgt < cur then jsonb_build_array(jsonb_build_object('key', 'stock', 'label', 'المستلزمات',
                    'note', 'المستلزمات والمخزن مش بيرجعوا — لو الجلسة ما اتعملتش فعلاً اعمل تسوية مخزن')) else '[]'::jsonb end);
  end if;
  rid := nullif(r->>'correction_id', '')::uuid;
  if rid is not null then
    update clinic_reception.requests set payload = payload || jsonb_build_object('qty_change', jsonb_build_object('invoice', i.id, 'from', cur, 'to', tgt)) where id = rid;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (e.workspace_id, public.my_admin_id(), 'correction_qty_change', e.appointment_id,
              jsonb_build_object('report', e.id, 'invoice', i.id, 'from', cur, 'to', tgt, 'via', q2->>'correction', 'request', rid));
  end if;
  return r || jsonb_build_object('qty_from', cur, 'qty_to', tgt, 'via', q2->>'correction');
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;

-- <<< body <<<

do $post$
declare ra uuid; ac uuid; inv uuid; rep uuid; inv2 uuid; rep2 uuid; s1 uuid; prov uuid; r jsonb; rid uuid; t0 timestamptz; tm text := ''; dx text;
begin
  select v into ra from la_ctx where k = 'ra'; select v into ac from la_ctx where k = 'ac'; select v into inv from la_ctx where k = 'inv'; select v into rep from la_ctx where k = 'rep';
  select v into inv2 from la_ctx where k = 'inv2'; select v into rep2 from la_ctx where k = 'rep2'; select v into s1 from la_ctx where k = 's1'; select v into prov from la_ctx where k = 'prov';
  if rep is null then return; end if;
  perform pg_temp.la_as(ra);
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'qty_change', 'subject_id', inv, 'qty_to', '2', 'reason', 'تجربة — جلستين بس', 'settle', 'credit'));
  insert into la_res(chk, ok, detail) values ('02 the plain reception cannot prepare', r ? 'error' and not exists (select 1 from clinic_reception.requests where subject_id = inv), coalesce(r->>'error', 'filed?!'));
  perform pg_temp.la_as(ac);
  t0 := clock_timestamp(); r := pg_temp.la_corr('context', jsonb_build_object('id', rep)); tm := tm || 'context ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('03 context: the line with 3 sessions, 200 each (late_add context kept)',
    coalesce(r->'qty_lines' @> jsonb_build_array(jsonb_build_object('id', inv, 'quantity', 3, 'unit', 200)), false) and r ? 'late_add_catalog' and r ? 'invoices',
    coalesce(r->>'error', left((r->'qty_lines')::text, 150)));
  r := pg_temp.la_corr('impact', jsonb_build_object('id', rep, 'correction', 'qty_change', 'subject_id', inv, 'qty_to', '3'));
  insert into la_res(chk, ok, detail) values ('04 the same count is refused', r->>'error' like '%زي المسجّل%', coalesce(r->>'error', 'ok?!'));
  t0 := clock_timestamp(); r := pg_temp.la_corr('impact', jsonb_build_object('id', rep, 'correction', 'qty_change', 'subject_id', inv, 'qty_to', '2')); tm := tm || 'impact ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  insert into la_res(chk, ok, detail) values ('05 fewer (3 → 2): the real credit_note impact for 200, the count line first',
    r->>'via' = 'credit_note' and (r->'lines'->0->>'key') = 'qty' and r ? 'invoice_before' and (r->>'invoice_before')::numeric - (r->>'invoice_after')::numeric = 200,
    left(coalesce(r->>'error', r::text), 150));
  t0 := clock_timestamp();
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep, 'correction', 'qty_change', 'subject_id', inv, 'qty_to', '2', 'reason', 'تجربة — جلستين بس', 'settle', 'credit'));
  tm := tm || 'prepare ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || 'ms; ';
  rid := nullif(r->>'correction_id', '')::uuid;
  select concat_ws('; ', case when rid is null then 'fail: no request id ' || coalesce(r->>'error', '') end,
           case when q.kind is distinct from 'credit_note' then 'fail: kind=' || coalesce(q.kind, '-') end,
           case when q.status is distinct from 'pending' then 'fail: status=' || coalesce(q.status, '-') end,
           case when q.amount is distinct from 200 then 'fail: amount=' || coalesce(q.amount::text, '-') end,
           case when q.payload->'qty_change'->>'to' is distinct from '2' then 'fail: marker=' || coalesce(q.payload->>'qty_change', '-') end,
           -- the existing credit_note path stores «بلاغ من الاستقبال: <reason>» — our prefix sits inside it
           case when coalesce(q.reason, '') not like '%عدد الجلسات 3 ← 2:%' then 'fail: reason expected «…عدد الجلسات 3 ← 2: …» got «' || left(coalesce(q.reason, '-'), 60) || '»' end,
           case when er.status is distinct from 'sent' or er.correction_kind is distinct from 'credit_note' then 'fail: report=' || coalesce(er.status, '-') || '/' || coalesce(er.correction_kind, '-') end)
    into dx from (select 1) z left join clinic_reception.requests q on q.id = rid left join clinic_reception.error_reports er on er.id = rep;
  insert into la_res(chk, ok, detail) values ('06 fewer files ONE credit_note (200, pending, marker, reason); report sent', coalesce(dx, '') = '', left(coalesce(nullif(dx, ''), 'ok'), 150));
  insert into la_res(chk, ok, detail) values ('07 the corrected count shows while pending', clinic_reception.qty_effective(inv) = 2, clinic_reception.qty_effective(inv)::text);
  r := pg_temp.la_corr('impact', jsonb_build_object('id', rep2, 'correction', 'qty_change', 'subject_id', inv2, 'qty_to', '5'));
  insert into la_res(chk, ok, detail) values ('08 more (3 → 5): late_add impact for 2, no credit', r->>'via' = 'late_add' and (r->>'credit')::numeric = 0 and (r->'lines'->1->>'label') like '%× 2%',
    left(coalesce(r->>'error', r::text), 150));
  r := pg_temp.la_corr('prepare', jsonb_build_object('id', rep2, 'correction', 'qty_change', 'subject_id', inv2, 'qty_to', '5', 'reason', 'تجربة — 5 جلسات'));
  rid := nullif(r->>'correction_id', '')::uuid;
  select concat_ws('; ', case when rid is null then 'fail: no request id ' || left(coalesce(r->>'error', ''), 80) end,
           case when q.kind is distinct from 'late_add' or q.status is distinct from 'pending' then 'fail: req=' || coalesce(q.kind, '-') || '/' || coalesce(q.status, '-') end,
           case when coalesce((q.payload->>'again')::boolean, false) is not true then 'fail: again=' || coalesce(q.payload->>'again', '-') end,
           case when q.payload->'qty_change'->>'from' is distinct from '3' then 'fail: marker=' || coalesce(q.payload->>'qty_change', '-') end,
           case when x.qty is distinct from 2 or x.service_id is distinct from s1 or x.provider_id is distinct from prov then 'fail: late_add qty=' || coalesce(x.qty::text, '-') end,
           case when (select count(*) from clinic_reception.orders o join clinic_reception.invoices i on i.visit_id = o.visit_id where i.id = inv2) <> 1 then 'fail: orders added' end)
    into dx from (select 1) z left join clinic_reception.requests q on q.id = rid left join clinic_reception.late_adds x on x.request_id = rid;
  insert into la_res(chk, ok, detail) values ('09 more files ONE late_add for 2 (same service/doctor, again, marker), nothing added', coalesce(dx, '') = '', left(coalesce(nullif(dx, ''), 'ok'), 150));
  insert into la_res(chk, ok, detail) values ('10 timings', true, tm);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into la_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 11, count(*) filter (where ok) || '/' || count(*) from la_res;
select n, chk, ok, detail from la_res order by n;
rollback;

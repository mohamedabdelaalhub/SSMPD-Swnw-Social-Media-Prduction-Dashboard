-- LIVE dry-run of 20261222130000_package_session_return.sql (a voided package session goes back to its package). ONE transaction, all
-- rolled back; nothing is sent. Needs 20261222110000 («إلغاء واسترداد») applied first.
-- Fixture: throwaway patients («مريض تجربة»), one throwaway package of 3 sessions of 100 (paid 300 on the books, no drawer) on a real
-- doctor + service whose session the REAL «تنفيذ» accepts; the request and the approval go through the REAL commands.
-- Output: step / ok / detail rows only (no names, no phones).
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
create function pg_temp.sign_in(p_uid uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true); end $f$;
insert into _md5 select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f';

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_reception.package_return_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])') is null then raise exception 'طبّق 20261222110000 (إلغاء واسترداد) الأول'; end if;
  if to_regprocedure('clinic_reception.correction_impact(uuid,text,uuid,jsonb)') is null or to_regclass('clinic_reception.package_waiver_shares') is null then
    raise exception 'المتطلبات ناقصة: correction_impact / package_waiver_shares'; end if;
end $$;

create table clinic_reception.package_return_saved(name text primary key, def text not null);
alter table clinic_reception.package_return_saved enable row level security;
revoke all on clinic_reception.package_return_saved from public, anon, authenticated;

-- the price difference already credited when an executed service was switched to a package session (0 for every other service)
create function clinic_reception.package_price_diff(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '4192'
   where j.source = 'package_price_diff' and j.source_id = p_order
$$;
revoke all on function clinic_reception.package_price_diff(uuid) from public, anon, authenticated;

-- how the void of ONE package session is split. The request, the numbers on the screen and the posting all read it from here.
create function clinic_reception.package_session_split(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; en clinic_reception.entitlements%rowtype; pk clinic_reception.packages%rowtype;
  sh clinic_reception.package_waiver_shares%rowtype; legacy boolean; pkg_paid numeric; extra numeric := 0; val numeric; total numeric; unpaid numeric; paid numeric;
  credit numeric; back numeric; rec numeric; w_inv numeric; w_pkg numeric; w_cut numeric; why text;
begin
  select * into i from clinic_reception.invoices where id = p_invoice and kind = 'service';
  select * into o from clinic_reception.orders where id = i.order_id;
  if i.id is null or o.entitlement_id is null then return null; end if;
  select * into en from clinic_reception.entitlements where id = o.entitlement_id;
  select * into pk from clinic_reception.packages where id = en.package_id;
  select * into sh from clinic_reception.package_waiver_shares where order_id = o.id;
  w_inv := coalesce(sh.invoice_part, 0); w_pkg := coalesce(sh.package_part, 0); w_cut := coalesce(sh.price_cut, 0);
  select coalesce(sum(a.amount), 0) into pkg_paid from clinic_reception.allocations a where a.invoice_id = i.id and a.source = 'package';
  legacy := i.package_id is null;     -- switched to the package after execution: the package covered `pkg_paid`, nothing else is on the invoice
  if legacy then val := pkg_paid;
  else
    select coalesce(sum(l.debit), 0) into extra from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1122'
     where j.source = 'extra_material' and j.source_id = o.id;
    val := i.amount + w_inv - extra;                                              -- the session's value in the package
    extra := greatest(0, extra - greatest(0, w_inv - (val - pkg_paid)));          -- a waiver larger than the unpaid session came off the extras
  end if;
  total := i.amount - coalesce(i.payer_amount, 0) - clinic_reception.package_price_diff(o.id)
           - coalesce((select sum(q.amount) from clinic_reception.requests q where q.workspace_id = i.workspace_id and q.kind in ('credit_note', 'service_void')
                                                                              and q.subject_id = i.id and q.status = 'approved'), 0);
  unpaid := least(greatest(clinic_reception.due(i.id), 0), greatest(total, 0)); paid := greatest(total, 0) - unpaid;
  credit := least(greatest(paid - pkg_paid, 0), extra); back := paid - credit;
  rec := val - w_inv - w_pkg;                                                     -- what this session holds in packages.recognized
  why := case when pk.status <> 'active' then 'الباكج ده اتلغى — الجلسة ما ترجعش له. كلّم الحسابات'
              when pk.expires_on < (now() at time zone 'Africa/Cairo')::date then 'الباكج ده مدته خلصت — الجلسة ما ترجعش له. كلّم الحسابات'
              when o.status <> 'completed' or total <= 0 then 'الجلسة دي اتلغت قبل كده'
              when en.used < o.quantity or en.recognized < val or pk.recognized < rec or back < w_pkg
                   or pk.funded + back - w_pkg - rec > pk.contract_price + w_inv + w_cut then 'أرقام الباكج مش راكبة على الجلسة دي — كلّم الحسابات' end;
  return jsonb_build_object('ok', why is null, 'why', why, 'package_id', pk.id, 'entitlement_id', en.id, 'package', pk.name, 'quantity', o.quantity, 'value', val,
    'recognized', rec, 'total', total, 'unpaid', unpaid, 'to_package', back, 'to_credit', credit, 'waiver_package', w_pkg, 'waiver_price', w_inv + w_cut);
end $$;
revoke all on function clinic_reception.package_session_split(uuid) from public, anon, authenticated;

-- at the request: stop here (not at the approval) when the session cannot go back, and keep the split the maker saw
create function clinic_reception.package_session_request() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s jsonb := clinic_reception.package_session_split(new.subject_id);
begin
  if s is null then return new; end if;
  if not (s->>'ok')::boolean then raise exception '%', s->>'why' using hint = 'package'; end if;
  new.amount := (s->>'total')::numeric; new.payload := coalesce(new.payload, '{}'::jsonb) || jsonb_build_object('package_return', s);
  return new;
end $$;
revoke all on function clinic_reception.package_session_request() from public, anon, authenticated;
-- the name sorts after trg_correction_request_check: the general checks and their messages come first
create trigger trg_correction_request_package before insert on clinic_reception.requests for each row when (new.kind = 'service_void')
  execute function clinic_reception.package_session_request();

-- at the approval, before the receivable is cancelled: returns what went back to the package (0 for a service without a package)
create function clinic_reception.package_session_return(p_workspace uuid, p_request uuid, p_invoice uuid, p_me uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; s jsonb; dims jsonb; back numeric; w numeric; rec numeric; pk uuid; en uuid;
begin
  select * into i from clinic_reception.invoices where id = p_invoice and workspace_id = p_workspace;
  select * into o from clinic_reception.orders where id = i.order_id;
  if o.entitlement_id is null then return 0; end if;
  select e.id, e.package_id into en, pk from clinic_reception.entitlements e where e.id = o.entitlement_id for update;
  perform 1 from clinic_reception.packages where id = pk and workspace_id = p_workspace for update;
  s := clinic_reception.package_session_split(p_invoice);
  if not (s->>'ok')::boolean then raise exception '%', s->>'why' using hint = 'package'; end if;
  back := (s->>'to_package')::numeric; w := (s->>'waiver_package')::numeric; rec := (s->>'recognized')::numeric;
  dims := jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id, 'order_id', o.id, 'request_id', p_request, 'package_id', pk);
  if back > 0 then perform clinic_reception.post(p_workspace, 'service_void_package', p_request, 'إلغاء جلسة باكج — قيمتها رجعت للباكج', '4192', '2151', back, dims); end if;
  if w > 0 then perform clinic_reception.post(p_workspace, 'service_void_waiver', p_request, 'عكس تنازل الطبيب على جلسة باكج ملغاة', '2151', '4190', w, dims); end if;
  update clinic_reception.entitlements set used = used - o.quantity, recognized = recognized - (s->>'value')::numeric where id = en;
  update clinic_reception.packages set recognized = recognized - rec, funded = funded + back - w - rec, contract_price = contract_price + (s->>'waiver_price')::numeric where id = pk;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, p_me, 'package_session_return', o.id, s || jsonb_build_object('request_id', p_request));
  return back;
end $$;
revoke all on function clinic_reception.package_session_return(uuid, uuid, uuid, uuid) from public, anon, authenticated;

-- in-place patches of the functions as they are on the server today: each anchor must be there exactly once, or nothing is applied
do $patch$
declare f record; d text; x text[]; n int; fn oid;
begin
  for f in select * from (values
    ('approval', 3, array[
      array[$a$if r.amount<>i.amount-coalesce(i.payer_amount,0)-(select$a$, $b$if r.amount<>i.amount-coalesce(i.payer_amount,0)-clinic_reception.package_price_diff(o.id)-(select$b$],
      array[$a$due:=clinic_reception.due(i.id);value:=least(due,r.amount);$a$, $b$fee:=clinic_reception.package_session_return(p_workspace,r.id,i.id,p_me);due:=clinic_reception.due(i.id);value:=least(due,r.amount);$b$],
      array[$a$if r.amount>value then perform clinic_reception.post(p_workspace,'service_void_credit',r.id,'إلغاء خدمة مدخلة بالخطأ — المدفوع رصيد للمريض','4192','2150',r.amount-value,dims);$a$,
            $b$if r.amount>value+fee then perform clinic_reception.post(p_workspace,'service_void_credit',r.id,'إلغاء خدمة مدخلة بالخطأ — المدفوع رصيد للمريض','4192','2150',r.amount-value-fee,dims);$b$]]),
    ('correction_impact', 2, array[
      array[$a$inv_after numeric; amt numeric; m text; lines jsonb := '[]'::jsonb; doc text;$a$, $b$inv_after numeric; amt numeric; m text; lines jsonb := '[]'::jsonb; doc text; pks jsonb;$b$],
      array[$a$inv_before := i.amount - coalesce(i.payer_amount, 0) - credited;$a$, $b$inv_before := i.amount - coalesce(i.payer_amount, 0) - credited;
    if p_kind = 'service_void' then
      inv_before := inv_before - clinic_reception.package_price_diff(o.id); pks := clinic_reception.package_session_split(i.id);
      if not coalesce((pks->>'ok')::boolean, true) then raise exception '%', pks->>'why' using hint = 'package'; end if;
    end if;$b$],
      array[$a$unpaid := least(due, v); credit := v - unpaid;$a$, $b$unpaid := least(due, v); credit := coalesce((pks->>'to_credit')::numeric, v - unpaid);$b$],
      array[$a$    return jsonb_build_object('kind', p_kind, 'invoice_before', inv_before,$a$, $b$    if pks is not null then
      lines := jsonb_insert(jsonb_insert(lines, '{1}', jsonb_build_object('key', 'package', 'label', 'رصيد الباكج', 'change', (pks->>'to_package')::numeric - (pks->>'waiver_package')::numeric)),
                            '{1}', jsonb_build_object('key', 'session', 'label', 'جلسة الباكج', 'note', 'ترجع لباكج «' || coalesce(pks->>'package', '') || '»')); end if;
    return jsonb_build_object('kind', p_kind, 'invoice_before', inv_before,$b$]]),
    ('cancel_refund_state', 2, array[
      array[$a$note text; blocked text;$a$, $b$note text; blocked text; pks jsonb;$b$],
      array[$a$      -- a used package session: its void gives credit but does not return the session to the package (owner's decision pending) → never from here
      if o.entitlement_id is not null then st := 'blocked'; why := 'دي جلسة من باكج — كلّم الحسابات';
      elsif i.id is null$a$, $b$      if i.id is null$b$],
      array[$a$elsif req <= 0 then st := 'blocked'; why := 'قيمتها اتلغت قبل كده'; end if;$a$, $b$elsif req <= 0 then st := 'blocked'; why := 'قيمتها اتلغت قبل كده'; end if;
        -- a used package session goes back to its package; only the extra materials he paid are his money
        pks := clinic_reception.package_session_split(i.id);
        if pks is not null then
          share := (pks->>'to_credit')::numeric; paid := share;
          if st = 'performed' and not (pks->>'ok')::boolean then st := 'blocked'; why := pks->>'why'; end if;
        end if;$b$]]),
    ('cancel_refund', 1, array[
      array[$a$(z.status = 'completed' and z.entitlement_id is null and exists (select 1 from clinic_reception.invoices i where i.order_id = z.id and i.kind = 'service'))$a$,
            $b$(z.status = 'completed' and exists (select 1 from clinic_reception.invoices i where i.order_id = z.id and i.kind = 'service'
                                                      and coalesce((clinic_reception.package_session_split(i.id)->>'ok')::boolean, true)))$b$]]),
    ('day_movements', 1, array[
      array[$a$and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor')),$a$, $b$and jv.source in ('service_void_ar', 'service_void_credit', 'service_void_doctor', 'service_void_package')),
                      'to_package', coalesce((select sum(jl.credit) from clinic_reception.journal jv join clinic_reception.journal_lines jl on jl.entry_id = jv.id and jl.account = '2151'
                                               where jv.workspace_id = q.workspace_id and jv.source = 'service_void_package' and jv.source_id = q.id), 0),$b$]])
  ) t(name, k, steps) loop
    -- by its text, not its name: later files rename the older bodies and the read-only wall keeps the day report's body in another schema
    select count(*), max(p.oid::bigint)::oid into n, fn from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f' and position(f.steps[f.k][1] in p.prosrc) > 0;
    if n <> 1 then raise exception 'مش لاقي الدالة المطلوبة (%): لقيت %', f.name, n; end if;
    d := pg_get_functiondef(fn);
    insert into clinic_reception.package_return_saved values (f.name, d);
    foreach x slice 1 in array f.steps loop
      if (length(d) - length(replace(d, x[1], ''))) / length(x[1]) <> 1 then raise exception 'نقطة الربط في % اتغيّرت (md5 %): %', fn::regprocedure, md5(pg_get_functiondef(fn)), left(x[1], 70); end if;
      d := replace(d, x[1], x[2]);
    end loop;
    execute d;
  end loop;
end $patch$;
-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r(step, ok, detail) select '00 patched: ' || s.name, true, md5(s.def) from clinic_reception.package_return_saved s order by 1;

create function pg_temp.pack(p_ws uuid, p_pk uuid, p_patient uuid) returns jsonb language sql as $f$
  select jsonb_build_object('used', (select sum(e.used) from clinic_reception.entitlements e where e.package_id = k.id), 'recognized', k.recognized, 'funded', k.funded, 'price', k.contract_price,
    'on_books', -clinic_reception.balance(p_ws, '2151', 'package_id', k.id::text), 'credit', -clinic_reception.balance(p_ws, '2150', 'patient_id', p_patient::text),
    'due', clinic_reception.balance(p_ws, '1122', 'patient_id', p_patient::text)) from clinic_reception.packages k where k.id = p_pk $f$;

do $t$
declare ws uuid; m_uid uuid; m_id uuid; fm_uid uuid; fm_id uuid; c record; i int; p uuid; pk uuid; en uuid[]; tpl uuid; a uuid; v uuid; o uuid[] := '{}'; vis uuid[] := '{}'; inv uuid; x uuid;
  err text; tried int := 0; z0 jsonb; z jsonb; rq uuid; r jsonb; ctx jsonb; prov uuid; ref text := 'PKT-' || substr(md5(random()::text), 1, 8);
  t0 timestamptz := (((now() at time zone 'Africa/Cairo')::date - 1) + time '02:00') at time zone 'Africa/Cairo'; td date := (now() at time zone 'Africa/Cairo')::date;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select ad.user_id, ad.id into fm_uid, fm_id from public.admins ad where ad.active and ad.user_id is not null and ad.role in ('financial_manager', 'super_admin')
   order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  select ad.user_id, ad.id into m_uid, m_id from public.admins ad where ad.active and ad.user_id is not null and ad.role in ('super_admin', 'general_manager') and ad.id <> fm_id
   order by (ad.role = 'super_admin') desc, ad.id limit 1;
  if ws is null or m_id is null or fm_id is null then insert into _r(step, ok, detail) values ('01 fixture', false, 'no maker / approver'); return; end if;
  perform pg_temp.sign_in(m_uid);
  -- the first doctor + service whose package session the real «تنفيذ» accepts and posts
  for c in select distinct on (sv.id) sv.id svc, pr.id prov, to_jsonb(sv) snap from clinic_reception.doctor_agreements g
             join clinic_reception.providers pr on pr.id = g.provider_id and pr.workspace_id = ws and pr.active
             join clinic_reception.services sv on sv.workspace_id = ws and sv.code = g.service_code and sv.active and sv.price > 0 and sv.department = pr.department
            where g.workspace_id = ws and g.status = 'active' and td between g.valid_from and g.valid_to and g.rate > 0 and jsonb_array_length(coalesce(to_jsonb(sv)->'bom', '[]'::jsonb)) = 0
              and not coalesce((to_jsonb(sv)->>'requires_device')::boolean, false) order by sv.id, pr.id limit 25 loop
    tried := tried + 1; o := '{}'; vis := '{}'; en := '{}'; err := null;
    begin
      insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, ref || '-' || tried, 'مريض تجربة', '0109' || lpad((floor(random() * 10000000))::int::text, 7, '0'), m_id) returning id into p;
      insert into clinic_reception.package_templates(workspace_id, code, version, name, price, visits, validity_days, terms)
      values (ws, ref || '-' || tried, 1, 'باكج تجربة', 300, 3, 90, 'تجربة') returning id into tpl;
      insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, created_by)
      values (ws, p, tpl, 'باكج تجربة', 300, 3, td + 90, 'تجربة', 300, m_id) returning id into pk;
      perform clinic_reception.post(ws, 'package_payment', gen_random_uuid(), 'dry-run', '1112', '2151', 300, jsonb_build_object('patient_id', p, 'package_id', pk));
      for i in 1..3 loop
        insert into clinic_reception.entitlements(package_id, visit_no, service_id, quantity, allocated_value, snapshot) values (pk, i, c.svc, 1, 100, c.snap) returning id into x; en := en || x;
      end loop;
      for i in 1..2 loop
        insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by, package_id, package_visit_no)
        values (ws, p, c.prov, c.svc, t0 + i * interval '30 minutes', t0 + i * interval '30 minutes' + interval '10 minutes', 'unknown', 'arrived', m_id, pk, i) returning id into a;
        insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, a, p, 'open', m_id) returning id into v;
        insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by, entitlement_id) values (ws, v, c.svc, c.prov, 100, c.snap, m_id, en[i]) returning id into x;
        vis := vis || v; o := o || x;
      end loop;
      z0 := pg_temp.pack(ws, pk, p);
      for i in 1..2 loop
        execute 'set local role authenticated';
        perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o[i], 'materials', '[]'::jsonb, 'additional_confirmed', true), gen_random_uuid());
        execute 'reset role';
        -- on live «تنفيذ» is posted at the end of the visit
        if (select status from clinic_reception.visits where id = vis[i]) = 'open' then
          execute 'set local role authenticated';
          perform public.clinic_reception_command(ws, 'visit_close', jsonb_build_object('id', vis[i], 'reason', 'dry-run'), gen_random_uuid());
          execute 'reset role'; end if;
      end loop;
      if (select count(*) from clinic_reception.invoices q where q.order_id = any(o)) <> 2 then raise exception 'not posted'; end if;
      prov := c.prov;
    exception when others then err := sqlerrm; end;
    execute 'reset role';
    exit when err is null;
  end loop;
  if prov is null then insert into _r(step, ok, detail) values ('01 fixture', false, 'no doctor + service accepted «تنفيذ» of ' || tried || ' · last: ' || coalesce(err, 'no active agreement')); return; end if;
  z := pg_temp.pack(ws, pk, p);
  insert into _r(step, ok, detail) values ('01 two sessions done on the package (real «تنفيذ»)', (z->>'used')::numeric = 2 and (z->>'due')::numeric = 0, 'tried ' || tried || ' · ' || z::text);

  -- one session through the accounts' request
  select id into inv from clinic_reception.invoices where order_id = o[1]; err := null;
  ctx := clinic_reception.correction_impact(ws, 'service_void', inv, '{}'::jsonb);
  insert into _r(step, ok, detail) values ('02 the numbers screen: back to the package, no patient credit', (ctx->>'credit')::numeric = 0 and exists (select 1 from jsonb_array_elements(ctx->'lines') l where l->>'key' = 'package' and (l->>'change')::numeric > 0), (ctx->'lines')::text);
  perform pg_temp.sign_in(m_uid); execute 'set local role authenticated';
  begin rq := (public.clinic_reception_command(ws, 'request', jsonb_build_object('kind', 'service_void', 'subject_id', inv, 'amount', 1, 'reason', 'dry-run', 'evidence', 'dry-run'), gen_random_uuid())->>'id')::uuid; exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('03 the request (real command)', rq is not null, coalesce(err, (select payload->'package_return' from clinic_reception.requests where id = rq)::text));
  if rq is null then return; end if;
  -- cancelled package: the approval stops
  update clinic_reception.packages set status = 'frozen' where id = pk; err := null;
  perform pg_temp.sign_in(fm_uid); execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'), gen_random_uuid()); exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('04 cancelled package → stops', err like '%اتلغى%', coalesce(err, 'NOT refused'));
  update clinic_reception.packages set status = 'active' where id = pk; err := null;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'), gen_random_uuid()); exception when others then err := sqlerrm; end;
  execute 'reset role'; z := pg_temp.pack(ws, pk, p);
  insert into _r(step, ok, detail) values ('05 one approval: the session is back, its money is on the package, no patient credit',
    err is null and (z->>'used')::numeric = 1 and (z->>'credit')::numeric = 0 and (z->>'due')::numeric = 0 and (z->>'on_books')::numeric = (z->>'funded')::numeric - (z->>'recognized')::numeric, coalesce(err, z::text));
  insert into _r(step, ok, detail) values ('06 the posting', exists (select 1 from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source = 'service_void_package' and j.source_id = rq and l.account = '2151' and l.credit > 0),
    (select string_agg(j.source || ' ' || l.account || ' ' || (l.debit - l.credit)::numeric(14,2), ', ' order by j.source, l.account) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.source_id = rq));
  insert into _r(step, ok, detail) values ('07 the doctor''s fee of that session is reversed', coalesce((select sum(l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
      where j.source = 'service_void_doctor' and j.source_id = rq and l.account = '2120'), 0) = (select doctor_fee from clinic_reception.orders where id = o[1]), 'fee ' || (select doctor_fee from clinic_reception.orders where id = o[1]));
  err := null; execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'), gen_random_uuid()); exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('08 never twice', err is not null and (select used from clinic_reception.entitlements where id = en[1]) = 0, coalesce(err, 'NOT refused'));

  -- the other session from the sheet «إلغاء واسترداد»
  err := null; r := null; perform pg_temp.sign_in(m_uid); execute 'set local role authenticated';
  begin
    ctx := public.clinic_reception_cancel_refund(ws, 'context', jsonb_build_object('visit_id', vis[2], 'order_ids', jsonb_build_array(o[2])), null);
    r := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[2], 'order_ids', jsonb_build_array(o[2]), 'reason_code', 'wrong_service'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('09 the sheet offers it, no money question, waits for one approval', r->>'status' = 'waiting_approval' and (ctx#>>'{quote,amount}')::numeric = 0, coalesce(err, (ctx->'quote')::text));
  if r is not null then
    select request_id into rq from clinic_reception.cancel_refunds where id = (r->>'id')::uuid;
    perform pg_temp.sign_in(fm_uid); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'dry-run'), gen_random_uuid()); exception when others then err := sqlerrm; end;
    execute 'reset role'; z := pg_temp.pack(ws, pk, p);
    insert into _r(step, ok, detail) values ('10 approved: the package is exactly as before the two sessions', err is null and z = z0, coalesce(err, z::text));
  end if;
  insert into _r(step, ok, detail) values ('11 every entry balances', not exists (select 1 from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.dimensions->>'patient_id' = p::text group by j.id having sum(l.debit) <> sum(l.credit)), '');
end $t$;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.package_return_saved') is null then raise exception 'ملف «رجوع جلسة الباكج» (20261222130000) مش متطبّق'; end if;
  for r in select def from clinic_reception.package_return_saved loop execute r.def; end loop;
end $$;
drop trigger trg_correction_request_package on clinic_reception.requests;
drop function clinic_reception.package_session_request();
drop function clinic_reception.package_session_return(uuid, uuid, uuid, uuid);
drop function clinic_reception.package_session_split(uuid);
drop function clinic_reception.package_price_diff(uuid);
drop table clinic_reception.package_return_saved;
-- <<< rollback <<<

insert into _r(step, ok, detail) select '12 rollback: every function is back to its exact text', count(*) = 0, count(*) || ' different' from (
  select name, h from _md5 except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'ro_inner', 'clinic_reception', 'clinic_finance') and p.prokind = 'f') q;
insert into _r(step, ok, detail) values ('13 rollback: table + helpers gone', to_regclass('clinic_reception.package_return_saved') is null and to_regprocedure('clinic_reception.package_session_split(uuid)') is null, '');
select step, ok, detail from _r order by n;
rollback;

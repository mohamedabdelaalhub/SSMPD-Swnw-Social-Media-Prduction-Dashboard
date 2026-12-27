-- LIVE dry-run of 20261224160000_desk_void_unpaid — everything ROLLS BACK. As postgres. No names, invented amounts.
-- A throwaway cashier with a throwaway drawer and a throwaway finance manager (@invalid.test); every step through the RPC the screen calls.
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_reception.void_direct_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', 'public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)',
      'clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)', 'clinic_reception.correction_request_check()',
      'public.clinic_finance_cancel_refund_review(uuid,text)', 'public.clinic_review_inbox()', 'clinic_reception.due(uuid)',
      'clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

create table clinic_reception.void_direct_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.void_direct_saved_defs enable row level security;
revoke all on clinic_reception.void_direct_saved_defs from public, anon, authenticated;
alter table clinic_reception.cancel_refunds add column direct boolean not null default false, add column payer_amount numeric(14,2) not null default 0;

create function clinic_reception.void_direct_ok(p_order uuid, p_shift uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare hit boolean := false; ok boolean;
begin
  select true into ok
    from clinic_reception.orders o
    join clinic_reception.invoices i on i.order_id = o.id and i.kind = 'service'
    join clinic_reception.shifts s on s.id = p_shift and s.workspace_id = o.workspace_id and s.status = 'open'
    left join clinic_reception.claims c on c.invoice_id = i.id
   where o.id = p_order and o.status = 'completed' and o.entitlement_id is null and i.amount > 0 and i.created_at >= s.opened_at
     and coalesce(i.credit_amount, 0) = 0
     and not exists (select 1 from clinic_reception.allocations a where a.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests r where r.workspace_id = o.workspace_id and r.subject_id = i.id
                       and r.kind in ('credit_note', 'service_void') and r.status in ('pending', 'approved'))
     and case when c.id is null then coalesce(i.payer_amount, 0) = 0
              else c.status = 'ready' and c.paid = 0 and c.contractual = 0 and c.allowance = 0 and c.amount = i.payer_amount
                   and not coalesce(c.snapshot ? 'after_service', false) end;
  if not coalesce(ok, false) then return false; end if;
  if to_regclass('clinic_reception.approval_cases') is not null then
    execute 'select exists (select 1 from clinic_reception.approval_cases a where a.order_id = $1)' into hit using p_order;
    if hit then return false; end if;
  end if;
  if to_regclass('clinic_finance.desk_payout_rx') is not null then
    execute 'select exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts d on d.id = x.payout_id
               join clinic_reception.invoices i on i.id = x.rx_invoice_id where i.order_id = $1 and d.status in (''pending'', ''approved''))' into hit using p_order;
    if hit then return false; end if;
  end if;
  return true;
end $$;
revoke all on function clinic_reception.void_direct_ok(uuid, uuid) from public, anon, authenticated;

-- the correction itself. Called only by the submit of «إلغاء واسترداد», after it wrote its own row.
create function clinic_reception.void_direct_apply(p_id uuid, p_actor uuid, p_shift uuid, p_label text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype; o clinic_reception.orders%rowtype; i clinic_reception.invoices%rowtype; cl clinic_reception.claims%rowtype;
  rq uuid; share numeric; fee numeric; dims jsonb;
begin
  select * into x from clinic_reception.cancel_refunds where id = p_id for update;
  if x.request_id is not null or x.amount <> 0 or cardinality(x.order_ids) <> 1 then raise exception 'العملية دي محتاجة اعتماد' using hint = 'not_allowed'; end if;
  select * into o from clinic_reception.orders where id = x.order_ids[1] and workspace_id = x.workspace_id for update;
  select * into i from clinic_reception.invoices where order_id = o.id and kind = 'service' for update;
  select * into cl from clinic_reception.claims where invoice_id = i.id for update;
  if not clinic_reception.void_direct_ok(o.id, p_shift) then
    raise exception 'الخدمة اتغيّرت من وقت ما فتحت الشاشة — راجعها تاني' using hint = 'amount_changed'; end if;
  share := i.amount - coalesce(i.payer_amount, 0);
  update clinic_reception.cancel_refunds set direct = true, payer_amount = coalesce(i.payer_amount, 0) where id = x.id;
  -- the row above is what lets clinic_reception.correction_request_check accept a claim / a zero share; the amount is set there, not here
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by)
  values (x.workspace_id, 'service_void', i.id, share, jsonb_build_object('kind', 'service_void', 'subject_id', i.id, 'cancel_refund', x.id, 'direct', true,
            'visit_id', x.visit_id, 'appointment_id', x.appointment_id), p_label, 'كارت الزيارة — خدمة اتعملت وما اتحصّلتش', 'approved', p_actor)
  returning id into rq;
  dims := jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id, 'order_id', o.id, 'request_id', rq);
  if share > 0 then
    perform clinic_reception.post(x.workspace_id, 'service_void_ar', rq, 'إلغاء خدمة مدخلة بالخطأ — غير محصل', '4192', '1122', share, dims);
    update clinic_reception.invoices set credit_amount = credit_amount + share where id = i.id;
  end if;
  if cl.id is not null then
    perform clinic_reception.post(x.workspace_id, 'service_void_payer', rq, 'إلغاء خدمة مدخلة بالخطأ — حصة الجهة', '4192', '1123', cl.amount,
      dims || jsonb_build_object('claim_id', cl.id, 'entity_id', cl.entity_id));
    update clinic_reception.claims set contractual = amount, status = 'settled',
           snapshot = snapshot || jsonb_build_object('voided', true, 'void_request', rq) where id = cl.id;
  end if;
  fee := coalesce(o.doctor_fee, 0);
  if fee > 0 then
    perform clinic_reception.post(x.workspace_id, 'service_void_doctor', rq, 'عكس أتعاب خدمة ملغاة', '2120', '5111', fee, dims || jsonb_build_object('provider_id', o.provider_id));
  end if;
  update clinic_reception.orders set status = 'cancelled' where id = o.id;
  update clinic_reception.cancel_refunds set status = 'done', request_id = rq, done_by = p_actor, done_at = now() where id = x.id;
  return rq;
end $$;
revoke all on function clinic_reception.void_direct_apply(uuid, uuid, uuid, text) from public, anon, authenticated;

-- in-place patches of the bodies as they are today: each anchor must be there exactly once, or nothing is applied
do $patch$
declare g record; d text; old text; k text[]; n int;
begin
  for g in select * from (values
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', array[
      array[$a$note text; blocked text;$a$, $b$note text; dok boolean; blocked text;$b$],
      array[$a$        if exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then st := 'blocked';$a$,
            $b$        dok := clinic_reception.void_direct_ok(o.id, rs.id);
        if not dok and exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then st := 'blocked';$b$],
      array[$a$elsif req <= 0 then st := 'blocked';$a$, $b$elsif req <= 0 and not dok then st := 'blocked';$b$],
      array[$a$      closes := n_done = 0 and v.status$a$,
            $b$      if n_done = 1 and amt > 0 and exists (select 1 from clinic_reception.claims c join clinic_reception.invoices z on z.id = c.invoice_id where z.order_id = p_orders[1]) then
        blocked := 'عليها مطالبة لجهة، وللمريض فلوس مدفوعة — كلّم الحسابات'; end if;
      closes := n_done = 0 and v.status$b$],
      array[$a$    q := jsonb_build_object('ok', blocked is null,$a$,
            $b$    q := jsonb_build_object('direct', blocked is null and n_done = 1 and n_free = 0 and amt = 0 and clinic_reception.void_direct_ok(p_orders[1], rs.id),
           'payer_amount', case when n_done = 1 then coalesce((select z.payer_amount from clinic_reception.invoices z where z.order_id = p_orders[1] and z.kind = 'service'), 0) else 0 end,
           'ok', blocked is null,$b$]]),
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)', array[
      array[$a$    amt := (q->>'amount')::numeric;$a$,
            $b$    amt := (q->>'amount')::numeric;
    if (q->>'direct')::boolean and length(coalesce(why, '')) < 5 then raise exception 'اكتب إيه الغلطة اللي بتصلّحها' using hint = 'reason'; end if;$b$],
      array[$a$    if x.performed then
$a$, $b$    if x.performed and (q->>'direct')::boolean then
      r := clinic_reception.void_direct_apply(x.id, me, (s->>'shift_id')::uuid, label);
    elsif x.performed then
$b$]]),
    ('clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)', array[
      array[$a$'performed', x.performed, 'settle', x.settle,$a$, $b$'performed', x.performed, 'direct', x.direct, 'settle', x.settle,$b$]]),
    ('clinic_reception.correction_request_check()', array[
      array[$a$  if exists(select 1 from clinic_reception.claims where invoice_id=i.id) then raise$a$,
            $b$  if not exists(select 1 from clinic_reception.cancel_refunds z where z.id::text=new.payload->>'cancel_refund' and z.direct and z.request_id is null and z.order_ids=array[o.id])
     and exists(select 1 from clinic_reception.claims where invoice_id=i.id) then raise$b$],
      array[$a$  if new.amount<=0 then raise exception 'الخدمة دي اتلغت$a$,
            $b$  if new.amount<=0 and not (new.amount=0 and exists(select 1 from clinic_reception.cancel_refunds z where z.id::text=new.payload->>'cancel_refund' and z.direct and z.request_id is null and z.order_ids=array[o.id]))
     then raise exception 'الخدمة دي اتلغت$b$]]),
    ('public.clinic_finance_cancel_refund_review(uuid,text)', array[
      array[$a$if not found or x.performed or x.settle in ('none', 'credit') then$a$, $b$if not found or ((x.performed or x.settle in ('none', 'credit')) and not x.direct) then$b$]])
    ) v(sig, edits)
  loop
    old := pg_get_functiondef(g.sig::regprocedure); d := old;
    for n in 1..array_length(g.edits, 1) loop
      k := array[g.edits[n][1], g.edits[n][2]];
      if (length(d) - length(replace(d, k[1], ''))) / length(k[1]) <> 1 then
        raise exception 'نقطة الربط % في % اتغيّرت (md5 %)', n, g.sig, md5(old); end if;
      d := replace(d, k[1], k[2]);
    end loop;
    execute d;
    insert into clinic_reception.void_direct_saved_defs(sig, def, new_def) values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_void_direct;
revoke all on function clinic_finance.review_inbox_before_void_direct() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- void_direct wrapper
declare r jsonb := clinic_finance.review_inbox_before_void_direct(); me uuid := public.my_admin_id(); y jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then return r; end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'cancel_refund', 'kind', 'cancel_refund', 'direct', true, 'id', c.id, 'status', c.status,
             'amount', coalesce(q.amount, 0) + c.payer_amount, 'payer_amount', c.payer_amount, 'settle', c.settle, 'reason_code', c.reason_code, 'reason', c.reason_text,
             'over_cap', false, 'at', c.done_at, 'visit_id', c.visit_id, 'by', a.name, 'mine', me in (c.created_by, coalesce(c.done_by, c.created_by)),
             'late', (c.done_at at time zone 'Africa/Cairo')::date < today, 'actions', '["reviewed"]'::jsonb, 'note_required', false,
             'rpc', 'clinic_finance_cancel_refund_review', 'action', 'reviewed') order by c.done_at), '[]'::jsonb)
      into y from clinic_reception.cancel_refunds c join public.admins a on a.id = c.created_by left join clinic_reception.requests q on q.id = c.request_id
     where c.direct and c.status = 'done' and c.reviewed_at is null;
    if jsonb_array_length(y) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(y) e where not (e->>'mine')::boolean;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || y);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 exactly the five named functions changed; the inbox is wrapped',
    (select count(*) from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h and p.proname <> 'review_inbox_before_void_direct') = 5
    and position('void_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) > 0,
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);

-- a performed, uncollected service exactly as «تنفيذ» leaves it: order, invoice, the two entries, and the entity's claim when p_payer > 0
create function pg_temp.done(p_ws uuid, p_pt uuid, p_prov uuid, p_svc uuid, p_by uuid, p_n int, p_payer numeric, out vi uuid, out ord uuid, out inv uuid) language plpgsql as $f$
declare ap uuid; ent uuid; cl uuid; d jsonb; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (p_ws, p_pt, p_prov, p_svc, now() - interval '30 days' + p_n * interval '30 minutes', now() - interval '30 days' + p_n * interval '30 minutes' + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, p_pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (p_ws, vi, p_svc, p_prov, 300, jsonb_build_object('name', 'تجربة — يتلغي', 'price', 300), p_by) returning id into ord;
  update clinic_reception.orders set price = 300, discount = 0, doctor_fee = 60, status = 'completed' where id = ord;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (p_ws, p_pt, vi, ord, 'service', 300, 'تجربة — يتلغي') returning id into inv;
  d := jsonb_build_object('patient_id', p_pt, 'invoice_id', inv, 'order_id', ord, 'provider_id', p_prov);
  perform clinic_reception.post(p_ws, 'service', ord, 'تجربة — يتلغي', '1122', '4110', 300, d); perform clinic_reception.post(p_ws, 'doctor_fee', ord, 'تجربة — يتلغي', '5111', '2120', 60, d);
  if p_payer > 0 then
    insert into clinic_reception.entities(workspace_id, name, kind) values (p_ws, 'جهة تجربة ' || left(gen_random_uuid()::text, 8), 'insurer') returning id into ent;
    insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot) values (p_ws, inv, ent, p_payer, 'DVU', '{}') returning id into cl;
    perform clinic_reception.post(p_ws, 'payer_ar', cl, 'تجربة — يتلغي', '1123', '1122', p_payer, d); update clinic_reception.invoices set payer_amount = p_payer where id = inv;
  end if;
end $f$;
create function pg_temp.left_over(p_inv uuid) returns text language sql as $f$
  select string_agg(q.account || ' ' || q.v, ', ') from (select l.account, sum(l.debit - l.credit) v from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
    where j.dimensions->>'invoice_id' = p_inv::text and l.account in ('1122', '1123', '2150', '2120', '5111') group by 1 having sum(l.debit - l.credit) <> 0) q $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; g uuid; i int; acct text; s1 uuid; r1 uuid;
  svc uuid; prov uuid; pt uuid; a record; b record; c record; f record; tok uuid := gen_random_uuid(); fix1 uuid; v jsonb; w jsonb; x jsonb; y jsonb; n int; m int; cash numeric;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  canc constant text := 'select public.clinic_reception_cancel_refund($4, $1, $2, $3)';
  revw constant text := 'select public.clinic_finance_cancel_refund_review(($2->>''id'')::uuid, $1) where $3 is null and $4 is null';
  inbox constant text := 'select public.clinic_review_inbox() where $1 is null and $2 is null and $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dvu-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dvu-' || left(u::text, 8) || '@invalid.test', 'تجربة إلغاء ' || i || ' (rollback)', (array['reception', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i = 1 then array['view', 'book', 'collect'] else array['view'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, false) on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) values (who[2], br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'DVU dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'DVU dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = reg; select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  at := 'cash';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DVU-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', who[1]) returning id into pt;
  at := 'fixture'; perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = who[1]), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = who[1]), true);
  select * into a from pg_temp.done(ws, pt, prov, svc, who[1], 1, 0); select * into b from pg_temp.done(ws, pt, prov, svc, who[1], 2, 240);
  select * into c from pg_temp.done(ws, pt, prov, svc, who[1], 3, 300); select * into f from pg_temp.done(ws, pt, prov, svc, who[1], 4, 0);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  cash := clinic_finance.shift_cash(s1);

  at := '2 plain';
  v := pg_temp.rpc(who[1], canc, 'context', jsonb_build_object('visit_id', a.vi, 'order_ids', jsonb_build_array(a.ord)), null, ws);
  w := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', a.vi, 'order_ids', jsonb_build_array(a.ord), 'settle', 'none', 'reason_code', 'wrong_service'), gen_random_uuid(), ws);
  x := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', a.vi, 'order_ids', jsonb_build_array(a.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'سجّلت خدمة غلط'), tok, ws); fix1 := (x->>'id')::uuid;
  y := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', a.vi, 'order_ids', jsonb_build_array(a.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'سجّلت خدمة غلط'), tok, ws);
  res := res || jsonb_build_array(jsonb_build_array('2 performed, not collected: refused without a written reason, then cancelled at once; pressed twice = once; nothing left on the books',
    (v#>>'{quote,direct}')::boolean and w->>'hint' = 'reason' and x->>'status' = 'done' and coalesce((y->>'replayed')::boolean, false) and pg_temp.left_over(a.inv) is null and clinic_reception.due(a.inv) = 0
    and (select status from clinic_reception.orders where id = a.ord) = 'cancelled' and clinic_finance.shift_cash(s1) = cash, concat_ws(' / ', v->>'error', (v->'quote')::text, w->>'error', x->>'error', y->>'error', pg_temp.left_over(a.inv))));
  at := '3 entity';
  v := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', b.vi, 'order_ids', jsonb_build_array(b.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'الجهة غلط'), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', c.vi, 'order_ids', jsonb_build_array(c.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'الجهة غلط'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('3 with an entity (patient 60 + entity 240, then entity 300 alone): claim, receivable and doctor fee all back to zero',
    v->>'status' = 'done' and w->>'status' = 'done' and pg_temp.left_over(b.inv) is null and pg_temp.left_over(c.inv) is null
    and (select count(*) from clinic_reception.claims z where z.invoice_id in (b.inv, c.inv) and z.status = 'settled' and z.contractual = z.amount) = 2, concat_ws(' / ', v->>'error', w->>'error', pg_temp.left_over(b.inv), pg_temp.left_over(c.inv))));
  at := '4 collected';
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', f.inv, 'method', 'cash', 'amount', '100', 'reference', 'DVU-1', 'shift_id', r1), gen_random_uuid(), ws); if v ? 'error' then raise exception 'collect: %', v->>'error'; end if;
  w := pg_temp.rpc(who[1], canc, 'context', jsonb_build_object('visit_id', f.vi, 'order_ids', jsonb_build_array(f.ord)), null, ws);
  x := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', f.vi, 'order_ids', jsonb_build_array(f.ord), 'settle', 'cash', 'reason_code', 'other', 'reason_text', 'المريض عايز فلوسه'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('4 performed AND collected: still waits for a second person, the money stays in the drawer', not (w#>>'{quote,direct}')::boolean and x->>'status' = 'waiting_approval'
    and clinic_finance.shift_cash(s1) = cash + 100, concat_ws(' / ', w->>'error', x->>'error', x->>'status')));
  at := '5 review';
  v := pg_temp.rpc(who[2], inbox, null, null, null); select count(*), count(*) filter (where (e->>'mine')::boolean) into n, m from jsonb_array_elements(v->'requests') e where e->>'source' = 'cancel_refund' and (e->>'direct')::boolean and e->>'visit_id' in (a.vi::text, b.vi::text, c.vi::text);
  w := pg_temp.rpc(who[1], revw, 'راجعت', jsonb_build_object('id', fix1), null); x := pg_temp.rpc(who[2], revw, 'راجعت', jsonb_build_object('id', fix1), null); y := pg_temp.rpc(who[2], inbox, null, null, null);
  res := res || jsonb_build_array(jsonb_build_array('5 the finance manager sees the three; the cashier cannot review his own; reviewed → gone from the list', n = 3 and m = 0 and w ? 'error' and x->>'status' = 'reviewed'
    and not exists (select 1 from jsonb_array_elements(y->'requests') e where e->>'id' = fix1::text), concat_ws(' / ', v->>'error', n, w->>'error', x->>'error')));
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('6 every entry balances', n = 0, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
  delete from clinic_reception.cancel_refunds where created_by = who[1];
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.void_direct_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.cancel_refunds where direct and reviewed_at is null) then raise exception 'فيه تصليحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('void_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_reception.void_direct_saved_defs) <> 5 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.void_direct_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_void_direct() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function clinic_reception.void_direct_apply(uuid, uuid, uuid, text);
  drop function clinic_reception.void_direct_ok(uuid, uuid);
  drop table clinic_reception.void_direct_saved_defs;
  alter table clinic_reception.cancel_refunds drop column direct, drop column payer_amount;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '7 the rollback file puts every function back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
select step, ok, detail from _r order by n;
rollback;

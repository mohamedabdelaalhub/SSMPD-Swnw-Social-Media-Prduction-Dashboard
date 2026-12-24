-- LIVE dry-run of 20261224170000_desk_source_fix — everything ROLLS BACK. As postgres. No names, invented amounts.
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
  if to_regclass('clinic_reception.source_direct_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.clinic_reception_source_fix(uuid,text,jsonb)', 'clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)',
      'clinic_reception.source_fix_gate()', 'clinic_reception.reception_only()', 'public.clinic_review_inbox()'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
  if to_regprocedure('ro_inner.clinic_reception_source_fix(uuid,text,jsonb)') is not null then raise exception 'جسم «تصحيح المصدر» في ro_inner — راجع الملف'; end if;
end $$;

create table clinic_reception.source_direct_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.source_direct_saved_defs enable row level security;
revoke all on clinic_reception.source_direct_saved_defs from public, anon, authenticated;
alter table clinic_reception.source_fixes add column direct boolean not null default false, add column reviewed_by uuid references public.admins(id),
  add column reviewed_at timestamptz, add column review_note text, add column fee_before numeric(14,2), add column fee_after numeric(14,2),
  add constraint source_fixes_direct_reviewer check (not direct or reviewed_by is distinct from requested_by);
create index source_fixes_direct_open on clinic_reception.source_fixes(decided_at) where direct and reviewed_at is null;

create function clinic_reception.source_direct_ok(p_appointment uuid, p_actor uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_actor is not null and exists (select 1 from clinic_reception.visits v join clinic_reception.shifts s on s.workspace_id = v.workspace_id
    where v.appointment_id = p_appointment and s.cashier_id = p_actor and s.status = 'open' and v.opened_at >= s.opened_at)
$$;
revoke all on function clinic_reception.source_direct_ok(uuid, uuid) from public, anon, authenticated;

do $patch$
declare g record; old text; d text; i int; n int;
begin
  for g in select * from (values
    ('clinic_reception.source_fix_gate()', array[
      $a$  if clinic_reception.reception_only() then$a$,
      $b$  new.direct := clinic_reception.reception_only() and clinic_reception.source_direct_ok(new.appointment_id, new.requested_by);
  if clinic_reception.reception_only() and not new.direct then$b$]),
    ('clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)', array[
      $a$      if not clinic_finance.allowed('review') then raise$a$, $b$      if not fx.direct and not clinic_finance.allowed('review') then raise$b$,
      $a$      if fx.requested_by = me then raise$a$, $b$      if not fx.direct and fx.requested_by = me then raise$b$,
      $a$'source_fix_' || case p_action when 'approve' then 'approved'$a$, $b$'source_fix_' || case p_action when 'approve' then case when fx.direct then 'direct' else 'approved' end$b$])) v(sig, p) loop
    old := pg_get_functiondef(g.sig::regprocedure); d := old;
    for i in 1 .. array_length(g.p, 1) / 2 loop
      n := (length(d) - length(replace(d, g.p[2 * i - 1], ''))) / length(g.p[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, g.sig, n; end if;
      d := replace(d, g.p[2 * i - 1], g.p[2 * i]);
    end loop;
    execute d;
    insert into clinic_reception.source_direct_saved_defs(sig, def, new_def) values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

alter function public.clinic_reception_source_fix(uuid, text, jsonb) rename to source_fix_before_direct;
alter function public.source_fix_before_direct(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.source_fix_before_direct(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_source_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- source_direct wrapper
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid := p_workspace; r jsonb; q jsonb; fee jsonb; fx clinic_reception.source_fixes%rowtype;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_action = 'direct_check' then
    if ws is null then select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1; end if;
    perform clinic_reception.access(ws, 'book');
    return jsonb_build_object('direct', clinic_reception.reception_only() and exists (select 1 from clinic_reception.appointments a
      where a.id = nullif(p->>'appointment_id', '')::uuid and a.workspace_id = ws) and clinic_reception.source_direct_ok(nullif(p->>'appointment_id', '')::uuid, me));
  elsif p_action = 'direct_review' then
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then
      raise exception 'المراجعة للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
    select * into fx from clinic_reception.source_fixes x where x.id = nullif(p->>'id', '')::uuid and x.direct and x.status = 'approved' for update;
    if not found then raise exception 'التصحيح ده مش موجود'; end if;
    if fx.requested_by = me then raise exception 'اللي عمل التصحيح ما يراجعوش' using errcode = '42501'; end if;
    if fx.reviewed_at is null then
      update clinic_reception.source_fixes x set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 300) where x.id = fx.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (fx.workspace_id, me, 'source_fix_direct_reviewed', fx.appointment_id, jsonb_build_object('request', fx.id));
    end if;
    return jsonb_build_object('id', fx.id, 'reviewed', true);
  end if;
  r := clinic_reception.source_fix_before_direct(p_workspace, p_action, p);
  if p_action is distinct from 'request' then return r; end if;
  select * into fx from clinic_reception.source_fixes x where x.id = nullif(r->>'id', '')::uuid;
  if not found or not fx.direct then return r; end if;
  if length(btrim(coalesce(p->>'reason', ''))) < 5 then raise exception 'اكتب إيه الغلطة اللي بتصلّحها' using hint = 'reason'; end if;
  begin
    q := clinic_reception.source_fix_before_direct(fx.workspace_id, 'approve', jsonb_build_object('id', fx.id));
    if q->>'status' is distinct from 'approved' then raise exception 'التصحيح ما اتسجلش — كلّم الحسابات'; end if;
    -- a fee that would move is not corrected here: everything above is undone (this block only) and the row waits for an approval
    select jsonb_build_object('old_fee', sum(z.old_fee), 'new_fee', sum(z.new_fee)) into fee from clinic_reception.source_fix_fees z where z.fix_id = fx.id having count(*) > 0;
    if fee is not null then raise exception 'fee' using errcode = 'SDFEE'; end if;
  exception when sqlstate 'SDFEE' then
    update clinic_reception.source_fixes x set direct = false, fee_before = (fee->>'old_fee')::numeric, fee_after = (fee->>'new_fee')::numeric where x.id = fx.id;
    return r || fee || jsonb_build_object('status', 'pending', 'direct', false);
  end;
  update clinic_reception.source_fixes x set decided_by = null where x.id = fx.id;   -- nobody is named as an approver
  return q || jsonb_build_object('direct', true);
end $$;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_source_direct;
revoke all on function clinic_finance.review_inbox_before_source_direct() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- source_direct wrapper
declare r jsonb := clinic_finance.review_inbox_before_source_direct(); me uuid := public.my_admin_id(); y jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then return r; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) e where e->>'source' = 'source_fix') then
      select jsonb_set(r, '{requests}', jsonb_agg(case when x.fee_before is null then e else e || jsonb_build_object('old_fee', x.fee_before, 'new_fee', x.fee_after) end order by o)) into r
        from jsonb_array_elements(r->'requests') with ordinality q(e, o)
        left join clinic_reception.source_fixes x on e->>'source' = 'source_fix' and x.id::text = e->>'id';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'source_fix_direct', 'kind', 'source_fix_direct', 'workspace_id', x.workspace_id, 'id', x.id, 'status', 'done',
             'amount', 0, 'from', x.old_source, 'to', x.new_source, 'from_label', clinic_reception.source_fix_label(x.old_source), 'to_label', clinic_reception.source_fix_label(x.new_source),
             'reason', x.reason, 'at', x.decided_at, 'visit_id', x.visit_id, 'visit_no', v.visit_no,
             'by', coalesce(nullif(trim(a.name), ''), 'الاستقبال'), 'mine', x.requested_by = me, 'late', (x.decided_at at time zone 'Africa/Cairo')::date < today,
             'actions', '["reviewed"]'::jsonb, 'note_required', false, 'rpc', 'clinic_reception_source_fix', 'action', 'direct_review') order by x.decided_at), '[]'::jsonb)
      into y from clinic_reception.source_fixes x join public.admins a on a.id = x.requested_by left join clinic_reception.visits v on v.id = x.visit_id
     where x.direct and x.status = 'approved' and x.reviewed_at is null;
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

insert into _r(step, ok, detail) select '1 exactly the two named functions changed; the RPC and the inbox are wrapped',
    (select count(*) from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h and p.proname not in ('review_inbox_before_source_direct', 'source_fix_before_direct')) = 2
    and position('source_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) > 0 and position('source_direct wrapper' in pg_get_functiondef('public.clinic_reception_source_fix(uuid,text,jsonb)'::regprocedure)) > 0,
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);

-- a performed service booked «حجز تليفون», with a 20% doctor's fee, exactly as «تنفيذ» leaves it
create function pg_temp.done(p_ws uuid, p_pt uuid, p_prov uuid, p_svc uuid, p_by uuid, p_ag uuid, p_n int, p_opened timestamptz, out ap uuid, out vi uuid, out ord uuid, out inv uuid) language plpgsql as $f$
declare d jsonb; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
    values (p_ws, p_pt, p_prov, p_svc, now() - interval '20 days' + p_n * interval '30 minutes', now() - interval '20 days' + p_n * interval '30 minutes' + interval '10 minutes', 'completed', 'phone', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, p_pt, 'open', p_by, p_opened) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (p_ws, vi, p_svc, p_prov, 300, jsonb_build_object('name', 'تجربة — مصدر', 'price', 300), p_by) returning id into ord;
  update clinic_reception.orders set price = 300, discount = 0, net_revenue = 300, doctor_fee = 60, agreement_id = p_ag, status = 'completed' where id = ord;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (p_ws, p_pt, vi, ord, 'service', 300, 'تجربة — مصدر') returning id into inv;
  d := jsonb_build_object('patient_id', p_pt, 'invoice_id', inv, 'order_id', ord, 'provider_id', p_prov);
  perform clinic_reception.post(p_ws, 'service', ord, 'تجربة — مصدر', '1122', '4110', 300, d); perform clinic_reception.post(p_ws, 'doctor_fee', ord, 'تجربة — مصدر', '5111', '2120', 60, d);
end $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; g uuid; i int; acct text; s1 uuid; r1 uuid;
  svc uuid; prov uuid; pt uuid; ag uuid; a record; b record; c record; f1 uuid; f2 uuid; v jsonb; w jsonb; x jsonb; y jsonb; n int; m int; cash numeric; fee numeric; pct numeric; plat text;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  fix_ constant text := 'select public.clinic_reception_source_fix($4, $1, $2) where $3 is null';
  inbox constant text := 'select public.clinic_review_inbox() where $1 is null and $2 is null and $3 is null and $4 is null';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dsf-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dsf-' || left(u::text, 8) || '@invalid.test', 'تجربة مصدر ' || i || ' (rollback)', (array['reception', 'financial_manager'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i = 1 then array['view', 'book', 'collect'] else array['view'] end) on conflict do nothing;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, false) on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) values (who[2], br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'DSF dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'DSF dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = reg; select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  at := 'cash';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by (clinic_reception.consult_kind(s.name) = 'K') desc nulls last, s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DSF-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — مصدر', '', who[1]) returning id into pt;
  insert into clinic_reception.doctor_agreements(workspace_id, provider_id, service_code, rate, valid_from, valid_to, reference, status, created_by)
    values (ws, prov, 'DSF', 20, date '2026-01-01', date '2030-01-01', 'DSF', 'active', who[2]) returning id into ag;
  at := 'fixture'; perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = who[1]), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = who[1]), true);
  select * into a from pg_temp.done(ws, pt, prov, svc, who[1], ag, 1, now()); select * into b from pg_temp.done(ws, pt, prov, svc, who[1], ag, 2, now() - interval '1 day'); select * into c from pg_temp.done(ws, pt, prov, svc, who[1], ag, 3, now());
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  cash := clinic_finance.shift_cash(s1);

  at := '2 same fee';
  v := pg_temp.rpc(who[1], fix_, 'direct_check', jsonb_build_object('appointment_id', a.ap), null, ws);
  w := pg_temp.rpc(who[1], fix_, 'request', jsonb_build_object('appointment_id', a.ap, 'source', 'facebook', 'reason', 'غلط'), null, ws);
  x := pg_temp.rpc(who[1], fix_, 'request', jsonb_build_object('appointment_id', a.ap, 'source', 'facebook', 'reason', 'المريض جه من فيسبوك'), null, ws); f1 := (x->>'id')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('2 same shift, same fee: a short reason is refused, then corrected at once; doctor and drawer do not move',
    (v->>'direct')::boolean and w->>'hint' = 'reason' and x->>'status' = 'approved' and (x->>'direct')::boolean and (select source from clinic_reception.appointments where id = a.ap) = 'facebook'
    and (select doctor_fee from clinic_reception.orders where id = a.ord) = 60 and -clinic_reception.balance(ws, '2120', 'provider_id', prov::text) = 180 and clinic_finance.shift_cash(s1) = cash
    and (select decided_by is null and direct from clinic_reception.source_fixes where id = f1), concat_ws(' / ', v->>'error', w->>'error', x->>'error')));
  at := '3 fee changes';
  select q.key, q.percent into plat, pct from clinic_finance.month_end_parties q where q.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret') and q.percent > 0 order by q.key = 'vezeeta' desc limit 1;
  if plat is null then raise exception 'no platform with a percent: step 3 cannot run'; end if;
  v := pg_temp.rpc(who[1], fix_, 'request', jsonb_build_object('appointment_id', c.ap, 'source', plat, 'reason', 'المريض حجز من منصة'), null, ws); f2 := (v->>'id')::uuid;
  w := pg_temp.rpc(who[1], fix_, 'approve', jsonb_build_object('id', f2), null, ws);
  select o.doctor_fee into fee from clinic_reception.orders o where o.id = c.ord;
  y := pg_temp.rpc(who[2], inbox, null, null, null);
  x := pg_temp.rpc(who[2], fix_, 'approve', jsonb_build_object('id', f2), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('3 the fee would change: a request with both figures, nothing moved, not his to approve; the finance manager approves and the fee follows',
    v->>'status' = 'pending' and (v->>'old_fee')::numeric = 60 and (v->>'new_fee')::numeric = round((300 - round(300 * pct / 100, 2)) * 0.2, 2) and w ? 'error' and fee = 60
    and exists (select 1 from jsonb_array_elements(y->'requests') e where e->>'id' = f2::text and (e->>'old_fee')::numeric = 60 and e ? 'new_fee')
    and x->>'status' = 'approved' and (select doctor_fee from clinic_reception.orders where id = c.ord) = (v->>'new_fee')::numeric and clinic_finance.shift_cash(s1) = cash,
    concat_ws(' / ', v->>'error', w->>'error', x->>'error', plat || ' ' || pct || '%', 'fee ' || coalesce(v->>'old_fee', '-') || ' -> ' || coalesce(v->>'new_fee', '-'))));
  at := '4 other shift';
  v := pg_temp.rpc(who[1], fix_, 'direct_check', jsonb_build_object('appointment_id', b.ap), null, ws);
  w := pg_temp.rpc(who[1], fix_, 'request', jsonb_build_object('appointment_id', b.ap, 'source', 'vezeeta', 'reason', 'المريض حجز من فيزيتا'), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('4 a visit of an earlier shift: refused as before, nothing changes', not (v->>'direct')::boolean and w->>'hint' = 'correction_by_accounts'
    and (select source from clinic_reception.appointments where id = b.ap) = 'phone' and not exists (select 1 from clinic_reception.source_fixes where appointment_id = b.ap), concat_ws(' / ', v->>'error', w->>'error')));
  at := '5 review';
  v := pg_temp.rpc(who[2], inbox, null, null, null); select count(*), count(*) filter (where (e->>'mine')::boolean) into n, m from jsonb_array_elements(v->'requests') e where e->>'source' = 'source_fix_direct' and e->>'id' = f1::text;
  w := pg_temp.rpc(who[1], fix_, 'direct_review', jsonb_build_object('id', f1), null, ws); x := pg_temp.rpc(who[2], fix_, 'direct_review', jsonb_build_object('id', f1), null, ws); y := pg_temp.rpc(who[2], inbox, null, null, null);
  res := res || jsonb_build_array(jsonb_build_array('5 the finance manager sees it; the cashier cannot review his own; reviewed → gone from the list', n = 1 and m = 0 and w ? 'error' and coalesce((x->>'reviewed')::boolean, false)
    and not exists (select 1 from jsonb_array_elements(y->'requests') e where e->>'id' = f1::text), concat_ws(' / ', v->>'error', n, w->>'error', x->>'error')));
  select count(*) into n from (select j.id from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.actor_id = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('6 every entry balances', n = 0, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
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
  if to_regclass('clinic_reception.source_direct_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.source_fixes where direct and reviewed_at is null) then raise exception 'فيه تصحيحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('source_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0
     or position('source_direct wrapper' in pg_get_functiondef('public.clinic_reception_source_fix(uuid,text,jsonb)'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق الملف ده — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_reception.source_direct_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.source_direct_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_source_direct() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function public.clinic_reception_source_fix(uuid, text, jsonb);
  alter function clinic_reception.source_fix_before_direct(uuid, text, jsonb) rename to clinic_reception_source_fix;
  alter function clinic_reception.clinic_reception_source_fix(uuid, text, jsonb) set schema public;
  revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
  grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;
  drop function clinic_reception.source_direct_ok(uuid, uuid);
  drop table clinic_reception.source_direct_saved_defs;
  alter table clinic_reception.source_fixes drop constraint source_fixes_direct_reviewer, drop column direct, drop column reviewed_by, drop column reviewed_at, drop column review_note, drop column fee_before, drop column fee_after;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '7 the rollback file puts every function back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
select step, ok, detail from _r order by n;
rollback;

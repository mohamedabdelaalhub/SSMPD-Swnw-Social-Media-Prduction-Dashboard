-- Live dry-run of 20261214230000_spend_approval_over_1000 — ONE transaction ending in ROLLBACK (nothing kept, no money moves).
-- ISOLATED fixtures made inside the transaction: two throwaway asset accounts, two throwaway collection registers under the main register
-- (one made «intermediate»), each with its OWN open finance shift: the drawer for the plain reception member, the intermediate one for a
-- second admin with no review role (a general manager only if none exists — live has one plain reception member); neither has a shift
-- other than reviewed ones. 10,000 cash on each shift posted through the real clinic_finance.post() (the intermediate one only after the
-- float check, which needs a shift whose cash cannot pay); the active drawer float topped up by 5,000 inside the transaction. Real roles: the plain reception member + the second cashier (spend /
-- cancel / refused approval), the financial manager (approve / reject / inbox / refused threshold) and the super admin (approve through
-- the existing clinic_finance_review_request / change the threshold). Ids are read as postgres BEFORE any authenticated call; RPCs run
-- under role authenticated with the person's JWT; every expected value comes from the system's own functions (threshold, cash_limit,
-- register account). Output: one table + «999 all checks». Ids / counts / amounts only.
begin;
set local statement_timeout = '180s';
create temp table sa_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table sa_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.sa_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', case when u is null then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true);
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true); end $f$;
-- one RPC call as that person (role authenticated), result or «ERR <sqlstate> <message>»
create function pg_temp.sa_rpc(u uuid, fn text, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform pg_temp.sa_as(u); perform set_config('role', 'authenticated', true);
  if fn = 'expense' then r := public.clinic_finance_shift_expense(a, p);
  elsif fn = 'approval' then r := public.clinic_finance_spend_approval(a, p);
  elsif fn = 'generic' then r := to_jsonb(public.clinic_finance_review_request((p->>'id')::uuid, (p->>'approve')::boolean, p->>'note'));
  elsif fn = 'inbox' then r := public.clinic_review_inbox();
  elsif fn = 'float' then r := public.clinic_finance_drawer_float(a, p, gen_random_uuid());
  else raise exception 'unknown helper %', fn; end if;
  perform set_config('role', 'postgres', true); perform pg_temp.sa_as(null);
  return coalesce(r, 'null'::jsonb);
exception when others then
  perform set_config('role', 'postgres', true); perform pg_temp.sa_as(null);
  return jsonb_build_object('err', sqlstate || ' ' || left(sqlerrm, 160)); end $f$;
create function pg_temp.sa_spend(u uuid, sh uuid, amt numeric) returns jsonb language sql as $f$
  select pg_temp.sa_rpc(u, 'expense', 'spend', jsonb_build_object('shift_id', sh, 'item', 'cleaning', 'amount', amt,
    'reason', 'تجربة اعتماد صرف — تتلغي', 'receipt_path', u::text || '/sa-dry-run.jpg', 'token', gen_random_uuid())) $f$;
create function pg_temp.sa_lines(p_src uuid) returns text language sql as $f$
  select coalesce(string_agg(e.source || ':' || l.account || ':' || trim_scale(l.debit)::text || ':' || trim_scale(l.credit)::text, ' | ' order by l.debit desc, l.account), '')
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source_id = p_src $f$;
create function pg_temp.sa_shape(p_src uuid) returns text language sql as $f$
  select coalesce(string_agg(e.source || ':' || l.account || ':' || case when l.debit > 0 then 'D' else 'C' end, ' | ' order by l.debit desc, l.account), '')
    from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source_id = p_src $f$;
do $pre$
declare ca uuid; cu uuid; cb uuid; bu uuid; fm uuid; fu uuid; sp uuid; su uuid; mainr uuid; br uuid; a1 text; a2 text; rr uuid; ri uuid;
  sr uuid; si uuid; x jsonb;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role, no open / unreviewed shift
  select xr_a.id, xr_a.user_id into ca, cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status <> 'reviewed')
   order by xr_a.created_at, xr_a.id limit 1;
  -- second cashier (owner of the throwaway intermediate register): live has only ONE plain reception member, so take any active signed-in
  -- admin without a review role (role or extra role) and without an open / unreviewed shift; failing that, a general manager. It is
  -- never asked to approve its own spend's checker role: check 15 proves maker ≠ checker on its own request.
  select xr_a.id, xr_a.user_id into cb, bu from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.id <> ca
     and xr_a.role not in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner')
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status <> 'reviewed')
   order by (xr_a.role = 'reception') desc, xr_a.created_at, xr_a.id limit 1;
  if cb is null then
    select xr_a.id, xr_a.user_id into cb, bu from public.admins xr_a
     where xr_a.active and xr_a.user_id is not null and xr_a.id <> ca and xr_a.role = 'general_manager'
       and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status <> 'reviewed')
     order by xr_a.created_at, xr_a.id limit 1;
  end if;
  select xr_a.id, xr_a.user_id into fm, fu from public.admins xr_a
   where xr_a.active and xr_a.role = 'financial_manager' and xr_a.user_id is not null and xr_a.id is distinct from cb order by xr_a.created_at, xr_a.id limit 1;
  select xr_a.id, xr_a.user_id into sp, su from public.admins xr_a
   where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null and xr_a.id is distinct from fm and xr_a.id is distinct from cb order by xr_a.created_at, xr_a.id limit 1;
  select xr_r.id, xr_r.branch_id into mainr, br from clinic_finance.registers xr_r where xr_r.treasury_kind = 'main' order by xr_r.created_at limit 1;
  insert into sa_res(chk, ok, detail) values ('00 fixture people + main register', ca is not null and cb is not null and fm is not null and sp is not null and mainr is not null,
    coalesce(left(ca::text, 8), '-') || ' / ' || coalesce(left(cb::text, 8), '-') || ' / fm ' || coalesce(left(fm::text, 8), '-') || ' / sa ' || coalesce(left(sp::text, 8), '-'));
  if ca is null or cb is null or fm is null or sp is null or mainr is null then return; end if;
  a1 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); a2 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
  insert into clinic_finance.accounts(code, name, kind) values (a1, 'تجربة درج اعتماد صرف — يتلغي', 'asset'), (a2, 'تجربة خزينة وسيطة اعتماد صرف — يتلغي', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (a1, false, true), (a2, false, true);
  insert into clinic_finance.registers(name, petty_limit, created_by, branch_id, treasury_kind, account_code, assigned_to, parent_register_id, shift_expense_allowance, shift_expense_max)
  values ('تجربة درج اعتماد صرف — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, br, 'collection', a1, ca, mainr, 10000, 2000) returning id into rr;
  insert into clinic_finance.registers(name, petty_limit, created_by, branch_id, treasury_kind, account_code, assigned_to, parent_register_id, shift_expense_allowance, shift_expense_max)
  values ('تجربة خزينة وسيطة اعتماد صرف — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, br, 'collection', a2, cb, mainr, 10000, 2000) returning id into ri;
  insert into clinic_finance.intermediate_registers(register_id) values (ri);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, branch_id) values (rr, ca, gen_random_uuid(), 0, br) returning id into sr;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, branch_id) values (ri, cb, gen_random_uuid(), 0, br) returning id into si;
  -- 10,000 collected on each throwaway shift, through the real post() as its cashier
  perform pg_temp.sa_as(cu); perform clinic_finance.post('collection', gen_random_uuid(), 'تجربة تحصيل — يتلغي', sr, '1111', '4110', 10000);
  perform pg_temp.sa_as(null);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', cu::text || '/sa-dry-run.jpg'), ('shift-expense-receipts', bu::text || '/sa-dry-run.jpg');
  insert into sa_res(chk, ok, detail) select '01 proven cash 10000 on the drawer shift, 0 on the intermediate one (funded after the float check)',
    clinic_finance.cash_limit(sr) = 10000 and clinic_finance.cash_limit(si) = 0, clinic_finance.cash_limit(sr) || ' / ' || clinic_finance.cash_limit(si);
  insert into sa_ctx values ('ca', ca), ('cu', cu), ('cb', cb), ('bu', bu), ('fm', fm), ('fu', fu), ('sp', sp), ('su', su), ('sr', sr), ('si', si), ('rr', rr), ('ri', ri);
  x := pg_temp.sa_spend(cu, sr, 1500);
  insert into sa_res(chk, ok, detail) values ('02 before: 1500 leaves the drawer at once (approved + posted, no approval)',
    x->>'err' is null and exists (select 1 from clinic_finance.requests xq where xq.id = (x->>'id')::uuid and xq.status = 'approved')
    and pg_temp.sa_lines((x->>'id')::uuid) <> '', coalesce(x->>'err', pg_temp.sa_lines((x->>'id')::uuid)));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regclass('clinic_finance.open_expense_saved_defs') is null
     or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('public.clinic_finance_review_request(uuid,boolean,text)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_finance_drawer_float(text,jsonb,uuid)') is null or to_regclass('clinic_finance.float_moves') is null
     or to_regprocedure('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_pharmacy_review(uuid,text,jsonb)') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'طبّق مصروفات الوردية والخزينة الوسيطة المفتوحة (20261213930000) وعهدة الدرج ومشتريات الصيدليات وصندوق المراجعة الأول'; end if;
  if to_regclass('clinic_finance.spend_approval_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.clinic_finance_review_request(uuid,boolean,text)') is not null
     or to_regprocedure('clinic_finance.review_request_before_spend_approval(uuid,boolean,text)') is not null
     or to_regprocedure('clinic_finance.clinic_review_inbox()') is not null
     or to_regprocedure('clinic_finance.review_inbox_before_spend_approval()') is not null then
    raise exception 'اسم الدالة المحفوظة مستخدم قبل كده — راجع قبل التطبيق'; end if;
end $$;

create table clinic_finance.spend_approval_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.spend_approval_saved_defs enable row level security;
revoke all on clinic_finance.spend_approval_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the one setting + who it applies to
create table clinic_finance.spend_approval_settings(
  id boolean primary key default true check (id),
  threshold numeric(14,2) not null default 1000 check (threshold > 0 and threshold <= 1000000),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
insert into clinic_finance.spend_approval_settings(id) values (true);
alter table clinic_finance.spend_approval_settings enable row level security;
revoke all on clinic_finance.spend_approval_settings from public, anon, authenticated;

create function clinic_finance.spend_approval_threshold() returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce((select threshold from clinic_finance.spend_approval_settings where id), 1000)
$$;
-- a main-treasury shift, or a spend made by a financial manager / accountant → 0 (every spend needs another person); a cashier → the setting
create function clinic_finance.spend_threshold_for(p_shift uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select case when coalesce(public.has_role('financial_manager'), false) or coalesce(public.has_role('accountant'), false)
                or exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                            where s.id = p_shift and (r.treasury_kind = 'main' or s.is_main))
              then 0::numeric else clinic_finance.spend_approval_threshold() end
$$;
-- no per-spend max / shift allowance: the intermediate register (20261213930000) and now the main treasury
create function clinic_finance.spend_open_limits(p_shift uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select clinic_finance.intermediate_register_of(p_shift) is not null
      or exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                  where s.id = p_shift and (r.treasury_kind = 'main' or s.is_main))
$$;
create function clinic_finance.shift_expense_pending(p_shift uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(sum(amount), 0) from clinic_finance.requests where shift_id = p_shift and payload->>'source' = 'shift_allowance' and status = 'pending'
$$;
revoke all on function clinic_finance.spend_approval_threshold(), clinic_finance.spend_threshold_for(uuid), clinic_finance.spend_open_limits(uuid),
  clinic_finance.shift_expense_pending(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ in-place anchored patches
do $$
declare d text; p text; i int; n int; k int; sigs text[] := array['public.clinic_finance_shift_expense(text,jsonb)',
    'public.clinic_finance_drawer_float(text,jsonb,uuid)', 'public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)',
    'public.clinic_reception_pharmacy_review(uuid,text,jsonb)'];
  pairs text[][]; se text[][]; fl text[][]; pb text[][]; pr text[][];
begin
  se := array[
    array[$a$why text; f date; t date;$a$,
          $b$why text; f date; t date; thr numeric := clinic_finance.spend_approval_threshold();$b$],
    array[$a$'open_limits', clinic_finance.intermediate_register_of(sh.id) is not null,$a$,
          $b$'open_limits', clinic_finance.spend_open_limits(sh.id),$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),$a$,
          $b$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),
      'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'pending_total', clinic_finance.shift_expense_pending(sh.id),$b$],
    array[$a$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review) order by q.created_at desc)$a$,
          $b$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review, 'status', q.status, 'decision_note', q.review_note) order by q.created_at desc)$b$],
    array[$a$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true); end if;$a$,
          $b$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true, 'pending', r.status = 'pending'); end if;$b$],
    array[$a$if clinic_finance.intermediate_register_of(sh.id) is null and (sh.a <= 0 or sh.m <= 0) then$a$,
          $b$if not clinic_finance.spend_open_limits(sh.id) and (sh.a <= 0 or sh.m <= 0) then$b$],
    array[$a$if it is null then raise exception 'اختار البند'; end if;$a$,
          $b$if it is null then raise exception 'اختار البند'; end if;
    thr := clinic_finance.spend_threshold_for(sh.id);   -- 20261214230000: cashier → the setting; main treasury / FM / accountant → 0$b$],
    array[$a$if amt > sh.m and clinic_finance.intermediate_register_of(sh.id) is null then$a$,
          $b$if amt > sh.m and not clinic_finance.spend_open_limits(sh.id) then$b$],
    array[$a$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id);$a$,
          $b$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$if amt > left_ and clinic_finance.intermediate_register_of(sh.id) is null then$a$,
          $b$if amt > left_ and not clinic_finance.spend_open_limits(sh.id) then$b$],
    array[$a$cash := clinic_finance.shift_cash(sh.id);$a$,
          $b$cash := clinic_finance.shift_cash(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), 'approved', now(), 'اعتماد تلقائي — في حدود مصروفات الوردية', 'pending')
      returning id into v;
    perform clinic_finance.post('shift_expense', v,$a$,
          $b$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), case when amt > thr then 'pending' else 'approved' end,
        case when amt > thr then null else now() end, case when amt > thr then null else 'اعتماد تلقائي — في حدود مصروفات الوردية' end,
        case when amt > thr then null else 'pending' end)
      returning id into v;
    if amt > thr then   -- 20261214230000: «اعتماد صرف» first; nothing leaves the drawer until another person approves
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_request', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'shift', sh.id, 'threshold', thr));
      return jsonb_build_object('id', v, 'amount', amt, 'pending', true, 'threshold', thr);
    end if;
    perform clinic_finance.post('shift_expense', v,$b$],
    array[$a$'left', case when clinic_finance.intermediate_register_of(sh.id) is null then left_ - amt end$a$,
          $b$'left', case when not clinic_finance.spend_open_limits(sh.id) then left_ - amt end$b$],
    array[$a$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'),$a$,
          $b$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'), 'approval_threshold', thr, 'can_set_threshold', coalesce(public.is_super(), false),$b$],
    array[$a$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me)$a$,
          $b$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me, 'status', q.status, 'decision_note', q.review_note)$b$],
    array[$a$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;$a$,
          $b$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;
    if r.status <> 'approved' then raise exception 'المصروف ده لسه مستني اعتماد الصرف أو اترفض — مفيش مراجعة بعد الصرف عليه'; end if;$b$]];
  fl := array[
    array[$a$if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;$a$,
          $b$if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;
    select q.id into v from clinic_finance.requests q where q.created_by = me and q.token = p_token and q.payload->>'source' = 'float_spend';
    if v is not null then return jsonb_build_object('id', v, 'duplicate', true, 'pending', true); end if;$b$],
    array[$a$if amt > f.per_spend_max then raise exception$a$,
          $b$if amt > f.per_spend_max and amt <= clinic_finance.spend_threshold_for(sh) then raise exception$b$],
    array[$a$insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)$a$,
          $b$if amt > clinic_finance.spend_threshold_for(sh) then   -- 20261214230000: «اعتماد صرف» first, the float is not touched until approval
      insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token, status)
        values ('expense', sh, amt, left((it->>'label') || ' — ' || why, 1000), left(coalesce(ev, 'no-receipt'), 200),
          jsonb_build_object('source', 'float_spend', 'float_id', f.id, 'item', it->>'key', 'item_label', it->>'label', 'account', it->>'account',
            'why', left(why, 500), 'receipt_path', ev), me, p_token, 'pending')
        returning id into v;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_request', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'float', f.id, 'shift', sh));
      return jsonb_build_object('id', v, 'amount', amt, 'pending', true, 'threshold', clinic_finance.spend_threshold_for(sh));
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(s.id))$a$,
          $b$'spent', clinic_finance.shift_expense_spent(s.id), 'approval_threshold', clinic_finance.spend_threshold_for(s.id))$b$],
    array[$a$'items', clinic_finance.shift_expense_items(),$a$,
          $b$'items', clinic_finance.shift_expense_items(),
      'pending_spends', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'amount', q.amount, 'item', q.payload->>'item_label', 'at', q.created_at,
          'mine', q.created_by = me) order by q.created_at) from clinic_finance.requests q
        where q.status = 'pending' and q.payload->>'source' = 'float_spend' and q.payload->>'float_id' = f.id::text), '[]'::jsonb),$b$]];
  pb := array[
    array[$a$case when ev = 'no-receipt' then 'من غير فاتورة' end);$a$,
          $b$case when ev = 'no-receipt' then 'من غير فاتورة' end,
                              case when paid = 'drawer' and tot > clinic_finance.spend_threshold_for(shid) then 'اعتماد صرف — الفلوس لسه في الدرج' end);$b$],
    array[$a$    e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot);$a$,
          $b$    if tot > clinic_finance.spend_threshold_for(shid) then e := null;   -- 20261214230000: waits for «اعتماد صرف»
    else e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot); end if;$b$],
    array[$a$'approval_reason', nullif(areason, ''));$a$,
          $b$'approval_reason', nullif(areason, ''), 'money_pending', paid = 'drawer' and e is null);$b$]];
  pr := array[
    array[$a$return jsonb_build_object('can_cost', see_cost,$a$,
          $b$return jsonb_build_object('can_cost', see_cost, 'can_spend_approve', fin,$b$],
    array[$a$'receipt', x.receipt, 'note', x.note,$a$,
          $b$'receipt', x.receipt, 'note', x.note, 'money_pending', x.paid_from = 'drawer' and x.entry_id is null and x.status = 'needs_approval',$b$],
    array[$a$if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;$a$,
          $b$if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if r.paid_from = 'drawer' and r.entry_id is null then   -- 20261214230000: the drawer money waits for «اعتماد صرف»
      if not fin then raise exception 'اعتماد الصرف للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
      if p_action = 'approve' then
        if not exists (select 1 from clinic_finance.shifts s where s.id = r.finance_shift_id and s.status = 'open' and s.ended_at is null) then
          raise exception 'وردية اللي اشترى اتقفلت — ارفض الشراء ده (هيتسجّل على «صيدليات خارجية») أو خليه يفتح ورديته'; end if;
        if r.total > clinic_finance.cash_limit(r.finance_shift_id) then
          raise exception 'النقدية اللي في الدرج (% جنيه) أقل من المبلغ', clinic_finance.cash_limit(r.finance_shift_id); end if;
        update clinic_reception.pharmacy_purchases set entry_id = clinic_finance.post('pharmacy_purchase', r.id,
            'شراء عاجل من صيدلية — ' || (select ii.name from public.inventory_items ii where ii.id = r.inventory_item_id) || ' — ' || r.pharmacy,
            r.finance_shift_id, '1131', '1111', r.total) where id = r.id;
      else
        update clinic_reception.pharmacy_purchases set paid_from = 'supplier', finance_shift_id = null,
            supplier_id = (select su.id from public.inventory_suppliers su where su.name = 'صيدليات خارجية') where id = r.id;
        insert into clinic_finance.supplier_events(supplier_id, movement_id, amount, description)
          select su.id, r.movement_id, r.total, left('شراء عاجل من صيدلية خارجية — ' || r.pharmacy || ' — اعتماد الصرف من الدرج اترفض', 300)
            from public.inventory_suppliers su where su.name = 'صيدليات خارجية';
        update clinic_reception.pharmacy_purchases set entry_id = clinic_finance.post('pharmacy_purchase', r.id,
            'شراء عاجل من صيدلية (للمورد «صيدليات خارجية») — ' || (select ii.name from public.inventory_items ii where ii.id = r.inventory_item_id) || ' — ' || r.pharmacy,
            null, '1131', '2111', r.total) where id = r.id;
      end if;
    end if;$b$]];
  for k in 1 .. 4 loop
    pairs := case k when 1 then se when 2 then fl when 3 then pb else pr end;
    d := pg_get_functiondef(sigs[k]::regprocedure);
    insert into clinic_finance.spend_approval_saved_defs values (sigs[k], d);
    p := d;
    for i in 1 .. array_length(pairs, 1) loop
      n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', sigs[k], i, n, md5(d); end if;
      p := replace(p, pairs[i][1], pairs[i][2]);
    end loop;
    execute p;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ approve / reject / cancel / setting
create function public.clinic_finance_spend_approval(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q clinic_finance.requests%rowtype; sh record; fl record; thr numeric; note text; ok boolean;
  cash numeric; left_ numeric; e uuid; mv uuid; src text;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  thr := clinic_finance.spend_approval_threshold();
  if p_action = 'settings' then
    return jsonb_build_object('threshold', thr, 'my_threshold', clinic_finance.spend_threshold_for(null), 'can_edit', coalesce(public.is_super(), false));
  elsif p_action = 'set_threshold' then
    if not coalesce(public.is_super(), false) then raise exception 'تعديل حد اعتماد الصرف للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
    thr := round(coalesce(nullif(p->>'threshold', '')::numeric, 0), 2);
    if thr <= 0 or thr > 1000000 then raise exception 'اكتب حد اعتماد الصرف بالجنيه (أكبر من صفر)'; end if;
    update clinic_finance.spend_approval_settings set threshold = thr, updated_by = me, updated_at = now() where id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_threshold', null, jsonb_build_object('threshold', thr));
    return jsonb_build_object('ok', true, 'threshold', thr);
  elsif p_action not in ('approve', 'reject', 'cancel') then
    raise exception 'إجراء غير معروف';
  end if;

  perform clinic_finance.lock_day();
  select * into q from clinic_finance.requests where id = nullif(p->>'id', '')::uuid and payload->>'source' in ('shift_allowance', 'float_spend') for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  src := q.payload->>'source';
  note := nullif(btrim(coalesce(p->>'note', '')), '');

  if p_action = 'cancel' then
    if q.created_by <> me then raise exception 'إلغاء طلب الصرف لصاحبه بس' using errcode = '42501'; end if;
    if q.status <> 'pending' then raise exception 'الطلب ده اتاخد فيه قرار خلاص'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'rejected', reviewed_by = me, reviewed_at = now(),
      review_note = left('ألغاه صاحب الطلب' || coalesce(' — ' || note, ''), 1000) where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_cancel', q.id, jsonb_build_object('amount', q.amount));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'cancelled');
  end if;

  if not coalesce(clinic_finance.allowed('review'), false) then raise exception 'اعتماد الصرف للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  ok := p_action = 'approve';
  if q.status <> 'pending' then
    if q.reviewed_by = me and q.status = (case when ok then 'approved' else 'rejected' end) then
      return jsonb_build_object('ok', true, 'id', q.id, 'status', q.status, 'duplicate', true); end if;
    raise exception 'سبق اتخاذ قرار في الطلب';
  end if;
  if q.created_by = me or exists (select 1 from clinic_finance.shifts s where s.id = q.shift_id and s.cashier_id = me) then
    raise exception 'مينفعش تعتمد أو ترفض صرف طلبته بنفسك — لازم حد تاني' using errcode = '42501'; end if;

  if not ok then
    if note is null or length(note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = left(note, 1000) where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_reject', q.id, jsonb_build_object('amount', q.amount, 'note', note));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'rejected');
  end if;

  if src = 'float_spend' then
    -- approve a float spend: the float still has to hold it; the SAME float_moves row + posting as a direct float spend
    select x.id, x.account_code into fl from clinic_finance.drawer_floats x where x.id = (q.payload->>'float_id')::uuid and x.active for update;
    if not found then raise exception 'العهدة مش موجودة أو موقوفة'; end if;
    if q.amount > clinic_finance.float_balance(fl.id) then
      raise exception 'الباقي في العهدة (% جنيه) أقل من المبلغ — اطلب تعويض الأول', clinic_finance.float_balance(fl.id) using hint = 'over_float'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(coalesce(note, 'اعتماد صرف'), 1000),
      post_review = 'ok', post_reviewed_by = me, post_reviewed_at = now(), post_review_note = 'اتراجع بالإيصال قبل الصرف (اعتماد صرف)' where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review,
                                           reviewed_by, reviewed_at, review_note, created_by, token)
      values (fl.id, 'spend', q.amount, q.payload->>'item', q.payload->>'item_label', q.payload->>'account', coalesce(q.payload->>'why', ''),
              nullif(q.payload->>'receipt_path', ''), q.shift_id, 'posted', 'ok', me, now(), 'اتعتمد قبل الصرف (اعتماد صرف)', q.created_by, q.token)
      returning id into mv;
    e := clinic_finance.post('float_spend', mv, 'صرف من عهدة الدرج — ' || (q.payload->>'item_label'), null, q.payload->>'account', fl.account_code, q.amount);
    update clinic_finance.float_moves set entry_id = e where id = mv;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend', mv, jsonb_build_object('amount', q.amount, 'item', q.payload->>'item', 'shift', q.shift_id));
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_approve', q.id, jsonb_build_object('amount', q.amount, 'requested_by', q.created_by, 'note', note, 'float_move', mv));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'approved', 'amount', q.amount, 'entry_id', e, 'float_move', mv);
  end if;

  -- approve a shift spend: the same rules as a direct spend at this moment, then the same posting on the cashier's shift
  select s.id, s.status, x.shift_expense_allowance a, x.shift_expense_max m into sh
    from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = q.shift_id for update of s;
  if not found or sh.status <> 'open' then raise exception 'الوردية اتقفلت — المصروف ده محتاج طلب جديد'; end if;
  if not clinic_finance.spend_open_limits(sh.id) then
    if sh.a <= 0 or sh.m <= 0 then raise exception 'مصروفات الوردية مش مفعّلة للخزنة دي'; end if;
    if q.amount > sh.m then raise exception 'المبلغ أكبر من حد المصروف الواحد للخزنة دي (% جنيه)', sh.m using hint = 'over_max'; end if;
    left_ := sh.a - clinic_finance.shift_expense_spent(sh.id);
    if q.amount > left_ then raise exception 'المبلغ أكبر من الباقي من مصروفات الوردية (% جنيه)', greatest(left_, 0) using hint = 'over_allowance'; end if;
  end if;
  cash := clinic_finance.shift_cash(sh.id);
  if q.amount > cash then raise exception 'النقدية اللي في الوردية (% جنيه) أقل من المبلغ', cash using hint = 'over_cash'; end if;
  perform set_config('clinic_finance.spend_decision', q.id::text, true);
  update clinic_finance.requests set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(coalesce(note, 'اعتماد صرف'), 1000),
    post_review = 'ok', post_reviewed_by = me, post_reviewed_at = now(), post_review_note = 'اتراجع بالإيصال قبل الصرف (اعتماد صرف)' where id = q.id;
  perform set_config('clinic_finance.spend_decision', '', true);
  e := clinic_finance.post('shift_expense', q.id, 'مصروفات الوردية — ' || (q.payload->>'item_label'), q.shift_id, q.payload->>'account', '1111', q.amount);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_expense', q.id, jsonb_build_object('amount', q.amount, 'item', q.payload->>'item', 'shift', q.shift_id));
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_approve', q.id, jsonb_build_object('amount', q.amount, 'requested_by', q.created_by, 'note', note));
  return jsonb_build_object('ok', true, 'id', q.id, 'status', 'approved', 'amount', q.amount, 'entry_id', e);
end $$;
revoke all on function public.clinic_finance_spend_approval(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_spend_approval(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ only that path decides a pending spend
create function clinic_finance.spend_approval_guard() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if coalesce(current_setting('clinic_finance.spend_decision', true), '') is distinct from old.id::text then
    raise exception 'ده طلب اعتماد صرف — القرار من «اعتماد الصرف» بس' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function clinic_finance.spend_approval_guard() from public, anon, authenticated;
create trigger zz_spend_approval_guard before update of status on clinic_finance.requests for each row
  when (old.status = 'pending' and new.status is distinct from old.status and old.payload->>'source' in ('shift_allowance', 'float_spend'))
  execute function clinic_finance.spend_approval_guard();

-- ------------------------------------------------------------------------------------------------ the existing review buttons
alter function public.clinic_finance_review_request(uuid, boolean, text) set schema clinic_finance;
alter function clinic_finance.clinic_finance_review_request(uuid, boolean, text) rename to review_request_before_spend_approval;
create function public.clinic_finance_review_request(p_id uuid, p_approve boolean, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_approve is not null and exists (select 1 from clinic_finance.requests where id = p_id and status = 'pending'
                                        and payload->>'source' in ('shift_allowance', 'float_spend')) then
    perform public.clinic_finance_spend_approval(case when p_approve then 'approve' else 'reject' end, jsonb_build_object('id', p_id, 'note', p_note));
    return p_id;
  end if;
  return clinic_finance.review_request_before_spend_approval(p_id, p_approve, p_note);
end $$;
revoke all on function public.clinic_finance_review_request(uuid, boolean, text) from public, anon;
grant execute on function public.clinic_finance_review_request(uuid, boolean, text) to authenticated;

-- ------------------------------------------------------------------------------------------------ reviewers' inbox: tag the pending spends
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_spend_approval;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := coalesce(clinic_finance.review_inbox_before_spend_approval(), '{}'::jsonb); sp jsonb; ph jsonb;
begin
  if jsonb_typeof(r->'requests') is distinct from 'array' then return r; end if;
  select coalesce(jsonb_object_agg(q.id::text, jsonb_build_object('spend_approval', true, 'spend_source', q.payload->>'source',
           'register', case when q.payload->>'source' = 'float_spend' then coalesce((select df.name from clinic_finance.drawer_floats df where df.id::text = q.payload->>'float_id'), 'عهدة الدرج') else x.name end,
           'cashier', ad.name, 'item', q.payload->>'item_label', 'vendor', nullif(q.payload->>'vendor', ''), 'receipt', q.evidence, 'shift_id', q.shift_id,
           'threshold', case when q.payload->>'source' = 'float_spend' then null else clinic_finance.spend_approval_threshold() end)), '{}'::jsonb)
    into sp
    from clinic_finance.requests q left join clinic_finance.shifts s on s.id = q.shift_id left join clinic_finance.registers x on x.id = s.register_id
    left join public.admins ad on ad.id = q.created_by
   where q.status = 'pending' and q.payload->>'source' in ('shift_allowance', 'float_spend') and coalesce(clinic_finance.allowed('review'), false);
  select coalesce(jsonb_object_agg(x.id::text, jsonb_build_object('money_pending', true)), '{}'::jsonb) into ph
    from clinic_reception.pharmacy_purchases x where x.status = 'needs_approval' and x.paid_from = 'drawer' and x.entry_id is null;
  if sp = '{}'::jsonb and ph = '{}'::jsonb then return r; end if;
  return jsonb_set(r, '{requests}', (select coalesce(jsonb_agg(case when e->>'source' = 'fin_request' and sp ? (e->>'id') then e || (sp->(e->>'id'))
                                                                    when e->>'source' = 'pharmacy' and ph ? (e->>'id') then e || (ph->(e->>'id'))
                                                                    else e end order by o), '[]'::jsonb)
    from jsonb_array_elements(r->'requests') with ordinality t(e, o)));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ca uuid; cu uuid; cb uuid; bu uuid; fm uuid; fu uuid; sp uuid; su uuid; sr uuid; si uuid; rr uuid; ri uuid;
  thr numeric; c0 numeric; c1 numeric; acc text; item_acc text; x jsonb; y jsonb; d1 uuid; p1 uuid; p2 uuid; p3 uuid; p4 uuid; p5 uuid; i1 uuid; z text;
  fid uuid; facc text; f1 uuid;
begin
  select v into ca from sa_ctx where k = 'ca'; select v into cu from sa_ctx where k = 'cu'; select v into cb from sa_ctx where k = 'cb';
  select v into bu from sa_ctx where k = 'bu'; select v into fm from sa_ctx where k = 'fm'; select v into fu from sa_ctx where k = 'fu';
  select v into sp from sa_ctx where k = 'sp'; select v into su from sa_ctx where k = 'su'; select v into sr from sa_ctx where k = 'sr';
  select v into si from sa_ctx where k = 'si'; select v into rr from sa_ctx where k = 'rr'; select v into ri from sa_ctx where k = 'ri';
  if sr is null then return; end if;
  -- everything expected comes from the system (read as postgres before the calls)
  thr := clinic_finance.spend_approval_threshold();
  select xr_r.account_code into acc from clinic_finance.registers xr_r where xr_r.id = rr;
  select e->>'account' into item_acc from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key' = 'cleaning';
  insert into sa_res(chk, ok, detail) values ('10 threshold = the setting = 1000 by default',
    thr = (select xr_s.threshold from clinic_finance.spend_approval_settings xr_s where xr_s.id) and thr = 1000, trim_scale(thr)::text);

  -- ≤ threshold: unchanged
  c0 := clinic_finance.cash_limit(sr);
  x := pg_temp.sa_spend(cu, sr, thr); d1 := (x->>'id')::uuid;
  c1 := clinic_finance.cash_limit(sr);
  insert into sa_res(chk, ok, detail) values ('11 exactly the threshold: approved + posted at once (unchanged)',
    x->>'err' is null and x->>'pending' is null and (select xq.status from clinic_finance.requests xq where xq.id = d1) = 'approved' and c0 - c1 = thr
    and pg_temp.sa_shape(d1) = 'shift_expense:' || item_acc || ':D | shift_expense:' || acc || ':C', coalesce(x->>'err', pg_temp.sa_lines(d1)));

  -- > threshold: pending, nothing posted, cash untouched
  c0 := clinic_finance.cash_limit(sr);
  x := pg_temp.sa_spend(cu, sr, thr + 0.01); p1 := (x->>'id')::uuid;
  insert into sa_res(chk, ok, detail) values ('12 threshold + 0.01: saved PENDING, nothing posted, drawer cash untouched',
    x->>'err' is null and (x->>'pending')::boolean and (select xq.status from clinic_finance.requests xq where xq.id = p1) = 'pending'
    and pg_temp.sa_lines(p1) = '' and clinic_finance.cash_limit(sr) = c0, coalesce(x->>'err', x::text));
  y := pg_temp.sa_rpc(cu, 'expense', 'status', '{}'::jsonb);
  insert into sa_res(chk, ok, detail) values ('13 cashier status: threshold + pending total + the row «pending»',
    (y->>'approval_threshold')::numeric = thr and (y->>'pending_total')::numeric = thr + 0.01
    and exists (select 1 from jsonb_array_elements(y->'expenses') e where e->>'id' = p1::text and e->>'status' = 'pending'), coalesce(y->>'err', y->>'pending_total'));
  y := pg_temp.sa_rpc(cu, 'approval', 'approve', jsonb_build_object('id', p1));
  insert into sa_res(chk, ok, detail) values ('14 the cashier cannot approve (42501)', y->>'err' like '42501%', coalesce(y->>'err', 'no error'));
  y := pg_temp.sa_rpc(fu, 'inbox', '', null);
  insert into sa_res(chk, ok, detail) values ('16 FM inbox: the pending spend is tagged (register, cashier, receipt)',
    exists (select 1 from jsonb_array_elements(y->'requests') e where e->>'id' = p1::text and e->>'source' = 'fin_request'
            and (e->>'spend_approval')::boolean and e->>'receipt' = cu::text || '/sa-dry-run.jpg' and (e->>'threshold')::numeric = thr), coalesce(y->>'err', 'inbox read'));
  y := pg_temp.sa_rpc(fu, 'expense', 'review', jsonb_build_object('id', p1, 'ok', true));
  insert into sa_res(chk, ok, detail) values ('17 no post-review on a pending spend', y->>'err' like '%مستني اعتماد الصرف%', coalesce(y->>'err', 'no error'));

  -- FM approves: the same posting as a direct spend, on the cashier's shift
  c0 := clinic_finance.cash_limit(sr);
  y := pg_temp.sa_rpc(fu, 'approval', 'approve', jsonb_build_object('id', p1, 'note', 'الإيصال تمام'));
  insert into sa_res(chk, ok, detail) values ('18 FM approves: approved, posted on the cashier shift, cash − amount, post-review ok',
    y->>'err' is null and y->>'status' = 'approved'
    and exists (select 1 from clinic_finance.requests xq where xq.id = p1 and xq.status = 'approved' and xq.reviewed_by = fm and xq.post_review = 'ok')
    and c0 - clinic_finance.cash_limit(sr) = thr + 0.01
    and pg_temp.sa_lines(p1) = 'shift_expense:' || item_acc || ':' || trim_scale(thr + 0.01) || ':0 | shift_expense:' || acc || ':0:' || trim_scale(thr + 0.01)
    and exists (select 1 from clinic_finance.entries xe where xe.source_id = p1 and xe.shift_id = sr and xe.created_by = fm), coalesce(y->>'err', pg_temp.sa_lines(p1)));
  insert into sa_res(chk, ok, detail) values ('19 same posting shape as the direct spend (source / accounts / sides)', pg_temp.sa_shape(p1) = pg_temp.sa_shape(d1),
    pg_temp.sa_shape(p1) || ' = ' || pg_temp.sa_shape(d1));

  -- the existing review RPC (inbox «اعتماد» / requests list) routes a pending spend through the approval
  x := pg_temp.sa_spend(cu, sr, thr + 1); p2 := (x->>'id')::uuid;
  y := pg_temp.sa_rpc(su, 'generic', '', jsonb_build_object('id', p2, 'approve', true, 'note', 'موافق — مراجعة المالك'));
  insert into sa_res(chk, ok, detail) values ('20 super admin approves through clinic_finance_review_request: shift_expense posting, no generic one',
    y->>'err' is null and (select xq.status from clinic_finance.requests xq where xq.id = p2) = 'approved' and pg_temp.sa_shape(p2) = pg_temp.sa_shape(d1),
    coalesce(y->>'err', pg_temp.sa_lines(p2)));
  x := pg_temp.sa_spend(cu, sr, thr + 2); p3 := (x->>'id')::uuid;
  y := pg_temp.sa_rpc(fu, 'generic', '', jsonb_build_object('id', p3, 'approve', false, 'note', 'الإيصال مش واضح'));
  insert into sa_res(chk, ok, detail) values ('21 FM rejects through clinic_finance_review_request: rejected, nothing posted',
    y->>'err' is null and exists (select 1 from clinic_finance.requests xq where xq.id = p3 and xq.status = 'rejected' and xq.review_note = 'الإيصال مش واضح')
    and pg_temp.sa_lines(p3) = '', coalesce(y->>'err', 'ok'));
  x := pg_temp.sa_spend(cu, sr, thr + 3); p4 := (x->>'id')::uuid;
  y := pg_temp.sa_rpc(fu, 'approval', 'cancel', jsonb_build_object('id', p4));
  z := y->>'err';
  y := pg_temp.sa_rpc(cu, 'approval', 'cancel', jsonb_build_object('id', p4));
  insert into sa_res(chk, ok, detail) values ('22 only the requester cancels: FM refused, cashier cancels, nothing posted',
    z like '42501%' and y->>'err' is null and exists (select 1 from clinic_finance.requests xq where xq.id = p4 and xq.status = 'rejected' and xq.review_note like 'ألغاه صاحب الطلب%')
    and pg_temp.sa_lines(p4) = '', coalesce(y->>'err', z));
  x := pg_temp.sa_spend(cu, sr, thr + 4); p5 := (x->>'id')::uuid;
  begin
    update clinic_finance.requests set status = 'approved' where id = p5;
    z := 'no error';
  exception when others then z := sqlstate || ' ' || left(sqlerrm, 120); end;
  insert into sa_res(chk, ok, detail) values ('23 no other path decides a pending spend (guard trigger, even as postgres)', z like '42501%اعتماد الصرف%', z);
  y := pg_temp.sa_rpc(cu, 'approval', 'cancel', jsonb_build_object('id', p5));

  -- the drawer float: above the threshold → approval, not refused (the second cashier's shift has no cash yet, so the float pays)
  select xr_f.id, xr_f.account_code into fid, facc from clinic_finance.drawer_floats xr_f where xr_f.active order by xr_f.created_at limit 1;
  if fid is not null then perform pg_temp.sa_as(fu); perform clinic_finance.post('fixture', gen_random_uuid(), 'تجربة تمويل العهدة — يتلغي', null, facc, '1112', 5000); perform pg_temp.sa_as(null); end if;
    c0 := clinic_finance.float_balance(fid);
    x := pg_temp.sa_rpc(bu, 'float', 'spend', jsonb_build_object('item', 'cleaning', 'amount', thr + 500, 'reason', 'تجربة اعتماد صرف من العهدة — تتلغي',
      'receipt_path', bu::text || '/sa-dry-run.jpg'));
    f1 := (x->>'id')::uuid;
    insert into sa_res(chk, ok, detail) values ('30 float: threshold + 500 is NOT refused — saved pending, the float untouched',
      fid is not null and x->>'err' is null and (x->>'pending')::boolean and clinic_finance.float_balance(fid) = c0
      and exists (select 1 from clinic_finance.requests xq where xq.id = f1 and xq.status = 'pending' and xq.payload->>'source' = 'float_spend'), coalesce(x->>'err', x::text));
    y := pg_temp.sa_rpc(bu, 'approval', 'approve', jsonb_build_object('id', f1));
    z := y->>'err';
    y := pg_temp.sa_rpc(fu, 'approval', 'approve', jsonb_build_object('id', f1));
    insert into sa_res(chk, ok, detail) values ('31 float: requester refused (42501), FM approves → float_moves spend + float_spend posting, float − amount',
      z like '42501%' and y->>'err' is null and c0 - clinic_finance.float_balance(fid) = thr + 500
      and exists (select 1 from clinic_finance.float_moves xm where xm.id = (y->>'float_move')::uuid and xm.kind = 'spend' and xm.status = 'posted'
                  and xm.created_by = cb and xm.amount = thr + 500 and xm.entry_id is not null)
      and exists (select 1 from clinic_finance.entries xe join clinic_finance.lines xl on xl.entry_id = xe.id
                  where xe.source = 'float_spend' and xe.source_id = (y->>'float_move')::uuid and xl.account = facc and xl.credit = thr + 500),
      coalesce(y->>'err', z));
  perform pg_temp.sa_as(bu); perform clinic_finance.post('collection', gen_random_uuid(), 'تجربة تحصيل — يتلغي', si, '1111', '4110', 10000); perform pg_temp.sa_as(null);

  -- the main treasury / financial manager / accountant: threshold 0 (every spend), the cashier: the setting
  y := pg_temp.sa_rpc(fu, 'approval', 'settings', '{}'::jsonb);
  z := (pg_temp.sa_rpc(cu, 'approval', 'settings', '{}'::jsonb))->>'my_threshold';
  insert into sa_res(chk, ok, detail) values ('32 FM: every spend needs approval (my threshold 0); cashier: the setting',
    (y->>'my_threshold')::numeric = 0 and z::numeric = thr, coalesce(y->>'err', y->>'my_threshold') || ' / ' || coalesce(z, '-'));
  insert into sa_res(chk, ok, detail) select '33 a main-treasury shift: threshold 0 and no per-spend max / allowance',
    bool_and(clinic_finance.spend_threshold_for(xs.id) = 0 and clinic_finance.spend_open_limits(xs.id)) and count(*) > 0, count(*)::text
    from clinic_finance.shifts xs join clinic_finance.registers xr_r on xr_r.id = xs.register_id where xr_r.treasury_kind = 'main';
  insert into sa_res(chk, ok, detail) values ('34 pharmacy: drawer purchase + its review carry the approval gate',
    position('clinic_finance.spend_threshold_for(shid)' in pg_get_functiondef('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)'::regprocedure)) > 0
    and position('اعتماد الصرف للمدير المالي أو الإدارة بس' in pg_get_functiondef('public.clinic_reception_pharmacy_review(uuid,text,jsonb)'::regprocedure)) > 0, 'anchors');

  -- the intermediate register: no max / allowance, still waits above the threshold
  c0 := clinic_finance.cash_limit(si);
  x := pg_temp.sa_spend(bu, si, thr * 2.5); i1 := (x->>'id')::uuid;
  z := coalesce(x->>'err', '') || pg_temp.sa_lines(i1);
  y := pg_temp.sa_rpc(bu, 'approval', 'approve', jsonb_build_object('id', i1));
  insert into sa_res(chk, ok, detail) values ('15 the second cashier cannot approve its own spend (42501)', y->>'err' like '42501%', coalesce(y->>'err', 'no error'));
  y := pg_temp.sa_rpc(fu, 'approval', 'approve', jsonb_build_object('id', i1));
  insert into sa_res(chk, ok, detail) values ('24 intermediate register: 2.5 × threshold pending, then posted on FM approval',
    (x->>'pending')::boolean and z = '' and y->>'err' is null and c0 - clinic_finance.cash_limit(si) = thr * 2.5 and pg_temp.sa_lines(i1) <> '',
    coalesce(y->>'err', pg_temp.sa_lines(i1)));

  -- the setting: super admin only
  y := pg_temp.sa_rpc(fu, 'approval', 'set_threshold', jsonb_build_object('threshold', thr + 500));
  insert into sa_res(chk, ok, detail) values ('25 FM cannot change the threshold (42501)', y->>'err' like '42501%', coalesce(y->>'err', 'no error'));
  y := pg_temp.sa_rpc(su, 'approval', 'set_threshold', jsonb_build_object('threshold', thr + 500));
  insert into sa_res(chk, ok, detail) values ('26 super admin changes it (rolled back)', y->>'err' is null and clinic_finance.spend_approval_threshold() = thr + 500,
    coalesce(y->>'err', trim_scale(clinic_finance.spend_approval_threshold())::text));
  insert into sa_res(chk, ok, detail) select '28 nothing pending left on the throwaway shifts', count(*) = 0, count(*)::text
    from clinic_finance.requests xq where xq.shift_id in (sr, si) and xq.status = 'pending';
end $post$;

insert into sa_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) = 26, count(*) filter (where ok) || '/' || count(*) from sa_res;
select n, chk, ok, detail from sa_res order by n;
rollback;

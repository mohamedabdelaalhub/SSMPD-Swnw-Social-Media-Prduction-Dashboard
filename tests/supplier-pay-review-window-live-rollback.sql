-- LIVE dry-run of 20261224150000_supplier_pay_review_window (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres, before the apply.
-- Throwaway people, supplier and drawer only; the real inbox is only read. Prints t/f rows; no names and no real figures. Expected: every row t.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table spr_res(chk text, ok boolean, detail text) on commit drop;
create temp table spr_ctx(k text primary key, v uuid) on commit drop;
create temp table spr_keep(k text primary key, j jsonb) on commit drop;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …}
create function pg_temp.as_(p_who text, p_sql text, a1 text default null, a2 jsonb default null) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join spr_ctx c on c.v = a.id where c.k = p_who); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  begin execute p_sql into v using a1, a2; exception when others then v := jsonb_build_object('error', sqlerrm); end;
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; e uuid;
begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['checker', 'general_manager'], ['cashier', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'spr-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'spr-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة (rollback) ' || r[1] || tag, r[2], true) returning id into a;
    insert into spr_ctx values (r[1], a);
  end loop;
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || tag) returning id into s; insert into spr_ctx values ('sup', s);
  insert into spr_ctx values ('t1', gen_random_uuid()), ('t2', gen_random_uuid()), ('t3', gen_random_uuid()), ('t4', gen_random_uuid());
  -- a drawer with 30 in it
  select x.branch_id into b from clinic_finance.registers x where x.treasury_kind = 'main' order by x.created_at limit 1;
  insert into public.admin_branches(admin_id, branch_id) values (a, b) on conflict do nothing;
  select x.id into g from clinic_finance.registers x where x.assigned_to = a and x.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values ('درج تجربة (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.created_at limit 1), b) returning id into g;
  end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into s; insert into spr_ctx values ('shift', s);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 30, 0), (e, '4110', 0, 30);
end $$;
insert into spr_keep values ('inbox', pg_temp.as_('maker', 'select public.clinic_review_inbox()'));
insert into spr_keep select 'defs', jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '')) from pg_proc p
  where p.proname in ('supplier_pay_before_wht', 'supplier_command_pre_opening', 'clinic_review_inbox') or p.oid = 'clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure;
-- migration body, verbatim: supabase/migrations/20261224150000_supplier_pay_review_window.sql
-- >>> body >>>
create table clinic_finance.supplier_review_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_review_saved_defs enable row level security;
revoke all on clinic_finance.supplier_review_saved_defs from public, anon, authenticated;

create function clinic_finance.money_text(p numeric) returns text language sql immutable set search_path = pg_catalog as $$
  select to_char(round(coalesce(p, 0), 2), 'FM999,999,999,990.00') $$;
revoke all on function clinic_finance.money_text(numeric) from public, anon, authenticated;

-- null = the supplier's balance covers the payment; else the refusal with its numbers. The approval asks with p_with_pending = false (only the
-- balance counts, as before); a NEW request asks with true: what other pending payments of the supplier already hold is not free, the same way
-- supplier_open_lines takes the pending part off each invoice.
create function clinic_finance.supplier_pay_problem(p_supplier uuid, p_amount numeric, p_with_pending boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare bal numeric := coalesce(clinic_finance.supplier_balance(p_supplier), 0); held numeric := 0; nm text;
begin
  if p_with_pending then
    select coalesce(sum(a.amount), 0) into held from clinic_finance.supplier_actions a where a.supplier_id = p_supplier and a.kind = 'supplier_payment' and a.status = 'pending';
  end if;
  if p_amount <= bal - held then return null; end if;
  select s.name into nm from public.inventory_suppliers s where s.id = p_supplier;
  return 'السداد يتجاوز رصيد المورد: رصيد «' || coalesce(nm, 'المورد') || '» عندنا ' || clinic_finance.money_text(bal)
    || case when held > 0 then '، منه ' || clinic_finance.money_text(held) || ' محجوز لطلبات سداد تانية مستنية الاعتماد' else '' end
    || '، والمطلوب ' || clinic_finance.money_text(p_amount) || '، ناقص ' || clinic_finance.money_text(p_amount - (bal - held)) || '.'
    || case when p_with_pending then ' لو فيه فاتورة لسه مفتوحة، غالبًا سدادها القديم مش مربوط بيها: اربطه من «اربط بالفواتير».' else '' end;
end $$;
revoke all on function clinic_finance.supplier_pay_problem(uuid, numeric, boolean) from public, anon, authenticated;

-- the cash refusal with its numbers. Who gets the numbers: finance reviewers (they see every open drawer's figure today), and for the main treasury
-- whoever has the finance view (he sees its balance today). Anybody else, a cashier for one, reads the old sentence.
create function clinic_finance.cash_short_text(p_shift uuid, p_amount numeric) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz;
begin
  select g.* into r from clinic_finance.registers g join clinic_finance.shifts s on s.register_id = g.id where s.id = p_shift;
  if not (coalesce(clinic_finance.allowed('review'), false) or (r.treasury_kind = 'main' and coalesce(clinic_finance.allowed('view'), false))) then
    return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا'; end if;
  av := clinic_finance.cash_limit(p_shift); book := clinic_finance.treasury_balance(r.id);
  select s.closed_at into counted_at from clinic_finance.shifts s where s.register_id = r.id and s.closed_at is not null order by s.closed_at desc, s.id desc limit 1;
  return 'الكاش المتاح لا يكفي للصرف: المتاح في «' || coalesce(r.name, 'الخزينة') || '» ' || clinic_finance.money_text(av) || '، والمطلوب ' || clinic_finance.money_text(p_amount)
    || '، ناقص ' || clinic_finance.money_text(p_amount - av) || '.'
    || case when av < book and counted_at is not null then ' الرصيد الدفتري ' || clinic_finance.money_text(book) || '، بس المتاح محسوب من آخر جرد يوم '
         || to_char(counted_at at time zone 'Africa/Cairo', 'DD/MM/YYYY') || '.' else '' end;
end $$;
revoke all on function clinic_finance.cash_short_text(uuid, numeric) from public, anon, authenticated;

-- the open shifts of the main treasuries, for the approval window. That a shift is open: every reader of the inbox. Its figures (available, book, last
-- count): the finance view only, and only for a branch he sees.
create function clinic_finance.inbox_main_shifts() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v boolean := coalesce(clinic_finance.allowed('view'), false);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('id', s.id) || case when v and clinic_finance.branch_visible(r.branch_id) then
      jsonb_build_object('register', r.name, 'cashier', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
        'opened_at', s.opened_at, 'available', round(clinic_finance.cash_limit(s.id), 2), 'book', round(clinic_finance.treasury_balance(r.id), 2),
        'counted_at', (select max(c.closed_at) from clinic_finance.shifts c where c.register_id = r.id)) else '{}'::jsonb end order by s.opened_at), '[]'::jsonb)
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.status = 'open' and r.treasury_kind = 'main');
end $$;
revoke all on function clinic_finance.inbox_main_shifts() from public, anon, authenticated;

do $do$
declare r record; d text; n int; fn text;
begin
  for r in select * from (values
    -- 1. the request: refused when the supplier's balance does not cover it (both ways of asking, one amount or chosen invoices, end here)
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)',
     $a$    if m = 'cheque' then
      chq := p->'cheque';$a$,
     $b$    if clinic_finance.supplier_pay_problem(sup, amt, true) is not null then raise exception '%', clinic_finance.supplier_pay_problem(sup, amt, true); end if;
    if m = 'cheque' then
      chq := p->'cheque';$b$),
    -- 2. the approval: the same check as before, the refusal holds numbers
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)',
     $a$raise exception 'السداد يتجاوز رصيد المورد';$a$,
     $b$raise exception '%',clinic_finance.supplier_pay_problem(r.supplier_id,r.amount,false);$b$),
    -- 3. cash: the same check as before, the refusal holds numbers
    ('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)',
     $a$raise exception 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا';$a$,
     $b$raise exception '%',clinic_finance.cash_short_text(p_shift,p_amount);$b$),
    -- 4. the inbox: a new key beside open_shifts, which stays as it is
    ('public.clinic_review_inbox()',
     $a$  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;$a$,
     $b$  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin r := r || jsonb_build_object('main_shifts', clinic_finance.inbox_main_shifts()); exception when others then null; end;$b$)) v(f, a, b) loop
    -- behind the read-only wall the body lives in ro_inner; the public wrapper is not touched
    fn := case when to_regprocedure(replace(r.f, 'public.', 'ro_inner.')) is not null then replace(r.f, 'public.', 'ro_inner.') else r.f end;
    d := pg_get_functiondef(fn::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة', fn, n; end if;
    insert into clinic_finance.supplier_review_saved_defs(name, def) values (fn, d);
    execute replace(d, r.a, r.b);
    update clinic_finance.supplier_review_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = fn::regprocedure) where name = fn;
  end loop;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare sup text := (select v::text from spr_ctx where k = 'sup'); sh text := (select v::text from spr_ctx where k = 'shift'); v jsonb; op text; p1 text; t0 timestamptz;
  pay constant text := 'select public.clinic_finance_supplier_pay($1, $2)';
  cmd constant text := 'select to_jsonb(public.clinic_finance_supplier_command($1, $2, gen_random_uuid()))';
  cash constant text := 'select to_jsonb(clinic_finance.post(''deposit'', gen_random_uuid(), ''dry-run'', $1::uuid, ''1112'', ''1111'', ($2->>''a'')::numeric))';
  req constant jsonb := jsonb_build_object('supplier_id', sup, 'mode', 'amount', 'method', 'bank', 'note', 'تجربة');
begin
  -- an approved opening balance of 1,000 and an old payment of 600 that no invoice knows: open 1,000, balance 400
  v := pg_temp.as_('maker', cmd, 'request', jsonb_build_object('kind', 'supplier_opening', 'supplier_id', sup, 'direction', 'payable', 'amount', 1000, 'as_of', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'reference', 'OB-T', 'note', 'تجربة'));
  op := v#>>'{}'; v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', op, 'approve', true, 'note', 'تجربة'));
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (sup::uuid, -600, 'سداد قديم (تجربة)');
  insert into spr_res values ('01 the case exists: open 1,000 while the balance is 400', clinic_finance.supplier_balance(sup::uuid) = 400 and (select sum(l.open) from clinic_finance.supplier_open_lines(sup::uuid) l) = 1000, coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 500, 'reference', 'T-1', 'token', (select k.v from spr_ctx k where k.k = 't1')));
  insert into spr_res values ('02 a request above the balance is refused, with the three numbers', v->>'error' like '%عندنا 400.00،%المطلوب 500.00،%ناقص 100.00.%', v->>'error');
  v := pg_temp.as_('maker', pay, 'request', jsonb_build_object('supplier_id', sup, 'method', 'bank', 'note', 'تجربة', 'reference', 'T-1', 'token', (select k.v from spr_ctx k where k.k = 't1'), 'invoices', jsonb_build_array(jsonb_build_object('id', op, 'amount', 500))));
  insert into spr_res values ('03 the same when the invoices are chosen by hand', v->>'error' like '%عندنا 400.00،%ناقص 100.00.%', v->>'error');
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 300, 'reference', 'T-2', 'token', (select k.v from spr_ctx k where k.k = 't2'))); p1 := v->>'id';
  insert into spr_res values ('04 a request inside the balance passes', p1 is not null, coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 150, 'reference', 'T-3', 'token', (select k.v from spr_ctx k where k.k = 't3')));
  insert into spr_res values ('05 a second request counts what the first one holds', v->>'error' like '%عندنا 400.00، منه 300.00 محجوز%المطلوب 150.00، ناقص 50.00.%', v->>'error');
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 100, 'reference', 'T-4', 'token', (select k.v from spr_ctx k where k.k = 't4')));
  insert into spr_res values ('06 the second passes for what is really free', v->>'id' is not null, coalesce(v->>'error', ''));
  -- the balance drops after the request: the approval refuses with numbers, and approves once it is back
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (sup::uuid, -200, 'تجربة نزول الرصيد');
  v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', p1, 'approve', true, 'note', 'تجربة'));
  insert into spr_res values ('07 the approval refuses with the three numbers', v->>'error' like '%عندنا 200.00، والمطلوب 300.00، ناقص 100.00.%', v->>'error');
  insert into clinic_finance.supplier_events(supplier_id, amount, description) values (sup::uuid, 200, 'تجربة رجوع الرصيد');
  v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', p1, 'approve', true, 'note', 'تجربة'));
  insert into spr_res values ('08 a covered payment is approved as before', not coalesce(v ? 'error', false) and clinic_finance.supplier_balance(sup::uuid) = 100, coalesce(v->>'error', ''));
  -- cash: a reviewer reads the numbers, the cashier of the drawer does not
  v := pg_temp.as_('checker', cash, sh, '{"a": 500}');
  insert into spr_res values ('09 the cash refusal holds the numbers for a reviewer', v->>'error' like '%30.00، والمطلوب 500.00، ناقص 470.00.%', v->>'error');
  v := pg_temp.as_('cashier', cash, sh, '{"a": 500}');
  insert into spr_res values ('10 the drawer''s cashier reads the old sentence, no figure', v->>'error' = 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا', v->>'error');
  -- the inbox
  t0 := clock_timestamp(); v := pg_temp.as_('maker', 'select public.clinic_review_inbox()');
  insert into spr_res values ('11 INFO the inbox read', true, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  insert into spr_res values ('12 main_shifts = the open shifts of the main treasuries, each with what can be spent', jsonb_typeof(v->'main_shifts') = 'array'
    and jsonb_array_length(v->'main_shifts') = (select count(*) from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.status = 'open' and r.treasury_kind = 'main')
    and not exists (select 1 from jsonb_array_elements(v->'main_shifts') m where (m->>'available')::numeric is distinct from round(clinic_finance.cash_limit((m->>'id')::uuid), 2)), jsonb_array_length(v->'main_shifts') || ' open');
  insert into spr_res values ('13 every old key is still there, open_shifts has the same shifts', jsonb_typeof(v) = 'object'
    and not exists (select 1 from jsonb_object_keys((select j from spr_keep where k = 'inbox')) o where not v ? o)
    and (select coalesce(jsonb_agg(o->'id' order by o->>'id'), '[]') from jsonb_array_elements(v->'open_shifts') o) = (select coalesce(jsonb_agg(o->'id' order by o->>'id'), '[]') from spr_keep x, jsonb_array_elements(x.j->'open_shifts') o where x.k = 'inbox'), '');
  v := pg_temp.as_('cashier', 'select public.clinic_review_inbox()');
  insert into spr_res values ('14 a receptionist gets no main treasury figure', not exists (select 1 from jsonb_array_elements(coalesce(v->'main_shifts', '[]')) m where m ? 'available' or m ? 'book' or m ? 'register'), coalesce(v->>'error', ''));
  insert into spr_res select '15 nobody may call the new functions directly', not bool_or(has_function_privilege(w, f, 'execute')), '' from unnest(array['anon', 'authenticated']) w,
    unnest(array['clinic_finance.supplier_pay_problem(uuid,numeric,boolean)', 'clinic_finance.cash_short_text(uuid,numeric)', 'clinic_finance.inbox_main_shifts()', 'clinic_finance.money_text(numeric)']) f;
end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_finance.supplier_review_saved_defs order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function clinic_finance.inbox_main_shifts();
drop function clinic_finance.cash_short_text(uuid, numeric);
drop function clinic_finance.supplier_pay_problem(uuid, numeric, boolean);
drop function clinic_finance.money_text(numeric);
drop table clinic_finance.supplier_review_saved_defs;
-- <<< rollback <<<
insert into spr_res select '16 the rollback gives the four functions back byte for byte, same rights', (select j from spr_keep where k = 'defs') = jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '')), count(*) || ' functions'
  from pg_proc p where p.proname in ('supplier_pay_before_wht', 'supplier_command_pre_opening', 'clinic_review_inbox') or p.oid = 'clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure;
select chk, ok, detail from spr_res union all select '99 all', bool_and(ok), count(*) filter (where ok is not true) || ' failed' from spr_res order by 1;
rollback;

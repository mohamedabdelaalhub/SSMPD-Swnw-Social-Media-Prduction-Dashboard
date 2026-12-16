-- Live dry-run of 20261213930000_intermediate_open_shift_expense — ONE transaction ending in ROLLBACK (nothing kept, no money moves).
-- On THROWAWAY registers/accounts/shifts made inside the transaction: a plain reception member (own JWT, role authenticated) spends
-- through the real public.clinic_finance_shift_expense('spend') on (a) a throwaway INTERMEDIATE register and (b) a throwaway collection
-- register (a SECOND plain reception member: one open shift per person), both with limits 2000 / 1000 and 5000 cash. The two members
-- are picked with NO shift other than reviewed ones (stricter than the single-active guard), so no real shift is ever touched. BEFORE the body 1500 is refused on (a); AFTER it is accepted on (a),
-- above-cash still refused on (a), and (b) keeps its 1000 max. Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table oe_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table oe_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.oe_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.oe_spend(sh uuid, amt numeric, rec text) returns text language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_finance_shift_expense('spend', jsonb_build_object('shift_id', sh, 'item', 'cleaning', 'amount', amt, 'reason', 'تجربة مصروف — تتلغي', 'receipt_path', rec, 'token', gen_random_uuid()));
  perform set_config('role', 'postgres', true); return 'ok ' || (r->>'amount');
exception when others then perform set_config('role', 'postgres', true); return 'ERR ' || left(sqlerrm, 140); end $f$;
do $pre$
declare ca uuid; cu uuid; cb uuid; bu uuid; fm uuid; mainr uuid; a1 text; a2 text; ri uuid; rr uuid; si uuid; sr uuid; e uuid; x text;
begin
  select xr_a.id, xr_a.user_id into ca, cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status <> 'reviewed')
   order by xr_a.created_at limit 1;
  select xr_a.id, xr_a.user_id into cb, bu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.id <> ca
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and not exists (select 1 from clinic_finance.shifts x where x.cashier_id = xr_a.id and x.status <> 'reviewed')
   order by xr_a.created_at limit 1;
  select a.id into fm from public.admins a where a.active and a.role in ('financial_manager', 'super_admin') order by a.role, a.id limit 1;
  select id into mainr from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  insert into oe_res(chk, ok, detail) values ('00 fixture', ca is not null and cb is not null and mainr is not null, coalesce(left(ca::text, 8), '-') || ' / ' || coalesce(left(cb::text, 8), '-'));
  if ca is null or cb is null or mainr is null then return; end if;
  a1 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); a2 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
  insert into clinic_finance.accounts(code, name, kind) values (a1, 'تجربة خزينة وسيطة — يتلغي', 'asset'), (a2, 'تجربة درج — يتلغي', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (a1, false, true), (a2, false, true);
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, shift_expense_allowance, shift_expense_max)
  values ('تجربة خزينة وسيطة — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, 'collection', a1, ca, mainr, 2000, 1000) returning id into ri;
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, shift_expense_allowance, shift_expense_max)
  values ('تجربة درج — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, 'collection', a2, cb, mainr, 2000, 1000) returning id into rr;
  insert into clinic_finance.intermediate_registers(register_id) values (ri);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (ri, ca, gen_random_uuid(), 0) returning id into si;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (rr, cb, gen_random_uuid(), 0) returning id into sr;
  -- 5000 collected on each throwaway shift (a cash debit, like a patient payment)
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('fixture', gen_random_uuid(), 'تجربة تحصيل — يتلغي', si, ca) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 5000, 0), (e, '4110', 0, 5000);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('fixture', gen_random_uuid(), 'تجربة تحصيل — يتلغي', sr, cb) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 5000, 0), (e, '4110', 0, 5000);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', cu::text || '/oe-dry-run.jpg'), ('shift-expense-receipts', bu::text || '/oe-dry-run.jpg');
  insert into oe_res(chk, ok, detail) select '00b proven cash 5000 on both', clinic_finance.cash_limit(si) = 5000 and clinic_finance.cash_limit(sr) = 5000,
    clinic_finance.cash_limit(si) || ' / ' || clinic_finance.cash_limit(sr);
  insert into oe_ctx values ('cu', cu), ('bu', bu), ('si', si), ('sr', sr);
  perform pg_temp.oe_as(cu);
  x := pg_temp.oe_spend(si, 1500, cu::text || '/oe-dry-run.jpg');
  insert into oe_res(chk, ok, detail) values ('01 before: 1500 on the intermediate register refused (max 1000)', x like 'ERR%حد المصروف%', x);
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null then
    raise exception 'طبّق مصروفات الوردية (20261120230000) والخزينة الوسيطة (20261206620000) الأول'; end if;
  if to_regclass('clinic_finance.open_expense_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.open_expense_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.open_expense_saved_defs enable row level security;
revoke all on clinic_finance.open_expense_saved_defs from public, anon, authenticated;

do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$'allowance', sh.a, 'max', sh.m,$a$,
          $b$'allowance', sh.a, 'max', sh.m, 'open_limits', clinic_finance.intermediate_register_of(sh.id) is not null,$b$],
    array[$a$if sh.a <= 0 or sh.m <= 0 then raise exception$a$,
          $b$if clinic_finance.intermediate_register_of(sh.id) is null and (sh.a <= 0 or sh.m <= 0) then raise exception$b$],
    array[$a$if amt > sh.m then raise exception$a$,
          $b$if amt > sh.m and clinic_finance.intermediate_register_of(sh.id) is null then raise exception$b$],
    array[$a$if amt > left_ then raise exception$a$,
          $b$if amt > left_ and clinic_finance.intermediate_register_of(sh.id) is null then raise exception$b$],
    array[$a$return jsonb_build_object('id', v, 'amount', amt, 'left', left_ - amt);$a$,
          $b$return jsonb_build_object('id', v, 'amount', amt, 'left', case when clinic_finance.intermediate_register_of(sh.id) is null then left_ - amt end);$b$]];
begin
  d := pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure);
  insert into clinic_finance.open_expense_saved_defs values ('public.clinic_finance_shift_expense(text,jsonb)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'clinic_finance_shift_expense anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare cu uuid; bu uuid; si uuid; sr uuid; rec text; x text; st jsonb; ol boolean;
begin
  select v into cu from oe_ctx where k = 'cu'; select v into bu from oe_ctx where k = 'bu'; select v into si from oe_ctx where k = 'si'; select v into sr from oe_ctx where k = 'sr';
  if si is null then return; end if;
  rec := cu::text || '/oe-dry-run.jpg';
  perform pg_temp.oe_as(cu);
  x := pg_temp.oe_spend(si, 1500, rec);
  insert into oe_res(chk, ok, detail) values ('02 after: 1500 on the intermediate register accepted (as reception)',
    x like 'ok %' and split_part(x, ' ', 2)::numeric = 1500
    and exists (select 1 from clinic_finance.requests q where q.shift_id = si and q.amount = 1500 and q.status = 'approved' and q.payload->>'source' = 'shift_allowance'), x);
  x := pg_temp.oe_spend(si, 1600, rec);
  insert into oe_res(chk, ok, detail) values ('03 after: 1600 more (past the 2000 allowance) accepted',
    x like 'ok %' and split_part(x, ' ', 2)::numeric = 1600
    and exists (select 1 from clinic_finance.requests q where q.shift_id = si and q.amount = 1600 and q.status = 'approved' and q.payload->>'source' = 'shift_allowance'), x);
  x := pg_temp.oe_spend(si, 2000, rec);
  insert into oe_res(chk, ok, detail) values ('04 after: above the proven cash (1900 left) refused', x like 'ERR%النقدية%', x);
  perform pg_temp.oe_as(bu); rec := bu::text || '/oe-dry-run.jpg';
  x := pg_temp.oe_spend(sr, 1500, rec);
  insert into oe_res(chk, ok, detail) values ('05 after: the collection drawer keeps its 1000 max', x like 'ERR%حد المصروف%', x);
  x := pg_temp.oe_spend(sr, 1000, rec);
  insert into oe_res(chk, ok, detail) values ('06 after: the collection drawer spends within its max',
    x like 'ok %' and split_part(x, ' ', 2)::numeric = 1000
    and exists (select 1 from clinic_finance.requests q where q.shift_id = sr and q.amount = 1000 and q.status = 'approved' and q.payload->>'source' = 'shift_allowance'), x);
  insert into oe_res(chk, ok, detail) select '07 post-review pending on every new expense', bool_and(post_review = 'pending') and count(*) = 3, count(*)::text
    from clinic_finance.requests where shift_id in (si, sr) and payload->>'source' = 'shift_allowance';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into oe_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 9, count(*) filter (where ok) || '/' || count(*) from oe_res;
select n, chk, ok, detail from oe_res order by n;
rollback;

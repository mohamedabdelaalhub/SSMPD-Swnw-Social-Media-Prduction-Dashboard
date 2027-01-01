-- Live dry-run of 20261226140000_statement_noncash_no_shift: ONE transaction that ends in ROLLBACK. Nothing is kept.
-- The migration body and the rollback body are copied verbatim (tests/statement-noncash-no-shift-sql.cjs checks it).
-- The real drawers are only read, and only counts are printed. The writes are on an invented branch with invented people, drawers and patient.
begin;
set local lock_timeout = '5s';
create temp table _r(n serial, step text, ok boolean, detail text);
create function pg_temp.stmt(p_who uuid, p_reg uuid, p_from date, p_to date) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin v := public.clinic_finance_account_statement(null, p_from, p_to, true, p_reg, 0, 500, null);
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create temp table _w(k text primary key, id uuid);
do $$ declare u uuid; g uuid; r text; begin
  foreach r in array array['super_admin', 'financial_manager', 'accountant', 'reception', 'reception2', 'nobody'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ncs-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ncs-' || left(u::text, 8) || '@invalid.test', 'تجربة كشف (rollback) ' || r, case when r in ('reception2', 'nobody') then 'reception' else r end, true) returning id into g;
    insert into _w values (r, g);
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete)
    select id, 'accounting', true, true, true, false from _w where k in ('financial_manager', 'accountant') on conflict do nothing;
end $$;
create temp table _defs as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f';
-- every real drawer, the last 35 days, before the change
create temp table _st(reg uuid, before_ jsonb, after_ jsonb);
create function pg_temp.real_(p_after boolean) returns void language plpgsql as $f$
declare g record; v jsonb; s uuid := (select id from _w where k = 'super_admin'); d date := (now() at time zone 'Africa/Cairo')::date; begin
  for g in select id, branch_id from clinic_finance.registers where account_code is not null loop
    insert into public.admin_active_branch(admin_id, branch_id) values (s, g.branch_id) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    v := pg_temp.stmt(s, g.id, d - 35, d);
    if p_after then update _st set after_ = v where reg = g.id; else insert into _st values (g.id, v, null); end if;
  end loop; end $f$;
select pg_temp.real_(false);
create temp table _tot as select (select count(*) from clinic_finance.entries) e, (select count(*) from clinic_reception.payments where shift_id is null) p, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) l;

-- >>> body >>>
do $patch$
declare f regprocedure; d text; n int; a text := $a$        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
$a$; b text := $b$        join clinic_finance.shifts fs on fs.id = case when p.shift_id is null then clinic_finance.no_shift_payment_shift(p.created_by, p.created_at)
          else (select rs.finance_shift_id from clinic_reception.shifts rs where rs.id = p.shift_id) end
$b$;
begin
  if to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') is null then raise exception 'طبّق 20261222090000 (إيصال من غير وردية لوردية واحدة) الأول'; end if;
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
  execute replace(d, a, b);
end $patch$;
-- <<< body <<<

select pg_temp.real_(true);
insert into _r(step, ok, detail)
select '1 one function changed, nobody''s rights did', count(*) = 1 and min(z.sig) ~ 'clinic_finance_account_statement' and bool_and(z.g is not distinct from b.g), string_agg(z.sig, ', ')
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  left join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail)
select '2 the real drawers, 35 days: everything but the non-cash section is the same, letter for letter', coalesce(bool_and(not before_ ? 'error' and not after_ ? 'error' and before_ - 'noncash' = after_ - 'noncash'), true),
  count(*) || ' drawers, errors ' || count(*) filter (where before_ ? 'error' or after_ ? 'error') || coalesce(' ' || max(after_->>'error'), '') from _st;
insert into _r(step, ok, detail)
with d as (select (now() at time zone 'Africa/Cairo')::date t),
 p as (select p.*, (p.created_at at time zone 'Africa/Cairo')::date as day from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live', d
        where p.method <> 'cash' and (p.created_at at time zone 'Africa/Cairo')::date between d.t - 35 and d.t),
 -- the owner of each receipt without a shift, worked out here on its own: the person's shifts at that moment, ordinary before main, then the latest
 o as (select p.id, p.amount, (array_agg(fs.register_id order by coalesce(fs.is_main, false), fs.opened_at desc, fs.id desc) filter (where fs.id is not null))[1] reg
         from p left join clinic_finance.shifts fs on fs.cashier_id = p.created_by and p.created_at >= fs.opened_at and p.created_at <= coalesce(fs.closed_at, now()) where p.shift_id is null group by p.id, p.amount),
 e as (select reg, count(*) n, sum(amount) a from o where reg is not null group by reg),
 q as (select s.reg, (s.before_#>>'{noncash,count}')::int bn, (s.after_#>>'{noncash,count}')::int an, (s.before_#>>'{noncash,total}')::numeric ba, (s.after_#>>'{noncash,total}')::numeric aa, coalesce(e.n, 0) en, coalesce(e.a, 0) ea
         from _st s left join e on e.reg = s.reg)
select '3 the real drawers: each one gained exactly its own receipts without a shift, each receipt once', coalesce(bool_and(q.an = q.bn + q.en and q.aa = q.ba + q.ea), true) and coalesce(sum(q.an - q.bn), 0) = (select count(*) from o where reg is not null),
  concat_ws(' / ', 'listed before ' || coalesce(sum(q.bn), 0), 'after ' || coalesce(sum(q.an), 0), 'without a shift ' || (select count(*) from o), 'recorded by someone with no shift, still out ' || (select count(*) from o where reg is null)) from q;

do $$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid[] := array[gen_random_uuid(), gen_random_uuid()]; s uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; code text; ac text[] := '{}'; i int;
  ws uuid; pt uuid; rr uuid; rs uuid; g uuid := (select id from _w where k = 'super_admin'); a uuid := (select id from _w where k = 'reception'); b uuid := (select id from _w where k = 'reception2'); o uuid := (select id from _w where k = 'nobody');
  fm uuid := (select id from _w where k = 'financial_manager'); acc uuid := (select id from _w where k = 'accountant'); t date := (now() at time zone 'Africa/Cairo')::date; v jsonb; w jsonb; x jsonb; y jsonb; c record; at text := 'people'; ref text := 'NCS-' || left(gen_random_uuid()::text, 8);
begin
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'NCS ' || br);
  insert into public.admin_branches(admin_id, branch_id) select id, br from _w on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawers';
  for i in 1..3 loop
    code := 'NCS' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); ac := ac || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'NCS dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'NCS main ' || m, 0, g, 'main', ac[3], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values
    (d[1], 'NCS drawer 1 ' || m, 0, g, 'collection', ac[1], a, m, br), (d[2], 'NCS drawer 2 ' || m, 0, g, 'collection', ac[2], b, m, br);
  -- «a»: drawer 1, ended but not closed yet, and drawer 2 opened after it (two cover the moment); «b»: drawer 2 before that, finished
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[1], d[1], a, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set opened_at = now() - interval '5 hours', ended_at = now() - interval '150 minutes' where id = s[1];   -- counted and handed over, not closed yet
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[2], d[2], b, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set opened_at = now() - interval '5 hours', ended_at = now() - interval '3 hours' where id = s[2];
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[3], d[2], b, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set cashier_id = a, opened_at = now() - interval '2 hours' where id = s[3];
  at := 'receipts';
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-' || ref, 'مريض تجربة — يتلغي', '', a) returning id into pt;
  insert into clinic_reception.registers(workspace_id, name, direction) values (ws, 'NCS ' || m, 'receive') returning id into rr;
  insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, finance_shift_id) values (ws, rr, a, s[1]) returning id into rs;
  for c in select * from (values
      (1, a, 'instapay', 40, 240), (2, a, 'wallet', 60, 200), (3, a, 'bank', 25, 180),   -- drawer 1 only
      (4, a, 'instapay', 7, 60),                                                          -- both shifts of «a» cover it: the later one, once
      (5, b, 'wallet', 11, 240),                                                          -- drawer 2, the other person
      (6, o, 'instapay', 900, 60),                                                        -- a person with no shift: nowhere
      (7, a, 'instapay', 800, 60 * 24 * 9)                                                -- before any shift: nowhere
    ) q(k, who, method, amount, ago) loop
    insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (ws, c.who, ref || '-' || c.k, 'dry-run/' || ref || '-' || c.k || '.jpg');
    insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, created_at) values (ws, pt, c.method, null, c.amount, ref || '-' || c.k, c.who, now() - make_interval(mins => c.ago));
  end loop;
  insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (ws, a, ref || '-P', 'dry-run/' || ref || '-P.jpg');
  insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, created_at) values (ws, pt, 'pos', rs, 90, ref || '-P', a, now() - interval '4 hours'), (ws, pt, 'cash', rs, 70, ref || '-C', a, now() - interval '4 hours');
  at := 'read';
  v := pg_temp.stmt(fm, d[1], t - 1, t); w := pg_temp.stmt(fm, d[2], t - 1, t); x := pg_temp.stmt(acc, d[1], t - 1, t); y := pg_temp.stmt(fm, m, t - 20, t);
  insert into _r(step, ok, detail) values
    ('4 drawer 1: InstaPay 40, wallet 60, transfer 25 without a shift + the card 90 of its shift = 4 receipts, 215; the cash 70 is not in it', v#>'{noncash,totals}' = '{"instapay": 40, "wallet": 60, "bank": 25, "pos": 90}'::jsonb and (v#>>'{noncash,count}')::int = 4 and (v#>>'{noncash,total}')::numeric = 215 and jsonb_array_length(v#>'{noncash,rows}') = 4,
      coalesce(v->>'error', concat_ws(' / ', v#>>'{noncash,totals}', v#>>'{noncash,count}'))),
    ('5 drawer 2: the other person''s 11, and the receipt of a moment two shifts cover (the later one): once, on this drawer only', w#>'{noncash,totals}' = '{"instapay": 7, "wallet": 11}'::jsonb and (w#>>'{noncash,count}')::int = 2,
      coalesce(w->>'error', concat_ws(' / ', w#>>'{noncash,totals}', w#>>'{noncash,count}'))),
    ('6 a receipt by someone without a shift, or before any shift, is on no drawer; the main safe has none', (y#>>'{noncash,count}')::int = 0 and position(ref || '-6' in v::text || w::text || y::text || pg_temp.stmt(fm, d[1], t - 20, t)::text || pg_temp.stmt(fm, d[2], t - 20, t)::text) = 0
      and position(ref || '-7' in pg_temp.stmt(fm, d[1], t - 20, t)::text || pg_temp.stmt(fm, d[2], t - 20, t)::text) = 0, coalesce(y->>'error', y#>>'{noncash,count}')),
    ('7 the drawer''s own balance is not touched by it', (v->>'closing')::numeric = 0 and (v->>'debit')::numeric = 0, concat_ws(' / ', v->>'closing', v->>'debit')),
    ('8 the accountant is answered as before (refused, this statement is for the reviewer); the receptionist is refused', x ? 'error' and pg_temp.stmt(a, d[1], t - 1, t) ? 'error', x->>'error');
exception when others then insert into _r(step, ok, detail) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm); end;
end $$;
insert into _r(step, ok, detail) select '9 no entry, no line and no real receipt was changed', (select count(*) from clinic_finance.entries) = e and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) = l
  and (select count(*) from clinic_reception.payments where shift_id is null and reference not like 'NCS-%') = p, null from _tot;

-- >>> rollback >>>
do $patch$
declare f regprocedure; d text; n int; a text := $a$        join clinic_finance.shifts fs on fs.id = case when p.shift_id is null then clinic_finance.no_shift_payment_shift(p.created_by, p.created_at)
          else (select rs.finance_shift_id from clinic_reception.shifts rs where rs.id = p.shift_id) end
$a$; b text := $b$        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
$b$;
begin
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
  execute replace(d, a, b);
end $patch$;
-- <<< rollback <<<
insert into _r(step, ok, detail)
select '10 the rollback file puts it back, letter for letter', count(*) = 0, string_agg(z.sig, ', ')
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  left join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail) select '99 all rows', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from _r;
select n, step, ok, detail from _r order by n;
rollback;

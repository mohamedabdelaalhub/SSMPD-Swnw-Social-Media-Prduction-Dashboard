-- Live dry-run of 20261226150000_noncash_other_readers: ONE transaction that ends in ROLLBACK. Nothing is kept.
-- The migration body and the rollback body are copied verbatim (tests/noncash-other-readers-sql.cjs checks it).
-- The real shifts are only read, and only counts are printed. The writes are on an invented branch with invented people, drawers and patient.
begin;
set local lock_timeout = '5s';
create temp table _r(n serial, step text, ok boolean, detail text);
create function pg_temp.ask(p_who uuid, p_fn text, p_from date default null, p_to date default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin if p_fn = 'report' then v := public.report_cash_closing(p_from, p_to, null); else v := public.clinic_finance_my_shift_collections(); end if;
  exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 300)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create temp table _w(k text primary key, id uuid);
do $$ declare u uuid; g uuid; r text; begin
  foreach r in array array['super_admin', 'financial_manager', 'accountant', 'reception', 'reception2', 'nobody'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'nco-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'nco-' || left(u::text, 8) || '@invalid.test', 'تجربة كشف (rollback) ' || r, case when r in ('reception2', 'nobody') then 'reception' else r end, true) returning id into g;
    insert into _w values (r, g);
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete)
    select id, 'accounting', true, true, true, false from _w where k in ('financial_manager', 'accountant') on conflict do nothing;
end $$;
create temp table _defs as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f';
-- the real closing report, the last 35 days, before the change
create temp table _rep as select pg_temp.ask((select id from _w where k = 'super_admin'), 'report', (now() at time zone 'Africa/Cairo')::date - 35, (now() at time zone 'Africa/Cairo')::date) b, null::jsonb a;
create temp table _tot as select (select count(*) from clinic_finance.entries) e, (select count(*) from clinic_reception.payments where shift_id is null) p, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) l;

-- >>> body >>>
do $patch$
declare q record; f regprocedure; d text; n int;
begin
  if to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') is null then raise exception 'طبّق 20261222090000 (إيصال من غير وردية لوردية واحدة) الأول'; end if;
  for q in select * from (values
    ('report_cash_closing', $a$      left join clinic_reception.payments p on p.shift_id = sh.id
$a$, $b$      left join (select y.method, y.amount, y.shift_id sid from clinic_reception.payments y where y.shift_id is not null
                 union all
                 select y.method, y.amount, (select z.id from clinic_reception.shifts z where z.workspace_id = y.workspace_id
                     and z.finance_shift_id = clinic_finance.no_shift_payment_shift(y.created_by, y.created_at) order by z.id limit 1)
                   from clinic_reception.payments y where y.shift_id is null and y.method <> 'cash' and y.created_at >= p_from::timestamp at time zone 'Africa/Cairo') p on p.sid = sh.id
$b$),
    ('clinic_finance_my_shift_collections', $a$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
$a$, $b$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.workspaces rw on rw.id=rp.workspace_id and rw.mode='live'
         where rp.shift_id is null and rp.method<>'cash' and rp.created_by=me and rp.created_at>=fs.opened_at and clinic_finance.no_shift_payment_shift(rp.created_by,rp.created_at)=fs.id
        union all
$b$)) t(fn, old_, new_) loop
    -- found by its text, exactly one, in public or behind the read-only wall (ro_inner)
    select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('ro_inner', 'public') and p.proname = q.fn and position(q.old_ in p.prosrc) > 0;
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', q.fn, n; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, q.old_, ''))) / length(q.old_) <> 1 then raise exception 'نقطة التعديل متكررة في % — مفيش حاجة اتطبقت', q.fn; end if;
    execute replace(d, q.old_, q.new_);
  end loop;
end $patch$;
-- <<< body <<<

update _rep set a = pg_temp.ask((select id from _w where k = 'super_admin'), 'report', (now() at time zone 'Africa/Cairo')::date - 35, (now() at time zone 'Africa/Cairo')::date);
insert into _r(step, ok, detail)
select '1 two functions changed, nobody''s rights did', count(*) = 2 and bool_and(z.sig ~ 'report_cash_closing|clinic_finance_my_shift_collections') and bool_and(z.g is not distinct from b.g), string_agg(z.sig, ', ')
  from (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(a::text, ',' order by a::text) from unnest(p.proacl) a) g
          from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'ro_inner') and p.prokind = 'f') z
  left join _defs b using (sig) where z.d is distinct from b.d or z.g is distinct from b.g;
insert into _r(step, ok, detail)
with x as (select v - 'instapay' - 'bank' k, count(*) n from _rep, jsonb_array_elements(b->'rows') v group by 1), y as (select v - 'instapay' - 'bank' k, count(*) n from _rep, jsonb_array_elements(a->'rows') v group by 1)
select '2 the real shifts, 35 days: everything but the InstaPay / wallet and bank columns is the same', not b ? 'error' and not a ? 'error' and not exists (select 1 from x full join y using (k) where x.n is distinct from y.n)
  and (b->'totals') - 'instapay' - 'bank' = (a->'totals') - 'instapay' - 'bank', coalesce(b->>'error', a->>'error', jsonb_array_length(a->'rows') || ' shifts') from _rep;
insert into _r(step, ok, detail)
with d as (select (now() at time zone 'Africa/Cairo')::date t),
 -- the owner of each receipt without a shift, worked out here on its own: the person's shifts at that moment, ordinary before main, then the latest
 o as (select p.id, p.method, p.amount, (array_agg(fs.id order by coalesce(fs.is_main, false), fs.opened_at desc, fs.id desc) filter (where fs.id is not null))[1] sid
         from clinic_reception.payments p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'
         left join clinic_finance.shifts fs on fs.cashier_id = p.created_by and p.created_at >= fs.opened_at and p.created_at <= coalesce(fs.closed_at, now())
        where p.shift_id is null and p.method <> 'cash' group by p.id, p.method, p.amount),
 e as (select coalesce(sum(o.amount) filter (where o.method in ('instapay', 'wallet')), 0) i, coalesce(sum(o.amount) filter (where o.method = 'bank'), 0) k, count(*) n
         from o, d where exists (select 1 from clinic_reception.shifts rs where rs.finance_shift_id = o.sid and (rs.opened_at at time zone 'Africa/Cairo')::date between d.t - 35 and d.t))
select '3 the real totals grew by exactly the receipts without a shift, each once', (a#>>'{totals,instapay}')::numeric - (b#>>'{totals,instapay}')::numeric = e.i and (a#>>'{totals,bank}')::numeric - (b#>>'{totals,bank}')::numeric = e.k,
  e.n || ' receipts, on no shift ' || (select count(*) from o where sid is null) || ', on a shift that is not in the reception list ' || (select count(*) from o where sid is not null and not exists (select 1 from clinic_reception.shifts rs where rs.finance_shift_id = o.sid)) from _rep, e;

do $$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid[] := array[gen_random_uuid(), gen_random_uuid()]; s uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; code text; ac text[] := '{}'; i int;
  ws uuid; pt uuid; rr uuid; rr2 uuid; rs uuid; g uuid := (select id from _w where k = 'super_admin'); a uuid := (select id from _w where k = 'reception'); b uuid := (select id from _w where k = 'reception2'); o uuid := (select id from _w where k = 'nobody');
  fm uuid := (select id from _w where k = 'financial_manager'); acc uuid := (select id from _w where k = 'accountant'); t date := (now() at time zone 'Africa/Cairo')::date; v jsonb; w jsonb; x jsonb; y jsonb; c record; at text := 'people'; ref text := 'NCO-' || left(gen_random_uuid()::text, 8);
begin
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'NCO ' || br);
  insert into public.admin_branches(admin_id, branch_id) select id, br from _w on conflict do nothing;
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  at := 'drawers';
  for i in 1..3 loop
    code := 'NCO' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); ac := ac || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'NCO dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'NCO main ' || m, 0, g, 'main', ac[3], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values
    (d[1], 'NCO drawer 1 ' || m, 0, g, 'collection', ac[1], a, m, br), (d[2], 'NCO drawer 2 ' || m, 0, g, 'collection', ac[2], b, m, br);
  -- «a»: drawer 1, ended but not closed yet, and drawer 2 opened after it (two cover the moment); «b»: drawer 2 before that, finished
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[1], d[1], a, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set opened_at = now() - interval '5 hours', ended_at = now() - interval '150 minutes' where id = s[1];   -- counted and handed over, not closed yet
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[2], d[2], b, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set opened_at = now() - interval '5 hours', ended_at = now() - interval '3 hours' where id = s[2];
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opening_book, branch_id) values (s[3], d[2], b, gen_random_uuid(), 0, br);
  update clinic_finance.shifts set cashier_id = a, opened_at = now() - interval '2 hours' where id = s[3];
  at := 'receipts';
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-' || ref, 'مريض تجربة — يتلغي', '', a) returning id into pt;
  insert into clinic_reception.registers(workspace_id, name, direction) values (ws, 'NCO ' || m, 'receive') returning id into rr;
  insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, finance_shift_id) values (ws, rr, a, s[1]) returning id into rs;
  insert into clinic_reception.registers(workspace_id, name, direction) values (ws, 'NCO 2 ' || m, 'receive') returning id into rr2;
  insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, finance_shift_id) values (ws, rr2, b, s[2]), (ws, rr2, a, s[3]);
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
  v := pg_temp.ask(g, 'report', t - 1, t); w := pg_temp.ask(a, 'mine'); x := pg_temp.ask(b, 'mine'); y := pg_temp.ask(o, 'mine');
  insert into _r(step, ok, detail)
  select '4 closing report: drawer 1 has InstaPay + wallet 100, bank 25, card 90, cash 70; drawer 2 has 11, then 7 for the later shift; each receipt once',
      count(*) = 3 and count(*) filter (where q->>'register' = 'NCO ' || m and (q->>'instapay')::numeric = 100 and (q->>'bank')::numeric = 25 and (q->>'pos')::numeric = 90 and (q->>'cash')::numeric = 70) = 1
      and count(*) filter (where q->>'register' = 'NCO 2 ' || m and (q->>'instapay')::numeric in (7, 11) and (q->>'bank')::numeric = 0 and (q->>'pos')::numeric = 0) = 2 and sum((q->>'instapay')::numeric) = 118,
      coalesce(v->>'error', string_agg(concat_ws('+', q->>'instapay', q->>'bank', q->>'pos', q->>'cash'), ' / '))
    from jsonb_array_elements(coalesce(v->'rows', '[]')) q where q->>'register' in ('NCO ' || m, 'NCO 2 ' || m);
  insert into _r(step, ok, detail)
  select '5 my shift, the first person: InstaPay 40 (1), wallet 60 (1), bank 25 (1), card 90, cash 70 on shift 1; InstaPay 7 on the later shift',
      jsonb_typeof(w) = 'array' and (select q->'methods' from jsonb_array_elements(w) q where q->>'shift_id' = s[1]::text) = '[{"amount": 25, "method": "bank", "receipts": 1}, {"amount": 70, "method": "cash", "receipts": 1}, {"amount": 40, "method": "instapay", "receipts": 1}, {"amount": 90, "method": "pos", "receipts": 1}, {"amount": 60, "method": "wallet", "receipts": 1}]'::jsonb
      and (select q->'methods' from jsonb_array_elements(w) q where q->>'shift_id' = s[3]::text) = '[{"amount": 7, "method": "instapay", "receipts": 1}]'::jsonb, left(w::text, 300);
  insert into _r(step, ok, detail) values
    ('6 my shift, the other person: only their own 11', x#>'{0,methods}' = '[{"amount": 11, "method": "wallet", "receipts": 1}]'::jsonb and jsonb_array_length(x) = 1, left(x::text, 200)),
    ('7 a person without a shift sees nothing, and their receipt is on nobody''s shift', y = '[]'::jsonb and position('900' in w::text || x::text) = 0, y::text),
    ('8 the receptionist is still refused the closing report', pg_temp.ask(a, 'report', t - 1, t) ? 'error', pg_temp.ask(a, 'report', t - 1, t)->>'error');
exception when others then insert into _r(step, ok, detail) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm); end;
end $$;
insert into _r(step, ok, detail) select '9 no entry, no line and no real receipt was changed', (select count(*) from clinic_finance.entries) = e and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines) = l
  and (select count(*) from clinic_reception.payments where shift_id is null and reference not like 'NCO-%') = p, null from _tot;

-- >>> rollback >>>
do $patch$
declare q record; f regprocedure; d text; n int;
begin
  for q in select * from (values
    ('report_cash_closing', $a$      left join (select y.method, y.amount, y.shift_id sid from clinic_reception.payments y where y.shift_id is not null
                 union all
                 select y.method, y.amount, (select z.id from clinic_reception.shifts z where z.workspace_id = y.workspace_id
                     and z.finance_shift_id = clinic_finance.no_shift_payment_shift(y.created_by, y.created_at) order by z.id limit 1)
                   from clinic_reception.payments y where y.shift_id is null and y.method <> 'cash' and y.created_at >= p_from::timestamp at time zone 'Africa/Cairo') p on p.sid = sh.id
$a$, $b$      left join clinic_reception.payments p on p.shift_id = sh.id
$b$),
    ('clinic_finance_my_shift_collections', $a$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.workspaces rw on rw.id=rp.workspace_id and rw.mode='live'
         where rp.shift_id is null and rp.method<>'cash' and rp.created_by=me and rp.created_at>=fs.opened_at and clinic_finance.no_shift_payment_shift(rp.created_by,rp.created_at)=fs.id
        union all
$a$, $b$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
$b$)) t(fn, old_, new_) loop
    -- found by its text, exactly one, in public or behind the read-only wall (ro_inner)
    select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('ro_inner', 'public') and p.proname = q.fn and position(q.old_ in p.prosrc) > 0;
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', q.fn, n; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, q.old_, ''))) / length(q.old_) <> 1 then raise exception 'نقطة التعديل متكررة في % — مفيش حاجة اتطبقت', q.fn; end if;
    execute replace(d, q.old_, q.new_);
  end loop;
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

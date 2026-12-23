-- LIVE DRY-RUN of 20261223234000_cash_limit_handed_over_surplus.sql — everything ROLLS BACK. PASS/FAIL only: no names, no real figures.
-- Run the WHOLE file as postgres, before the apply. Throwaway people and drawers only; the real open shifts are only read, before and after.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
create temp table t_before on commit drop as select s.id, s.register_id, clinic_finance.cash_limit(s.id) lim from clinic_finance.shifts s where s.status = 'open';
-- >>> body 20261223234000 >>>
set local lock_timeout = '5s';

do $$
declare d text; n int;
  a constant text := 'least(book.v,coalesce(physical.v,book.v))';
  b constant text := 'case when (select c.counted from last_count c)=0 then physical.v else least(book.v,coalesce(physical.v,book.v)) end';
begin
  if to_regprocedure('clinic_finance.cash_limit_before_surplus(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is null then raise exception 'طبّق 20261208920000 (حد الكاش بعد القفل) الأول'; end if;
  d := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'anchor in cash_limit found % times (md5 %): the live body changed, nothing applied', n, md5(d); end if;
  -- the exact previous body, for the rollback
  execute replace(replace(d, 'FUNCTION clinic_finance.cash_limit(', 'FUNCTION clinic_finance.cash_limit_before_surplus('), 'CREATE OR REPLACE', 'CREATE');
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.cash_limit_before_surplus(uuid) from public, anon, authenticated;

-- <<< body 20261223234000 <<<
-- one call exactly as the browser makes it, signed in as that person
create function pg_temp.as_(p_admin uuid, p_sql text, a1 text, a2 jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb;
begin
  select user_id::text into u from public.admins where id = p_admin;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute p_sql into v using a1, a2, gen_random_uuid();
  exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a throwaway reception account with its own drawer, made inside this transaction (rolled back), so the file runs at any hour and borrows nobody's drawer
create function pg_temp.drawer(p_branch uuid) returns table(reg uuid, who uuid, br uuid) language plpgsql as $f$
declare u uuid := gen_random_uuid(); a uuid; g uuid; acct text; tag text := left(u::text, 8);
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ss-dryrun-' || tag || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'ss-dryrun-' || tag || '@invalid.test', 'تجربة ورديات (rollback) ' || tag, 'reception', true) returning id into a;
  select r.id into g from clinic_finance.registers r where r.assigned_to = a and r.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة ورديات (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values ('درج تجربة ورديات (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.branch_id is not distinct from p_branch desc, m.created_at limit 1), p_branch) returning id into g;
  end if;
  if not clinic_finance.hand_in_drawer(g) or (select r.branch_id from clinic_finance.registers r where r.id = g) is distinct from p_branch then raise exception 'درج التجربة ما اتعملش صح'; end if;
  return query select g, a, p_branch;
end $f$;
do $$ declare b0 uuid; a1 record; a2 record; s1 uuid; s2 uuid; r uuid; e uuid; v jsonb; c0 bigint; l0 bigint;
  ph constant text := 'select public.clinic_finance_peer_handover($1, $2, $3)';
begin
  insert into t_res select '01 no open shift gets a lower limit', coalesce(bool_and(clinic_finance.cash_limit(b.id) >= b.lim), true), count(*) || ' open, ' || count(*) filter (where clinic_finance.cash_limit(b.id) <> b.lim) || ' changed' from t_before b;
  insert into t_res select '02 a limit moves only where the last close left the drawer empty', not exists (select 1 from t_before b where clinic_finance.cash_limit(b.id) <> b.lim
    and (select c.counted from clinic_finance.shifts c where c.register_id = b.register_id and c.closed_at is not null order by c.closed_at desc, c.id desc limit 1) is distinct from 0), '';
  insert into t_res select '03 a changed limit is never above the cash that came in since', not exists (select 1 from t_before b where clinic_finance.cash_limit(b.id) <> b.lim
    and clinic_finance.cash_limit(b.id) > greatest(0, (select sum(clinic_finance.shift_cash(q.id)) from clinic_finance.shifts q where q.register_id = b.register_id and q.closed_at is null))), '';
  select r.branch_id into b0 from clinic_finance.registers r where clinic_finance.hand_in_drawer(r.id) order by r.created_at, r.id limit 1;
  select * into a1 from pg_temp.drawer(b0); select * into a2 from pg_temp.drawer(b0);
  insert into public.admin_branches(admin_id, branch_id) values (a1.who, a1.br), (a2.who, a2.br) on conflict do nothing;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now() - interval '20 hours') returning id into s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a2.reg, a2.who, gen_random_uuid(), 0, now() - interval '20 hours') returning id into r;
  -- an hour ago: a shift's own difference counts the entries made before its end
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values ('dry_run', gen_random_uuid(), 'dry-run collect', s1, a1.who, now() - interval '1 hour') returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 30, 0), (e, '4110', 0, 30);
  -- the first shift hands over 50 against 30 in the book: a surplus of 20, its case waits
  v := pg_temp.as_(a1.who, ph, 'request', jsonb_build_object('from_shift', s1, 'to_shift', r, 'end_shift', true, 'counts', jsonb_build_object('50', 1), 'note', 'زيادة لقيتها في الدرج'));
  v := pg_temp.as_(a2.who, ph, 'accept', jsonb_build_object('id', v->>'id', 'counted', 50));
  insert into t_res select '04 fixture: closed with a surplus of 20, not decided', s.closed_at is not null and s.counted = 0 and exists (select 1 from clinic_finance.cash_cases c where c.shift_id = s1 and c.difference = 20 and c.status <> 'decided'),
    coalesce(v->>'error', v->>'status') || ' / ' || s.status || ' / counted ' || coalesce(s.counted::text, 'null') || ' / case ' || coalesce((select c.difference || ' ' || c.status from clinic_finance.cash_cases c where c.shift_id = s1), 'none') from clinic_finance.shifts s where s.id = s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (a1.reg, a1.who, gen_random_uuid(), 0, now()) returning id into s2;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', s2, a1.who) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 20, 0), (e, '4110', 0, 20);
  insert into t_res values ('05 the bug: the old limit of the next shift is 0', clinic_finance.cash_limit_before_surplus(s2) = 0, clinic_finance.cash_limit_before_surplus(s2)::text);
  insert into t_res values ('06 now the limit is the cash of that shift', clinic_finance.cash_limit(s2) = 20 and clinic_finance.shift_cash(s2) = 20, clinic_finance.cash_limit(s2)::text);
  select count(*) into c0 from clinic_finance.cash_cases; select count(*) into l0 from clinic_finance.lines;
  v := pg_temp.as_(a1.who, ph, 'options', '{}');
  insert into t_res values ('07 the hand-over screen shows it', case when v->'shift' ? 'available' then (v->'shift'->>'available')::numeric = 20 else clinic_finance.shift_cash(s2) = 20 and v->'shift' ? 'cash' end, coalesce(v->>'error', v->'shift'->>'available', 'hidden: blind count is on'));
  v := pg_temp.as_(a1.who, ph, 'request', jsonb_build_object('from_shift', s2, 'to_shift', r, 'amount', 21));
  insert into t_res values ('08 more than the drawer is still refused', v ? 'error', coalesce(v->>'error', v->>'status'));
  v := pg_temp.as_(a1.who, ph, 'request', jsonb_build_object('from_shift', s2, 'to_shift', r, 'amount', 15));
  insert into t_res values ('09 a part handover goes through', v->>'status' = 'pending', coalesce(v->>'error', v->>'status'));
  insert into t_res values ('10 the surplus case and the ledger were not touched', c0 = (select count(*) from clinic_finance.cash_cases) and l0 = (select count(*) from clinic_finance.lines), '');
exception when others then insert into t_res values ('00 fixture', false, sqlerrm);
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;

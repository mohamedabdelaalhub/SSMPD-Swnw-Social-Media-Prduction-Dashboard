-- Live dry-run of 20261213920000_intermediate_zero_handover — ONE transaction ending in ROLLBACK (nothing kept, no money moves).
-- On THROWAWAY registers/accounts/shifts created inside the transaction: a plain reception member (own JWT, role authenticated) ends an
-- EMPTY drawer to a second plain reception member's shift on a throwaway INTERMEDIATE register, through the real
-- public.clinic_finance_peer_handover. BEFORE the body the 0 is refused; AFTER: refused to a plain colleague and without a reason,
-- accepted to the intermediate register with a reason; only the receiver can accept (counted 0); no ledger line; sender shift submitted.
-- Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table zh_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table zh_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.zh_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
do $pre$
declare ca uuid; cu uuid; cb uuid; bu uuid; fm uuid; mainr uuid; a1 text; a2 text; a3 text; r1 uuid; r2 uuid; r3 uuid; s1 uuid; s2 uuid; s3 uuid; err text; r jsonb;
  zero jsonb := '{"200":"0","100":"0","50":"0","20":"0","10":"0","5":"0","1":"0","0.5":"0","0.25":"0"}'::jsonb;
begin
  -- two plain reception members with a login and no unreviewed shift (sender / intermediate receiver) + one more for the plain colleague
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
  insert into zh_res(chk, ok, detail) values ('00 fixture', ca is not null and cb is not null and mainr is not null, coalesce(left(ca::text, 8), '-') || ' → ' || coalesce(left(cb::text, 8), '-'));
  if ca is null or cb is null or mainr is null then return; end if;
  a1 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); a2 := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
  insert into clinic_finance.accounts(code, name, kind) values (a1, 'تجربة تسليم بصفر — يتلغي', 'asset'), (a2, 'تجربة خزينة وسيطة — يتلغي', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (a1, false, true), (a2, false, true);
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id)
  values ('تجربة درج فاضي — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, 'collection', a1, ca, mainr) returning id into r1;
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id)
  values ('تجربة خزينة وسيطة — تتلغي ' || left(gen_random_uuid()::text, 8), 0, fm, 'collection', a2, cb, mainr) returning id into r2;
  insert into clinic_finance.intermediate_registers(register_id) values (r2);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (r1, ca, gen_random_uuid(), 0) returning id into s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (r2, cb, gen_random_uuid(), 0) returning id into s2;
  insert into zh_ctx values ('cu', cu), ('bu', bu), ('s1', s1), ('s2', s2), ('r2', r2);
  -- BEFORE the body: 0 to the intermediate register is refused
  perform pg_temp.zh_as(cu);
  begin
    perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'end_shift', true, 'counts', zero, 'note', 'مفيش تحصيل (تجربة)'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into zh_res(chk, ok, detail) values ('01 before: 0 to the intermediate register refused (today)', err like '%مفيش كاش%', coalesce(err, 'accepted?!'));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null then
    raise exception 'طبّق التسليم بين الزملاء (20261118160000/20261122010000) والخزينة الوسيطة (20261206620000) الأول'; end if;
  if to_regclass('clinic_finance.zero_handover_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.zero_handover_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.zero_handover_saved_defs enable row level security;
revoke all on clinic_finance.zero_handover_saved_defs from public, anon, authenticated;

-- 1. the amount CHECK (found by its definition, not by name)
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'clinic_finance.peer_handovers'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) ~ '^CHECK \(\(amount > \(?0\)?(::numeric)?\)\)$';
  if c is null then raise exception 'peer_handovers amount check not found'; end if;
  insert into clinic_finance.zero_handover_saved_defs values ('constraint:' || c, pg_get_constraintdef((select oid from pg_constraint where conname = c and conrelid = 'clinic_finance.peer_handovers'::regclass)));
  execute format('alter table clinic_finance.peer_handovers drop constraint %I', c);
end $$;
alter table clinic_finance.peer_handovers add constraint peer_handovers_amount_check check (amount > 0 or (amount = 0 and end_of_shift));

-- 2. the base peer handover body
do $$
declare d text; p text; i int; n int;
  pairs text[][] := array[
    array[$a$if total <= 0 then raise exception 'مفيش كاش تسلّمه؛ اقفل الوردية عادي'; end if;$a$,
          $b$if total <= 0 and clinic_finance.intermediate_register_of(t.id) is null then raise exception 'مفيش كاش تسلّمه؛ اقفل الوردية عادي'; end if;
      if total = 0 and length(msg) < 5 then raise exception 'الدرج فاضي؟ اكتب السبب في الملاحظة (5 حروف على الأقل)'; end if;$b$],
    array[$a$insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', h.id, 'تسليم تحصيل لزميل', s.id, me) returning id into e;$a$,
          $b$if h.amount > 0 then   -- 20261213920000: a zero handover (intermediate register, end of shift) moves no money
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('treasury_transfer_out', h.id, 'تسليم تحصيل لزميل', s.id, me) returning id into e;$b$],
    array[$a$insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', h.amount, 0), (e, '1119', 0, h.amount);$a$,
          $b$insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', h.amount, 0), (e, '1119', 0, h.amount);
      end if;$b$],
    array[$a$'register', r.name, 'opened_at', x.opened_at)$a$,
          $b$'register', r.name, 'opened_at', x.opened_at, 'intermediate', clinic_finance.intermediate_register_of(x.id) is not null)$b$]];
begin
  d := pg_get_functiondef('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)'::regprocedure);
  insert into clinic_finance.zero_handover_saved_defs values ('clinic_finance.peer_handover_pre_main(text,jsonb,uuid)', d);
  p := d;
  for i in 1 .. array_length(pairs, 1) loop
    n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
    if n <> 1 then raise exception 'peer_handover_pre_main anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, pairs[i][1], pairs[i][2]);
  end loop;
  execute p;
end $$;
revoke all on function clinic_finance.peer_handover_pre_main(text, jsonb, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare cu uuid; bu uuid; s1 uuid; s2 uuid; r2 uuid; err text; r jsonb; h jsonb; nl int; st text; flag boolean; na int;
  zero jsonb := '{"200":"0","100":"0","50":"0","20":"0","10":"0","5":"0","1":"0","0.5":"0","0.25":"0"}'::jsonb;
begin
  select v into cu from zh_ctx where k = 'cu'; select v into bu from zh_ctx where k = 'bu'; select v into s1 from zh_ctx where k = 's1';
  select v into s2 from zh_ctx where k = 's2'; select v into r2 from zh_ctx where k = 'r2';
  if s1 is null then return; end if;
  -- options carries the flag (as the sender)
  perform pg_temp.zh_as(cu); err := null;
  begin perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('options', '{}'::jsonb, gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  select (c->>'intermediate')::boolean into flag from jsonb_array_elements(coalesce(r->'colleagues', '[]'::jsonb)) c where c->>'shift_id' = s2::text;
  insert into zh_res(chk, ok, detail) values ('02 options: the throwaway register flagged intermediate', err is null and flag, coalesce(err, flag::text, 'missing'));
  -- the same register NOT intermediate → old refusal
  update clinic_finance.intermediate_registers set active = false where register_id = r2; err := null;
  begin perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'end_shift', true, 'counts', zero, 'note', 'مفيش تحصيل (تجربة)'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into zh_res(chk, ok, detail) values ('03 after: 0 to a plain colleague still refused', err like '%مفيش كاش%', coalesce(err, 'accepted?!'));
  update clinic_finance.intermediate_registers set active = true where register_id = r2; err := null;
  -- no reason → refused
  begin perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'end_shift', true, 'counts', zero, 'note', 'لا'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into zh_res(chk, ok, detail) values ('04 after: 0 without a reason refused', err like '%اكتب السبب%', coalesce(err, 'accepted?!'));
  -- with a reason → pending 0
  err := null;
  begin perform set_config('role', 'authenticated', true);
    h := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'end_shift', true, 'counts', zero, 'note', 'مفيش تحصيل في الوردية (تجربة)'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into zh_res(chk, ok, detail) values ('05 after: 0 + reason to the intermediate register → pending 0 (as reception)',
    err is null and (h->>'amount')::numeric = 0 and h->>'status' = 'pending', coalesce(err, (h->>'amount') || ' ' || (h->>'status')));
  if h is null then return; end if;
  -- the sender cannot accept it
  err := null;
  begin perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h->>'id', 'counted', 0), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into zh_res(chk, ok, detail) values ('06 the sender cannot accept his own handover', err is not null, coalesce(err, 'accepted?!'));
  -- the receiver accepts counted 0
  perform pg_temp.zh_as(bu); err := null;
  begin perform set_config('role', 'authenticated', true);
    r := public.clinic_finance_peer_handover('accept', jsonb_build_object('id', h->>'id', 'counted', 0), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  select count(*) into nl from clinic_finance.entries where source_id = (h->>'id')::uuid;
  select status into st from clinic_finance.shifts where id = s1;
  select count(*) into na from clinic_finance.audit where entity_id = (h->>'id')::uuid and action in ('peer_handover_request', 'peer_handover_accept');
  insert into zh_res(chk, ok, detail) values ('07 receiver accepts 0 (as reception) → no entry, sender shift submitted, 2 audit rows',
    err is null and r->>'status' = 'accepted' and nl = 0 and st = 'submitted' and na = 2, coalesce(err, (r->>'status') || ' entries ' || nl || ' shift ' || st || ' audit ' || na));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into zh_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 8, count(*) filter (where ok) || '/' || count(*) from zh_res;
select n, chk, ok, detail from zh_res order by n;
rollback;

-- LIVE DRY-RUN of 20261223236000_safe_live_book.sql — everything ROLLS BACK. As postgres. No names, no real amounts printed.
-- Throwaway registers, accounts and shifts; the real main safe is only read (row 02). Every row must be ok = true.
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.prokind = 'f' and n.nspname = 'clinic_finance' and (p.proname = 'handover_expected' or p.proname like 'safe\_%' or p.proname = 'carries_cash');
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.handover_expected()') is null or to_regprocedure('clinic_finance.shift_available(uuid)') is null
     or to_regprocedure('clinic_finance.treasury_balance(uuid)') is null or to_regprocedure('clinic_finance.is_cash_account(text)') is null then
    raise exception 'طبّق فرق كل تسليم (20261218160000) الأول'; end if;
end $$;

-- registers whose cash stays in them from one shift to the next (every other collection drawer opens at 0, 20261218010000)
create function clinic_finance.carries_cash(p_register uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v boolean;
begin
  select r.treasury_kind = 'main' into v from clinic_finance.registers r where r.id = p_register;
  if not coalesce(v, false) and to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into v using p_register;
  end if;
  return coalesce(v, false);
end $$;
revoke all on function clinic_finance.carries_cash(uuid) from public, anon, authenticated;

create function clinic_finance.safe_book_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_finance.entries%rowtype; s clinic_finance.shifts%rowtype; t record; v numeric := new.debit - new.credit;
begin
  if v = 0 or not clinic_finance.is_cash_account(new.account) then return null; end if;
  select * into e from clinic_finance.entries where id = new.entry_id;
  if e.shift_id is null then return null; end if;
  select * into s from clinic_finance.shifts where id = e.shift_id;
  if s.status = 'open' or not clinic_finance.carries_cash(s.register_id) then return null; end if;
  for t in update clinic_finance.shifts x set opening_book = x.opening_book + v
            where x.register_id = s.register_id and x.status = 'open' and x.id <> s.id and x.opened_at >= s.opened_at returning x.id, x.opening_book loop
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), e.created_by), 'safe_opening_moved', t.id,
      jsonb_build_object('amount', v, 'opening_book', t.opening_book, 'entry_id', e.id, 'source', e.source, 'on_shift', s.id));
  end loop;
  return null;
end $$;
revoke all on function clinic_finance.safe_book_follow() from public, anon, authenticated;
create trigger zz_safe_book_follow after insert on clinic_finance.lines for each row execute function clinic_finance.safe_book_follow();

create function clinic_finance.safe_close_align() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare own numeric; book numeric;
begin
  if old.status <> 'open' or new.status = 'open' or not clinic_finance.carries_cash(new.register_id) then return new; end if;
  select coalesce(sum(l.debit - l.credit), 0) into own from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
   where e.shift_id = new.id and clinic_finance.is_cash_account(l.account);
  book := clinic_finance.treasury_balance(new.register_id) - own;
  if new.opening_book is distinct from book then
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), new.cashier_id), 'safe_opening_aligned', new.id,
      jsonb_build_object('from', new.opening_book, 'to', book));
    new.opening_book := book;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.safe_close_align() from public, anon, authenticated;
create trigger ab_safe_close_align before update of status on clinic_finance.shifts for each row execute function clinic_finance.safe_close_align();

create function clinic_finance.safe_close_case() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v numeric;
begin
  if old.status <> 'open' or new.status = 'open' or new.counted is null or not clinic_finance.carries_cash(new.register_id) then return null; end if;
  v := new.counted - clinic_finance.shift_cash(new.id);
  if v <> 0 then insert into clinic_finance.cash_cases(shift_id, difference) values (new.id, v) on conflict (shift_id) do nothing; end if;
  return null;
end $$;
revoke all on function clinic_finance.safe_close_case() from public, anon, authenticated;
create trigger ab_safe_close_case after update of status on clinic_finance.shifts for each row execute function clinic_finance.safe_close_case();

create table clinic_finance.safe_live_book_saved_defs (name text primary key, def text not null);
alter table clinic_finance.safe_live_book_saved_defs enable row level security;
revoke all on clinic_finance.safe_live_book_saved_defs from public, anon, authenticated;
do $$
declare d text := pg_get_functiondef('clinic_finance.handover_expected()'::regprocedure);
  a constant text := $a$  if new.counts is not null then
    new.expected_amount := greatest(avail, 0);$a$;
  b constant text := $b$  if new.counts is not null then
    -- a counted amount above the drawer's book needs a written reason (20261223236000): the note of the hand-over, or of the shift it ends
    if new.amount > greatest(avail, 0) + 0.001 and length(btrim(coalesce(case when tg_table_name = 'peer_handovers' then to_jsonb(new)->>'note' end,
         (select s.note from clinic_finance.shifts s where s.id = new.from_shift and s.ended_at is not null), ''))) < 5 then
      raise exception 'الدرج فيه % ج.م حسب الدفاتر، وانت بتسلّم % (زيادة %). راجع لو المبلغ ده اتسلّم قبل كده. لو الزيادة حقيقية اكتب سببها في الملاحظة وسلّم تاني',
        greatest(avail, 0), new.amount, new.amount - greatest(avail, 0) using hint = 'over_book';
    end if;
    new.expected_amount := greatest(avail, 0);$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في handover_expected اتغيّرت (md5 %)', md5(d); end if;
  insert into clinic_finance.safe_live_book_saved_defs values ('handover_expected', d);
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.handover_expected() from public, anon, authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
create function pg_temp.entry(p_shift uuid, p_src text, p_v numeric, p_who uuid) returns void language plpgsql as $f$ declare e uuid := gen_random_uuid(); begin
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by) values (e, p_src, gen_random_uuid(), 'dry-run', p_shift, p_who);
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', greatest(p_v, 0), greatest(-p_v, 0)), (e, case when p_v > 0 then '4119' else '5227' end, greatest(-p_v, 0), greatest(p_v, 0));
end $f$;
do $$
declare res jsonb := '[]'; at text := 'fixture'; u uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); a uuid; a2 uuid; src clinic_finance.registers%rowtype; safe uuid; drawer uuid; drawer2 uuid; s1 uuid; s2 uuid; s3 uuid; h uuid; msg text; hnt text; c numeric; d numeric; acct text; g uuid; i int;
begin
begin
  res := res || jsonb_build_array(jsonb_build_array('01 applied, helpers closed to users', not has_function_privilege('authenticated', 'clinic_finance.carries_cash(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_finance.safe_book_follow()', 'execute') and not has_function_privilege('authenticated', 'clinic_finance.handover_expected()', 'execute'), ''));
  res := res || jsonb_build_array(jsonb_build_array('02 info: open safe shifts whose expected already differs from the live book', true,
    (select count(*) from clinic_finance.shifts s where s.status = 'open' and clinic_finance.carries_cash(s.register_id) and clinic_finance.shift_cash(s.id) <> clinic_finance.treasury_balance(s.register_id))::text));
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'lb-a-' || left(u::text, 8) || '@invalid.test', now(), now()), (u2, 'authenticated', 'authenticated', 'lb-b-' || left(u2::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'lb-a-' || left(u::text, 8) || '@invalid.test', 'تجربة خزنة 1 (rollback)', 'reception', true) returning id into a;
  insert into public.admins(user_id, email, name, role, active) values (u2, 'lb-b-' || left(u2::text, 8) || '@invalid.test', 'تجربة خزنة 2 (rollback)', 'reception', true) returning id into a2;
  -- a safe that carries its cash and two drawers: copies of the register rows, without their guards
  at := 'throwaway registers';
  execute 'set local session_replication_role = replica';
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.account_code is not null order by r.created_at limit 1;
  for i in 1..3 loop
    g := gen_random_uuid(); acct := src.account_code || '9' || i;
    while exists (select 1 from clinic_finance.accounts x where x.code = acct) loop acct := acct || '9'; end loop;
    insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(x) || jsonb_build_object('code', acct, 'name', 'LB dry-run'))).* from clinic_finance.accounts x where x.code = src.account_code;
    insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(x) || jsonb_build_object('code', acct, 'is_system', false))).* from clinic_finance.account_config x where x.code = src.account_code;
    insert into clinic_finance.cash_accounts(code) values (acct);
    insert into clinic_finance.registers select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(src) || jsonb_build_object('id', g, 'name', 'LB dry-run ' || g, 'account_code', acct,
        'assigned_to', case when i = 3 then a2 else a end))).*;
    if i = 1 then safe := g; elsif i = 2 then drawer := g; else drawer2 := g; end if;
  end loop;
  -- one main safe per branch, so the throwaway safe is of the other kind that carries its cash (a custody register, switched off)
  insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active) values (safe, a, current_date, false);
  execute 'set local session_replication_role = origin';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  at := 'late entry on an earlier safe shift';
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, is_main) values (safe, a, gen_random_uuid(), 0, true) returning id into s1;
  perform pg_temp.entry(s1, 'dry_run', 50, a);
  update clinic_finance.shifts set counted = 50, status = 'submitted', ended_at = now(), closed_at = now() where id = s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, is_main, opened_at) values (safe, a, gen_random_uuid(), 50, true, now() + interval '1 second') returning id into s2;
  perform pg_temp.entry(s1, 'cash_case_settlement', -30, a);
  res := res || jsonb_build_array(jsonb_build_array('03 a settlement on an earlier shift reaches the open one: expected 20 = the live book', clinic_finance.shift_cash(s2) = 20 and clinic_finance.treasury_balance(safe) = 20
    and exists (select 1 from clinic_finance.audit x where x.entity_id = s2 and x.action = 'safe_opening_moved'), clinic_finance.shift_cash(s2)::text));
  at := 'count above the live book';
  update clinic_finance.shifts set counted = 50, status = 'submitted', ended_at = now(), closed_at = now() where id = s2;
  select difference into d from clinic_finance.cash_cases where shift_id = s2;
  res := res || jsonb_build_array(jsonb_build_array('04 the count that used to pass in silence opens a +30 case', d is not distinct from 30, coalesce(d::text, 'no case')));
  at := 'stale opening';
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, is_main, opened_at) values (safe, a, gen_random_uuid(), 99, true, now() + interval '2 seconds') returning id into s3;
  update clinic_finance.shifts set counted = 20, status = 'submitted', ended_at = now(), closed_at = now() where id = s3;
  res := res || jsonb_build_array(jsonb_build_array('05 a wrong opening is put right at the close: 20 counted = the live book, no case', not exists (select 1 from clinic_finance.cash_cases where shift_id = s3) and clinic_finance.shift_cash(s3) = 20, clinic_finance.shift_cash(s3)::text));
  at := 'drawers';
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (drawer, a, gen_random_uuid(), 0) returning id into s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (drawer2, a2, gen_random_uuid(), 0) returning id into s2;
  perform pg_temp.entry(s1, 'dry_run', 10, a);
  perform set_config('swnw.handover_counts', '{"10":1}', true);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s1, s2, 10, false, '', a, gen_random_uuid()) returning id into h;
  res := res || jsonb_build_array(jsonb_build_array('06 what the drawer holds is handed over without a reason', h is not null, ''));
  msg := null;
  begin insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s1, s2, 10, false, '', a, gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('07 the same 10 again is refused, with the figures', coalesce(hnt = 'over_book' and msg like '%زيادة 10%', false), coalesce(msg, 'accepted')));
  msg := null;
  begin insert into clinic_finance.treasury_transfers(from_shift, to_register, amount, reference, reason, created_by) values (s1, safe, 10, 'DRY-' || left(gen_random_uuid()::text, 8), 'تسليم نهاية الوردية', a);
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('08 also refused to the main safe: the automatic text is not a reason', coalesce(hnt = 'over_book', false), coalesce(msg, 'accepted')));
  h := null; insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s1, s2, 10, false, 'تحصيل لسه ما اتسجلش', a, gen_random_uuid()) returning id, difference into h, d;
  res := res || jsonb_build_array(jsonb_build_array('09 a real surplus with its reason still goes through, difference +10', h is not null and d = 10, coalesce(d::text, '-')));
  at := 'an earlier undecided surplus';
  perform pg_temp.entry(s1, 'treasury_transfer_out', -20, a);
  update clinic_finance.shifts set ended_at = now() where id = s1;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (drawer, a, gen_random_uuid(), -10, now() + interval '3 seconds') returning id into s3;
  perform pg_temp.entry(s3, 'dry_run', 10, a);
  c := clinic_finance.treasury_balance(drawer); msg := null; h := null; d := null;
  begin insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s3, s2, 15, false, '', a, gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text; end;
  begin insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, end_of_shift, note, created_by, token) values (s3, s2, 10, false, '', a, gen_random_uuid()) returning id, difference into h, d;
  exception when others then get stacked diagnostics hnt = message_text; end;
  res := res || jsonb_build_array(jsonb_build_array('11 an earlier surplus of 10 is undecided (drawer book 0): today''s 10 needs no reason, 15 is refused as 5 over',
    c = 0 and h is not null and d = 0 and coalesce(msg like '%الدرج فيه 10%زيادة 5%', false), 'drawer book ' || c || ' / ' || coalesce(msg, 'accepted') || case when h is null then ' / ' || coalesce(hnt, '') else '' end));
  perform set_config('swnw.handover_counts', '', true);
exception when others then
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z->>0, (z->>1)::boolean, z->>2 from jsonb_array_elements(res) with ordinality w(z, o) order by o;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_live_book_saved_defs') is null then raise exception '20261223236000 مش متطبّق'; end if;
  execute (select def from clinic_finance.safe_live_book_saved_defs where name = 'handover_expected');
end $$;
drop trigger zz_safe_book_follow on clinic_finance.lines;
drop trigger ab_safe_close_align on clinic_finance.shifts;
drop trigger ab_safe_close_case on clinic_finance.shifts;
drop function clinic_finance.safe_book_follow();
drop function clinic_finance.safe_close_align();
drop function clinic_finance.safe_close_case();
drop function clinic_finance.carries_cash(uuid);
drop table clinic_finance.safe_live_book_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into _r(step, ok, detail) select '10 rollback restores the exact body and grants', count(*) = 0, coalesce(string_agg(coalesce(d.sig, z.sig), ', '), 'exact')
  from _defs d full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce(p.proacl::text, '') a from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where p.prokind = 'f' and n.nspname = 'clinic_finance' and (p.proname = 'handover_expected' or p.proname like 'safe\_%' or p.proname = 'carries_cash')) z on z.sig = d.sig
  where d.sig is null or z.sig is null or d.m <> z.m or d.a <> z.a;
select step, ok, detail from _r order by n;
rollback;

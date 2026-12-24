-- LIVE DRY-RUN of 20261224250000_late_shortage_fresh_count.sql — everything ROLLS BACK. No names, no real amounts printed.
-- Throwaway people (@invalid.test) and one throwaway safe (a switched-off custody register: the kind that carries its cash). Every row must be ok = true.
-- Takes lock_day: after closing only.
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner');
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.case_count_overrides') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null
     or to_regprocedure('clinic_finance.case_todo(uuid)') is null or to_regprocedure('public.clinic_finance_case_settle(text,jsonb,uuid)') is null then
    raise exception 'طبّق رصيد الخزنة الحي (20261223236000) وقرار الفروق (20261223235000) الأول'; end if;
end $$;

-- the last counted close of the case's safe, from the case's own shift on. missing = the safe's book up to that close, as it is NOW (so a settlement
-- posted since then on an older shift is already out of it), minus what was counted. No row: not a shortage of a safe that carries its cash.
create function clinic_finance.case_last_count(p_case uuid) returns table(shift_id uuid, counted_at timestamptz, counted numeric, book numeric, missing numeric, later boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with k as (select c.difference, s.id, s.register_id, s.opened_at from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id
              where c.id = p_case and c.difference < 0 and clinic_finance.carries_cash(s.register_id)),
  z as (select x.id, x.opened_at, x.counted, coalesce(x.closed_at, x.ended_at, x.opened_at) at, x.register_id, x.id <> k.id later
          from clinic_finance.shifts x join k on x.register_id = k.register_id
         where x.status <> 'open' and x.counted is not null and (x.opened_at, x.id) >= (k.opened_at, k.id) order by x.opened_at desc, x.id desc limit 1)
  select z.id, z.at, z.counted, b.v, b.v - z.counted, z.later
    from z cross join lateral (select coalesce(sum(l.debit - l.credit), 0) v
      from clinic_finance.shifts s join clinic_finance.entries e on e.shift_id = s.id join clinic_finance.lines l on l.entry_id = e.id
     where s.register_id = z.register_id and (s.opened_at, s.id) <= (z.opened_at, z.id) and clinic_finance.is_cash_account(l.account)
       -- cash that moved after that count is not part of it
       and not (s.id = z.id and e.source in ('treasury_transfer_out', 'treasury_binding') and e.created_at > z.at)) b
$$;
revoke all on function clinic_finance.case_last_count(uuid) from public, anon, authenticated;

-- the owner's written word to go on against the last count. It is good for that count only: a new count asks again.
create table clinic_finance.case_count_overrides(
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references clinic_finance.cash_cases(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  counted numeric(14,2) not null,
  book numeric(14,2) not null,
  reason text not null check (length(btrim(reason)) between 5 and 500),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  unique (case_id, shift_id)
);
alter table clinic_finance.case_count_overrides enable row level security;
revoke all on clinic_finance.case_count_overrides from public, anon, authenticated;

create function clinic_finance.case_count_check(p_case uuid) returns void
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q record;
begin
  select * into q from clinic_finance.case_last_count(p_case);
  if not found or q.missing > 0 then return; end if;
  if exists (select 1 from clinic_finance.case_count_overrides o where o.case_id = p_case and o.shift_id = q.shift_id) then return; end if;
  raise exception 'آخر عدّة للخزنة (%) كانت % ج.م، والدفتر لحد العدّة دي % ج.م — يعني مفيش عجز باين. عدّوا الخزنة تاني بإيديكم واقفلوا الوردية بالعدد الحقيقي: لو لسه ناقصة التسوية هتكمّل، ولو مظبوطة اقفلوا الفرق ده «طلب تصحيح السجلات»',
    to_char(q.counted_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), trim_scale(q.counted), trim_scale(q.book) using hint = 'count_first';
end $$;
revoke all on function clinic_finance.case_count_check(uuid) from public, anon, authenticated;

create function public.clinic_finance_case_count_override(p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q record; why text := btrim(coalesce(p_reason, ''));
begin
  if me is null or not public.has_role('super_admin') then raise exception 'التكملة من غير عدّة جديدة لصاحب المركز بس' using errcode = '42501'; end if;
  if length(why) not between 5 and 500 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason'; end if;
  perform clinic_finance.lock_day();
  if not exists (select 1 from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id
                  where k.id = p_id and k.settle_status is distinct from 'approved' and clinic_finance.branch_visible(s.branch_id)) then
    raise exception 'الفرق غير موجود أو اتسوّى خلاص'; end if;
  select * into q from clinic_finance.case_last_count(p_id);
  if not found or q.missing > 0 then raise exception 'الفرق ده مش محتاج استثناء — كمّل التسوية عادي'; end if;
  insert into clinic_finance.case_count_overrides(case_id, shift_id, counted, book, reason, created_by) values (p_id, q.shift_id, q.counted, q.book, why, me)
    on conflict on constraint case_count_overrides_case_id_shift_id_key do nothing;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_count_override', p_id,
    jsonb_build_object('reason', why, 'counted', q.counted, 'book', q.book, 'count_shift', q.shift_id));
  return jsonb_build_object('id', p_id, 'counted', q.counted, 'book', q.book, 'counted_at', q.counted_at);
end $$;
revoke all on function public.clinic_finance_case_count_override(uuid, text) from public, anon;
grant execute on function public.clinic_finance_case_count_override(uuid, text) to authenticated;

-- a safe keeps its cash, so an unsettled shortage is inside every later count too: settle no more than the last count really misses (else the same
-- money is written off once per case). Only lowers an amount; when nothing is missing the amount stays and case_count_check gives the reason.
alter function clinic_finance.case_settle_amount(uuid) rename to case_settle_amount_before_count;
revoke all on function clinic_finance.case_settle_amount_before_count(uuid) from public, anon, authenticated;
create function clinic_finance.case_settle_amount(p_case uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when a.v > 0 then least(a.v, coalesce((select q.missing from clinic_finance.case_last_count(p_case) q where q.missing > 0), a.v)) else a.v end
    from (select clinic_finance.case_settle_amount_before_count(p_case) v) a
$$;
revoke all on function clinic_finance.case_settle_amount(uuid) from public, anon, authenticated;

create table clinic_finance.late_shortage_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.late_shortage_saved_defs enable row level security;
revoke all on clinic_finance.late_shortage_saved_defs from public, anon, authenticated;
do $$
declare f constant text := 'public.clinic_finance_case_settle(text,jsonb,uuid)'; d text := pg_get_functiondef(f::regprocedure); x record; n int;
begin
  insert into clinic_finance.late_shortage_saved_defs values (f, d);
  for x in select * from (values
    ($a$    update clinic_finance.cash_cases set settle_status = 'pending',$a$, $b$    if k <> 'surplus_income' then perform clinic_finance.case_count_check(c.id); end if;
    update clinic_finance.cash_cases set settle_status = 'pending',$b$),
    ($a$      amt := clinic_finance.case_settle_amount(c.id);$a$, $b$      if c.settle_kind <> 'surplus_income' then perform clinic_finance.case_count_check(c.id); end if;
      amt := clinic_finance.case_settle_amount(c.id);$b$)) t(a, b) loop
    n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'نقطة الربط في clinic_finance_case_settle موجودة % مرة — النسخة الحية اتغيّرت (md5 %)', n, md5(d); end if;
    d := replace(d, x.a, x.b);
  end loop;
  execute d;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.entry(p_shift uuid, p_v numeric, p_who uuid) returns void language plpgsql as $f$ declare e uuid := gen_random_uuid(); begin
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by) values (e, 'dry_run', gen_random_uuid(), 'dry-run', p_shift, p_who);
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', p_v, 0), (e, '4119', 0, p_v);
end $f$;
create function pg_temp.act(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
do $$
declare res jsonb := '[]'; at text := 'fixture'; us uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; ad uuid[] := '{}'; one uuid; src clinic_finance.registers%rowtype; safe uuid := gen_random_uuid();
  acct text; s1 uuid; s2 uuid; s3 uuid; c1 uuid; c3 uuid; msg text; hnt text; i int; j jsonb; bal numeric;
begin
begin
  for i in 1..3 loop
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (us[i], 'authenticated', 'authenticated', 'ls-' || i || left(us[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (us[i], 'ls-' || i || left(us[i]::text, 8) || '@invalid.test', 'تجربة عجز ' || i || ' (rollback)', 'super_admin', true) returning id into one;
    ad := ad || one;
  end loop;
  at := 'throwaway safe';
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.account_code is not null order by r.created_at limit 1;
  acct := src.account_code || '91'; while exists (select 1 from clinic_finance.accounts x where x.code = acct) loop acct := acct || '9'; end loop;
  insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(x) || jsonb_build_object('code', acct, 'name', 'LS dry-run'))).* from clinic_finance.accounts x where x.code = src.account_code;
  insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(x) || jsonb_build_object('code', acct, 'is_system', false))).* from clinic_finance.account_config x where x.code = src.account_code
    on conflict (code) do nothing;
  insert into clinic_finance.registers select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(src) || jsonb_build_object('id', safe, 'name', 'LS dry-run ' || left(safe::text, 8), 'account_code', acct, 'assigned_to', ad[1]))).*;
  insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active) values (safe, ad[1], current_date, false);
  perform pg_temp.act(us[1]);
  at := 'a count of 0, then a count equal to the book';
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (safe, ad[1], gen_random_uuid(), 0, now() - interval '3 hours') returning id into s1;
  perform pg_temp.entry(s1, 900, ad[1]);
  update clinic_finance.shifts set counted = 0, status = 'submitted', ended_at = now() - interval '2 hours', closed_at = now() - interval '2 hours' where id = s1;
  select id into c1 from clinic_finance.cash_cases where shift_id = s1;
  res := res || jsonb_build_array(jsonb_build_array('01 the shortage case of 900 is there', c1 is not null and clinic_finance.case_settle_amount(c1) = 900, ''));
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (safe, ad[1], gen_random_uuid(), 900, now() - interval '2 hours' + interval '1 second') returning id into s2;
  perform pg_temp.entry(s2, 100, ad[1]);
  update clinic_finance.shifts set counted = 1000, status = 'submitted', ended_at = now() - interval '1 hour', closed_at = now() - interval '1 hour' where id = s2;
  perform pg_temp.act(us[2]);
  begin perform public.clinic_finance_case_decide(c1, 'center', 'تجربة تسوية', null, gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('02 refused: the last count equals the book', coalesce(hnt = 'count_first', false), coalesce(msg, 'accepted')));
  at := 'the owner goes on with a reason';
  perform public.clinic_finance_case_count_override(c1, 'سبب مكتوب للتجربة');
  perform public.clinic_finance_case_decide(c1, 'center', 'تجربة تسوية', null, gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('03 with the owner''s reason the request is filed', (select settle_status = 'pending' from clinic_finance.cash_cases where id = c1), ''));
  at := 'a fresh count, still short';
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book, opened_at) values (safe, ad[1], gen_random_uuid(), 1000, now() - interval '1 hour' + interval '1 second') returning id into s3;
  update clinic_finance.shifts set counted = 400, status = 'submitted', ended_at = now() - interval '1 minute', closed_at = now() - interval '1 minute' where id = s3;
  select id into c3 from clinic_finance.cash_cases where shift_id = s3;
  res := res || jsonb_build_array(jsonb_build_array('04 the fresh count misses 600: no more than that is settled', clinic_finance.case_settle_amount(c1) = 600, clinic_finance.case_settle_amount(c1)::text));
  perform pg_temp.act(us[3]);
  j := public.clinic_finance_case_settle('review', jsonb_build_object('id', c1, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
  bal := clinic_finance.treasury_balance(safe);
  res := res || jsonb_build_array(jsonb_build_array('05 approved by another person: the book is what was counted', j->>'settle_status' = 'approved' and bal = 400, bal::text));
  msg := null; hnt := null;
  begin perform public.clinic_finance_case_decide(c3, 'center', 'تجربة تكرار', null, gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('06 the same shortage in the next case is not written off again', coalesce(hnt = 'count_first', false) and clinic_finance.treasury_balance(safe) = 400, coalesce(msg, 'accepted')));
  res := res || jsonb_build_array(jsonb_build_array('07 info: open shortage cases of the real safes that now need a fresh count', true,
    (select count(*) from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id cross join lateral clinic_finance.case_last_count(k.id) q
      where s.register_id <> safe and clinic_finance.case_todo(k.id) is not null and q.missing <= 0)::text));
  res := res || jsonb_build_array(jsonb_build_array('08 rights', has_function_privilege('authenticated', 'public.clinic_finance_case_count_override(uuid,text)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_finance_case_count_override(uuid,text)', 'execute') and not has_function_privilege('authenticated', 'clinic_finance.case_last_count(uuid)', 'execute')
    and not has_table_privilege('authenticated', 'clinic_finance.case_count_overrides', 'select'), ''));
exception when others then
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z->>0, (z->>1)::boolean, z->>2 from jsonb_array_elements(res) with ordinality w(z, o) order by o;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare x record;
begin
  if to_regclass('clinic_finance.late_shortage_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for x in select * from clinic_finance.late_shortage_saved_defs loop execute x.def; end loop;
end $$;
drop function public.clinic_finance_case_count_override(uuid, text);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_count(uuid) rename to case_settle_amount;
drop function clinic_finance.case_count_check(uuid);
drop function clinic_finance.case_last_count(uuid);
drop table clinic_finance.case_count_overrides;   -- the reasons stay in clinic_finance.audit ('cash_case_count_override')
drop table clinic_finance.late_shortage_saved_defs;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '09 exact rollback', count(*) = 0, coalesce(string_agg(coalesce(b.sig, a.sig), ', '), '') from _defs b full join
  (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner')) a on a.sig = b.sig
  where a.m is distinct from b.m or a.a is distinct from b.a;
select n, step, ok, detail from _r order by n;
rollback;

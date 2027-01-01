-- LIVE DRY-RUN of 20261224270000_zero_count_confirm.sql — everything ROLLS BACK. No names, no real amounts printed.
-- Throwaway people (@invalid.test) and one throwaway drawer. The real main safe is taken over and counted by a throwaway owner login, inside this transaction only.
-- Needs: nothing waiting on the main safe's shift. Figures are not printed. Every row must be ok = true.
-- Takes lock_day: after closing only.
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner');
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.zero_count_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.shift_available(uuid)') is null then raise exception 'طبّق رصيد الخزنة الحي (20261223236000) الأول'; end if;
end $$;

-- a count that adds up to 0 while the book still holds cash. Nothing to say when: the count is not 0, the shift is not open (a replay), the book is
-- empty, or the caller is not the one who may close it (the function itself refuses him; no figure is told here).
create function clinic_finance.zero_count_check(p_shift uuid, p_counts jsonb, p_confirmed boolean, p_note text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); z record; safe boolean; held numeric; why text := btrim(coalesce(p_note, '')); how text;
begin
  if jsonb_typeof(p_counts) is distinct from 'object' or p_counts = '{}'::jsonb
     or exists (select 1 from jsonb_each_text(p_counts) q where q.value is null or q.value !~ '^0{1,7}$') then return; end if;
  select x.id, x.register_id, x.cashier_id, x.is_main into z from clinic_finance.shifts x where x.id = p_shift and x.status = 'open' and x.ended_at is null;
  if not found or me is null or (z.cashier_id is distinct from me and not (coalesce(z.is_main, false) and clinic_finance.main_custodian())) then return; end if;
  perform clinic_finance.lock_day();
  safe := clinic_finance.carries_cash(z.register_id);
  held := case when safe then clinic_finance.treasury_balance(z.register_id) - clinic_finance.shift_in_transit(z.id) else clinic_finance.shift_available(z.id) end;
  if coalesce(held, 0) <= 0 then return; end if;
  -- the flag of the new screens; else, on a screen that does not know it: a safe needs the words themselves, a drawer keeps the owner's rule of
  -- 2026-11-25 (0 with a written reason)
  how := case when p_confirmed then 'flag'
              when safe and why ~ '(^|\s)(الخزنة|الخزينة)\s+(فاضية|فارغة)' then 'note'
              when not safe and length(why) >= 5 then 'note' end;
  if how is null then
    if safe then
      raise exception 'العدّ اتكتب 0، والدفتر فيه % ج.م. لو فيها فلوس: عدّوها واكتبوا عدد الورق. لو فاضية فعلًا: اكتبوا في الملاحظة «الخزنة فاضية» واحفظوا تاني', trim_scale(held)
        using hint = 'zero_count', detail = trim_scale(held)::text; end if;
    raise exception 'العدّ اتكتب 0، والدرج لسه عليه فلوس في الدفتر. لو فيه فلوس: عدّها واكتب عدد الورق. لو فاضي فعلًا: اكتب السبب في الملاحظة (5 حروف على الأقل) واحفظ تاني'
      using hint = 'zero_count'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'zero_count_confirmed', z.id,
    jsonb_build_object('book', held, 'by', how, 'note', left(why, 500), 'safe', safe));
end $$;
revoke all on function clinic_finance.zero_count_check(uuid, jsonb, boolean, text) from public, anon, authenticated;

create table clinic_finance.zero_count_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.zero_count_saved_defs enable row level security;
revoke all on clinic_finance.zero_count_saved_defs from public, anon, authenticated;
do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    -- «جرد الخزينة الرئيسية» (clinic_finance_main_count) and «جرد وإغلاق» close through this one; the flag travels inside the counts and is taken out here
    ('public.clinic_finance_close_shift(uuid,jsonb,text)', $a$  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);$a$,
     $b$  if jsonb_typeof(p_counts) = 'object' then
    perform clinic_finance.zero_count_check(p_shift, p_counts - 'empty_confirmed', coalesce(p_counts->>'empty_confirmed' = 'true', false), p_note);
    p_counts := p_counts - 'empty_confirmed';
  end if;
  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);$b$),
    ('public.clinic_booking_shift(text,jsonb,uuid)', $a$ v:=(p_payload->>'shift_id')::uuid;perform clinic_finance.check_shift(v);$a$,
     $b$ v:=(p_payload->>'shift_id')::uuid;perform clinic_finance.zero_count_check(v, p_payload->'counts', coalesce(p_payload->>'empty_confirmed' = 'true', false), p_payload->>'note');perform clinic_finance.check_shift(v);$b$),
    ('clinic_finance.treasury_command_before_receipt(text,jsonb,uuid)', $a$  v := clinic_finance.treasury_command_before_counts(p_action, p, p_token);$a$,
     $b$  if p_action = 'end_shift' and jsonb_typeof(p) = 'object' then
    perform clinic_finance.zero_count_check(nullif(p->>'shift_id', '')::uuid, p->'counts', coalesce(p->>'empty_confirmed' = 'true', false), p->>'note'); end if;
  v := clinic_finance.treasury_command_before_counts(p_action, p, p_token);$b$),
    ('clinic_finance.main_custody_before_receipt(text,jsonb,uuid)', $a$    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total$a$,
     $b$    perform clinic_finance.zero_count_check(s.id, p->'counts', coalesce(p->>'empty_confirmed' = 'true', false), p->>'note');
    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total$b$)) t(f, a, b) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % مش موجودة', x.f; end if;
    d := pg_get_functiondef(x.f::regprocedure);
    n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة — النسخة الحية اتغيّرت (md5 %)', x.f, n, md5(d); end if;
    insert into clinic_finance.zero_count_saved_defs values (x.f, d);
    execute replace(d, x.a, x.b);
  end loop;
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
  acct text; s1 uuid; s2 uuid; m uuid; j jsonb; msg text; hnt text; i int; zero constant jsonb := '{"200":0,"100":0,"1":0}';
begin
begin
  for i in 1..3 loop
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (us[i], 'authenticated', 'authenticated', 'zc-' || i || left(us[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (us[i], 'zc-' || i || left(us[i]::text, 8) || '@invalid.test', 'تجربة صفر ' || i || ' (rollback)', 'super_admin', true) returning id into one;
    ad := ad || one;
  end loop;
  at := 'throwaway drawer';
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.account_code is not null order by r.created_at limit 1;
  acct := src.account_code || '91'; while exists (select 1 from clinic_finance.accounts x where x.code = acct) loop acct := acct || '9'; end loop;
  insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(x) || jsonb_build_object('code', acct, 'name', 'ZC dry-run'))).* from clinic_finance.accounts x where x.code = src.account_code;
  insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(x) || jsonb_build_object('code', acct, 'is_system', false))).* from clinic_finance.account_config x where x.code = src.account_code
    on conflict (code) do nothing;
  insert into clinic_finance.registers select (jsonb_populate_record(null::clinic_finance.registers, to_jsonb(src) || jsonb_build_object('id', safe, 'name', 'ZC dry-run ' || left(safe::text, 8), 'account_code', acct, 'assigned_to', ad[3]))).*;
  perform pg_temp.act(us[1]);
  at := 'the real main safe, with 900 more in its book';
  select r.id into m from clinic_finance.registers r where r.treasury_kind = 'main' order by r.created_at limit 1;
  select s.id into s1 from clinic_finance.shifts s where s.register_id = m and s.status = 'open' order by s.opened_at desc limit 1;
  if s1 is null then s1 := public.clinic_finance_open_shift(m, gen_random_uuid()); perform pg_temp.act(us[2]); end if;
  perform pg_temp.entry(s1, 900, ad[1]);
  begin perform public.clinic_finance_main_custody('take', jsonb_build_object('counts', zero, 'reason', 'other', 'note', 'تجربة'), gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('01 custody take with every box 0: refused, the shift stays open', coalesce(hnt = 'zero_count', false) and (select status = 'open' from clinic_finance.shifts where id = s1),
    case when hnt = 'zero_count' then 'hint zero_count' else coalesce(regexp_replace(msg, '[0-9]+', '#', 'g'), 'accepted') end));
  at := 'custody take with the flag';
  j := public.clinic_finance_main_custody('take', jsonb_build_object('counts', zero, 'reason', 'other', 'note', 'تجربة', 'empty_confirmed', true), gen_random_uuid());
  s2 := (j->>'new_shift')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('02 the flag lets it through: a case is opened, audited', (j->>'counted')::numeric = 0 and exists (select 1 from clinic_finance.cash_cases where shift_id = s1 and difference < 0)
    and exists (select 1 from clinic_finance.audit a where a.entity_id = s1 and a.action = 'zero_count_confirmed' and a.detail->>'by' = 'flag'), ''));
  at := 'the main count by the new holder'; msg := null; hnt := null;
  begin perform public.clinic_finance_main_count(zero, 'جرد آخر اليوم', gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('03 main count with every box 0: refused, the shift stays open', coalesce(hnt = 'zero_count', false) and (select status = 'open' from clinic_finance.shifts where id = s2),
    case when hnt = 'zero_count' then 'hint zero_count' else coalesce(regexp_replace(msg, '[0-9]+', '#', 'g'), 'accepted') end));
  at := 'an old screen: the words in the note';
  j := public.clinic_finance_main_count(zero, 'الخزنة فاضية', gen_random_uuid()); s1 := (j->>'new_shift')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('04 the words in the note let it through', exists (select 1 from clinic_finance.audit a where a.entity_id = s2 and a.action = 'zero_count_confirmed' and a.detail->>'by' = 'note'), ''));
  at := 'the flag inside the counts';
  perform public.clinic_finance_main_count(zero || '{"empty_confirmed": true}', '', gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('05 the flag inside the counts lets it through and is not kept with the boxes',
    (select counted = 0 and not denominations ? 'empty_confirmed' from clinic_finance.shifts where id = s1), ''));
  at := 'a drawer'; perform pg_temp.act(us[3]);
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (safe, ad[3], gen_random_uuid(), 0) returning id into s1;
  perform pg_temp.entry(s1, 70, ad[3]); msg := null; hnt := null;
  begin perform public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', s1, 'counts', zero, 'note', ''), gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  perform public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', s1, 'counts', zero, 'note', 'الفلوس اتسلمت قبل كده'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('06 a drawer: 0 is refused without a reason, accepted with one', coalesce(hnt = 'zero_count', false) and (select status <> 'open' from clinic_finance.shifts where id = s1), coalesce(msg, 'accepted')));
  res := res || jsonb_build_array(jsonb_build_array('07 the check is not callable from outside', not has_function_privilege('authenticated', 'clinic_finance.zero_count_check(uuid,jsonb,boolean,text)', 'execute')
    and has_function_privilege('authenticated', 'public.clinic_finance_close_shift(uuid,jsonb,text)', 'execute'), ''));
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
  if to_regclass('clinic_finance.zero_count_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for x in select * from clinic_finance.zero_count_saved_defs loop execute x.def; end loop;
end $$;
drop function clinic_finance.zero_count_check(uuid, jsonb, boolean, text);
drop table clinic_finance.zero_count_saved_defs;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '08 exact rollback', count(*) = 0, coalesce(string_agg(coalesce(b.sig, a.sig), ', '), '') from _defs b full join
  (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance', 'ro_inner')) a on a.sig = b.sig
  where a.m is distinct from b.m or a.a is distinct from b.a;
select n, step, ok, detail from _r order by n;
rollback;

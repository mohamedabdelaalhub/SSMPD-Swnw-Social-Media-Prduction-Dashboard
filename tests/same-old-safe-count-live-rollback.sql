-- LIVE DRY-RUN of 20261224420000_same_old_safe_count.sql — everything ROLLS BACK. No names and no real amounts printed.
-- Throwaway people (@invalid.test). The real main safe is taken over and counted by a throwaway owner login, inside this transaction only, with two
-- throwaway hand-overs of 500 and 300 in its book. Needs: nothing waiting on the main safe's shift. Every row must be ok = true.
-- Takes lock_day: after closing only.
begin;
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance');
create temp table _trg on commit drop as select tgname::text t, pg_get_triggerdef(oid) d from pg_trigger where tgrelid = 'clinic_finance.shifts'::regclass;
create function pg_temp.act(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.got(p_shift uuid, p_v numeric, p_who uuid) returns void language plpgsql as $f$ declare e uuid := gen_random_uuid(); begin
  insert into clinic_finance.entries(id, source, source_id, description, shift_id, created_by) values (e, 'treasury_transfer_in', gen_random_uuid(), 'dry-run', p_shift, p_who);
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', p_v, 0), (e, '1119', 0, p_v);
end $f$;
-- a number of 0.25 pieces: any book that is a multiple of 0.25
create function pg_temp.pieces(p_v numeric) returns jsonb language sql as $f$ select jsonb_build_object('1', floor(p_v)::bigint, '0.25', ((p_v - floor(p_v)) * 4)::int) $f$;
-- the story up to the wrong count; run before the file (what = 'before') and after it
create function pg_temp.story(what text) returns jsonb language plpgsql as $f$
declare res jsonb := '[]'; at text := 'people'; us uuid[] := array[gen_random_uuid(), gen_random_uuid()]; ad uuid[] := '{}'; one uuid; m uuid; s1 uuid; s2 uuid; j jsonb; b numeric; msg text; hnt text; i int; n0 bigint; k uuid;
begin
  for i in 1..2 loop
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (us[i], 'authenticated', 'authenticated', 'so-' || i || left(us[i]::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (us[i], 'so-' || i || left(us[i]::text, 8) || '@invalid.test', 'تجربة عدّ ' || i || ' (rollback)', 'super_admin', true) returning id into one;
    ad := ad || one;
  end loop;
  at := 'the first one takes the main safe with the right count'; perform pg_temp.act(us[1]);
  select r.id into m from clinic_finance.registers r where r.treasury_kind = 'main' order by r.created_at limit 1;
  select s.id into s1 from clinic_finance.shifts s where s.register_id = m and s.status = 'open' order by s.opened_at desc limit 1;
  b := clinic_finance.treasury_balance(m);
  if b < 0 or b * 4 <> floor(b * 4) then raise exception 'the book cannot be counted in pieces'; end if;
  if s1 is null then s1 := public.clinic_finance_open_shift(m, gen_random_uuid()); s1 := (public.clinic_finance_main_count(pg_temp.pieces(b), 'تجربة', gen_random_uuid())->>'new_shift')::uuid;
  else s1 := (public.clinic_finance_main_custody('take', jsonb_build_object('counts', pg_temp.pieces(b), 'reason', 'other', 'note', 'تجربة'), gen_random_uuid())->>'new_shift')::uuid; end if;
  perform pg_temp.got(s1, 500, ad[1]); perform pg_temp.got(s1, 300, ad[1]);
  at := 'the second one takes it with the number from before'; perform pg_temp.act(us[2]);
  begin j := public.clinic_finance_main_custody('take', jsonb_build_object('counts', pg_temp.pieces(b), 'reason', 'other', 'note', 'تجربة'), gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  if what = 'before' then
    s2 := (j->>'new_shift')::uuid; select id into k from clinic_finance.cash_cases where shift_id = s1 and difference = -800;
    res := res || jsonb_build_array(jsonb_build_array('01 as it is: the hand-overs become a shortage', k is not null, coalesce(regexp_replace(msg, '[0-9.]+', '#', 'g'), 'accepted')));
    at := 'the correction with what is there today'; select count(*) into n0 from clinic_finance.entries;
    j := public.clinic_finance_main_count(pg_temp.pieces(b + 800), 'عدّ جديد', gen_random_uuid());
    res := res || jsonb_build_array(jsonb_build_array('02 a recount with the real cash is level, no new case', (j->>'difference')::numeric = 0 and not exists (select 1 from clinic_finance.cash_cases where shift_id = s2), ''));
    perform public.clinic_finance_case_step(k, 'review', 'المبلغ وصل واتعدّ');
    perform public.clinic_finance_case_step(k, 'responsibility', 'المبلغ وصل واتعدّ', 'process_error');
    perform public.clinic_finance_case_step(k, 'decision', 'المبلغ وصل واتعدّ', null, null, 'correct_records');
    res := res || jsonb_build_array(jsonb_build_array('03 the case is finished as a record error: nothing left to do, no entry, the book did not move',
      clinic_finance.case_todo(k) is null and (select count(*) from clinic_finance.entries) = n0 and clinic_finance.treasury_balance(m) = b + 800, ''));
    perform public.clinic_finance_review_shift(s1, 'العدّ كان ناقص تسليمين وصلوا');
    res := res || jsonb_build_array(jsonb_build_array('04 the wrong count''s shift is reviewed, no entry', (select status = 'reviewed' from clinic_finance.shifts where id = s1) and (select count(*) from clinic_finance.entries) = n0, ''));
    return res;
  end if;
  res := res || jsonb_build_array(jsonb_build_array('11 custody take with the number from before: refused, the shift stays open', coalesce(hnt = 'same_old_count', false) and (select status = 'open' from clinic_finance.shifts where id = s1),
    case when hnt = 'same_old_count' then 'hint same_old_count' else coalesce(regexp_replace(msg, '[0-9.]+', '#', 'g'), 'accepted') end));
  at := 'the main count by its holder'; perform pg_temp.act(us[1]); msg := null; hnt := null;
  begin perform public.clinic_finance_main_count(pg_temp.pieces(b), 'جرد', gen_random_uuid());
  exception when others then get stacked diagnostics msg = message_text, hnt = pg_exception_hint; end;
  res := res || jsonb_build_array(jsonb_build_array('12 the main count: refused the same way', coalesce(hnt = 'same_old_count', false), coalesce(regexp_replace(msg, '[0-9.]+', '#', 'g'), 'accepted')));
  at := 'the words'; perform pg_temp.act(us[2]);
  j := public.clinic_finance_main_custody('take', jsonb_build_object('counts', pg_temp.pieces(b), 'reason', 'other', 'note', 'عدّيت تاني والمبلغ مش موجود'), gen_random_uuid()); s2 := (j->>'new_shift')::uuid;
  res := res || jsonb_build_array(jsonb_build_array('13 with the words it goes on: a case, and the audit keeps the list', exists (select 1 from clinic_finance.cash_cases where shift_id = s1 and difference = -800)
    and exists (select 1 from clinic_finance.audit a where a.entity_id = s1 and a.action = 'same_old_count_confirmed' and jsonb_array_length(a.detail->'received_since') = 2), ''));
  at := 'the right count';
  j := public.clinic_finance_main_count(pg_temp.pieces(b + 800), '', gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('14 the right count closes as today', (j->>'difference')::numeric = 0, ''));
  return res || jsonb_build_array(jsonb_build_array('15 the check is not callable from outside', not has_function_privilege('authenticated', 'clinic_finance.safe_same_old_count()', 'execute'), ''));
exception when others then
  return res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || regexp_replace(sqlerrm, '[0-9.]+', '#', 'g')));
end $f$;
create temp table _b(j jsonb) on commit drop;
do $$ declare v text; begin   -- as it is today, undone before the file goes in: only its results come out, as the text of the error
  begin raise exception using errcode = 'DRY01', message = pg_temp.story('before')::text;
  exception when sqlstate 'DRY01' then v := sqlerrm; end;
  insert into _b values (v::jsonb); end $$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.safe_same_old_count()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.treasury_balance(uuid)') is null
     or to_regprocedure('clinic_finance.is_cash_account(text)') is null then raise exception 'طبّق رصيد الخزنة الحي (20261223236000) الأول'; end if;
end $$;

create function clinic_finance.safe_same_old_count() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare prev record; missing numeric; hit boolean; total numeric; n int; items jsonb; told text;
begin
  if old.status <> 'open' or new.status = 'open' or new.counted is null or not clinic_finance.carries_cash(new.register_id) then return new; end if;
  missing := clinic_finance.treasury_balance(new.register_id) - new.counted;
  if missing <= 0 then return new; end if;
  select x.counted, x.closed_at, x.close_event_no into prev from clinic_finance.shifts x
   where x.register_id = new.register_id and x.id <> new.id and x.status <> 'open' and x.counted is not null and x.opened_at <= new.opened_at
   order by x.opened_at desc, x.closed_at desc nulls last limit 1;
  if not found then return new; end if;
  with got as (
    select e.event_no, e.created_at, sum(l.debit - l.credit) v
      from clinic_finance.entries e join clinic_finance.shifts s on s.id = e.shift_id join clinic_finance.lines l on l.entry_id = e.id
     where s.register_id = new.register_id and e.source in ('treasury_transfer_in', 'treasury_peer_in', 'platform_share_in') and clinic_finance.is_cash_account(l.account)
       and case when prev.close_event_no is not null then e.event_no > prev.close_event_no else e.created_at > prev.closed_at end
     group by e.event_no, e.created_at),
  run as (select g.*, sum(g.v) over (order by g.event_no desc) newest from got g)
  select coalesce(bool_or(r.v = missing or r.newest = missing), false), coalesce(sum(r.v), 0), count(*),
         jsonb_agg(jsonb_build_object('amount', r.v, 'at', r.created_at) order by r.event_no desc),
         string_agg(trim_scale(r.v) || ' (' || to_char(r.created_at at time zone 'Africa/Cairo', 'HH24:MI') || ')', '، ' order by r.event_no desc) filter (where r.v > 0)
    into hit, total, n, items, told from run r;
  if total <= 0 or not (hit or new.counted = prev.counted) then return new; end if;
  if coalesce(new.note, '') !~ 'عد[ّ]?[ي]?[ّ]?ت[ُ]? تان[يى]' then
    raise exception 'دخل الخزنة بعد آخر عدّ: % ج.م، والعدد اللي كتبته (%) ناقص % عن الدفتر، فغالبًا المبلغ ده مش محسوب فيه. عدّ الفلوس كلها تاني بإيدك واكتب عدد الورق. لو عدّيت وفعلًا مش موجود: اكتب في ملاحظة الجرد «عدّيت تاني» واحفظ',
      left(told, 300), trim_scale(new.counted), trim_scale(missing) using hint = 'same_old_count';
  end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(public.my_admin_id(), new.cashier_id), 'same_old_count_confirmed', new.id,
    jsonb_build_object('counted', new.counted, 'last_count', prev.counted, 'missing', missing, 'received_since', items, 'note', left(new.note, 500)));
  return new;
end $$;
revoke all on function clinic_finance.safe_same_old_count() from public, anon, authenticated;
create trigger ac_safe_same_old_count before update of status on clinic_finance.shifts for each row execute function clinic_finance.safe_same_old_count();
-- <<< body <<<
create temp table _a on commit drop as select pg_temp.story('after') j;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop trigger if exists ac_safe_same_old_count on clinic_finance.shifts;
drop function if exists clinic_finance.safe_same_old_count();
-- <<< rollback <<<
insert into _r(step, ok, detail) select z->>0, (z->>1)::boolean, z->>2 from (select 1 o1, j from _b union all select 2, j from _a) q cross join lateral jsonb_array_elements(q.j) with ordinality w(z, o) order by o1, o;
insert into _r(step, ok, detail) select '20 exact rollback: every function and right', count(*) = 0, coalesce(string_agg(coalesce(b.sig, a.sig), ', '), '') from _defs b full join
  (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) m, coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') a
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance')) a on a.sig = b.sig
  where a.m is distinct from b.m or a.a is distinct from b.a;
insert into _r(step, ok, detail) select '21 exact rollback: every trigger of the shifts', count(*) = 0, '' from _trg b full join
  (select tgname::text t, pg_get_triggerdef(oid) d from pg_trigger where tgrelid = 'clinic_finance.shifts'::regclass) a on a.t = b.t where a.d is distinct from b.d;
select n, step, ok, detail from _r order by n;
rollback;

-- LIVE DRY-RUN of 20261221150000_abandoned_shift_close.sql («قفل وردية موظف ساب الشغل») — ONE transaction ending in ROLLBACK: nothing kept.
-- As postgres with THROWAWAY actors (su super_admin, fm financial_manager — @invalid.test), a THROWAWAY shift on a real idle collection
-- drawer + throwaway entries / handover; nobody real is impersonated. Failures sort first. No names printed.
-- 01 not super admin refused · 02 short reason refused · 03 main treasury refused · 04 cash ≠ 0 refused · 05 a pending handover refused
-- · 06 nothing changed by refusals · 07 empty throwaway shift closed (submitted, counted 0, audit who/why) · 08/09 the two real
-- abandoned shifts (fc337a3d…, dae0a687…) would close · 10 second call refused.
begin;
set local statement_timeout = '120s';
create temp table ab_res(chk text, ok boolean, detail text) on commit drop;
create temp table ab_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare u uuid; a uuid; k text;
begin
  foreach k in array array['su', 'fm'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'ab-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'ab-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' else 'financial_manager' end, true) returning id into a;
    insert into ab_ctx values (k, u), (k || '_a', a);
  end loop;
end $pre$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_close_abandoned_shift(uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.has_pending_shift(uuid)') is null or to_regprocedure('clinic_finance.shift_cash(uuid)') is null
     or to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.treasury_transfers') is null then
    raise exception 'طبّق ملفات الخزن والتسليم الأول'; end if;
end $$;

create function public.clinic_finance_close_abandoned_shift(p_shift uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; rg clinic_finance.registers%rowtype;
  v_reason text := trim(coalesce(p_reason, '')); v_cash numeric; res jsonb;
begin
  if me is null or not public.is_super() then
    raise exception 'قفل وردية موظف ساب الشغل للسوبر أدمن بس' using errcode = '42501'; end if;
  if length(v_reason) < 3 or length(v_reason) > 300 then raise exception 'اكتب السبب (من 3 لـ 300 حرف)'; end if;
  perform clinic_finance.lock_day();
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.status <> 'open' then raise exception 'الوردية دي مش مفتوحة'; end if;
  select * into rg from clinic_finance.registers where id = s.register_id;
  if coalesce(s.is_main, false) or rg.treasury_kind = 'main' then
    raise exception 'دي وردية الخزينة الرئيسية — بتتقفل من «استلام عهدة الخزينة الرئيسية»'; end if;
  if s.cashier_id = me then raise exception 'دي ورديتك — اقفلها من «قفل ورديتي»'; end if;
  v_cash := coalesce(clinic_finance.shift_cash(s.id), 0);
  if v_cash <> 0 then
    raise exception 'الوردية فيها % ج كاش — ما تتقفلش من غير عدّ. لازم تتسلّم بـ«سلّم»', trim_scale(v_cash) using hint = 'not_empty'; end if;
  if exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
              where e.shift_id = s.id and l.account in ('1111', '1112', '1114', '1115')
              group by l.account having sum(l.debit - l.credit) <> 0) then
    raise exception 'الوردية عليها رصيد في قناة دفع (فيزا/محفظة/تحويل) — ما تتقفلش من غير مراجعة' using hint = 'not_empty'; end if;
  if clinic_finance.has_pending_shift(s.id)
     or exists (select 1 from clinic_finance.peer_handovers h where (h.from_shift = s.id or h.to_shift = s.id) and h.status = 'pending')
     or exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending') then
    raise exception 'فيه طلبات أو تسليمات مستنية على الوردية — تتراجع أو تتقفل الأول' using hint = 'pending'; end if;
  update clinic_finance.shifts set counted = 0, denominations = '{}'::jsonb, status = 'submitted', closed_at = now(),
         note = left('قفل بدون عدّ (موظف ساب الشغل): ' || v_reason, 1000),
         close_event_no = coalesce((select max(event_no) from clinic_finance.entries), 0)
   where id = s.id;
  insert into clinic_finance.audit(actor, action, entity_id) values (me, 'shift_submitted', s.id);
  res := jsonb_build_object('closed_shift', s.id, 'register', rg.name, 'opened_at', s.opened_at, 'at', now(), 'reason', v_reason,
    'cashier', (select coalesce(nullif(trim(a.name), ''), 'موظف') from public.admins a where a.id = s.cashier_id));
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_abandoned_close', s.id, res);
  return res;
end $$;
revoke all on function public.clinic_finance_close_abandoned_shift(uuid, text) from public, anon;
grant execute on function public.clinic_finance_close_abandoned_shift(uuid, text) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
create function pg_temp.ab_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from ab_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.ab_call(k text, s uuid, r text) returns jsonb language plpgsql as $f$
begin return pg_temp.ab_as(k, format('select public.clinic_finance_close_abandoned_shift(%L::uuid, %L)', s, r)); end $f$;
do $$
declare src clinic_finance.registers%rowtype; s uuid; e uuid; h uuid; ms uuid; v jsonb; real1 uuid := 'fc337a3d-d119-4e28-a2b5-530feb209125';
  real2 uuid := 'dae0a687-531b-42f2-8f7c-de9fa0f5b64a'; rr uuid;
begin
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي للتجربة'; end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, src.assigned_to, gen_random_uuid(), 0) returning id into s;
  v := pg_temp.ab_call('fm', s, 'تجربة سبب');
  insert into ab_res values ('01 financial manager refused', coalesce(v->>'error', '') like '%للسوبر أدمن بس%', coalesce(v->>'error', 'it closed'));
  v := pg_temp.ab_call('su', s, 'x');
  insert into ab_res values ('02 short reason refused', coalesce(v->>'error', '') like '%اكتب السبب%', coalesce(v->>'error', 'it closed'));
  select x.id into ms from clinic_finance.shifts x join clinic_finance.registers g on g.id = x.register_id
   where x.status = 'open' and (x.is_main or g.treasury_kind = 'main') order by x.opened_at desc limit 1;
  if ms is null then insert into ab_res values ('03 main treasury refused', true, 'no open main shift — skipped');
  else v := pg_temp.ab_call('su', ms, 'تجربة سبب');
    insert into ab_res values ('03 main treasury refused', coalesce(v->>'error', '') like '%الخزينة الرئيسية%', coalesce(v->>'error', 'it closed')); end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run cash', s, src.assigned_to) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 300, 0), (e, '4110', 0, 300);
  v := pg_temp.ab_call('su', s, 'تجربة سبب');
  insert into ab_res values ('04 cash 300 refused', coalesce(v->>'error', '') like '%فيها 300%', coalesce(v->>'error', 'it closed'));
  delete from clinic_finance.lines where entry_id = e; delete from clinic_finance.entries where id = e;
  -- the drawer guard needs the cash in the drawer when a handover is created: put a throwaway 10 in, create the pending handover, then
  -- delete that throwaway entry (no payout — a collection drawer can't pay out) so cash and every channel are 0 and only «pending» refuses
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run cash in', s, src.assigned_to) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 10, 0), (e, '4110', 0, 10);
  insert into clinic_finance.peer_handovers(from_shift, to_shift, amount, created_by, token) values (s, real1, 10, src.assigned_to, gen_random_uuid()) returning id into h;
  delete from clinic_finance.lines where entry_id = e; delete from clinic_finance.entries where id = e;
  insert into ab_res values ('05a cash back to 0 before the pending check', clinic_finance.shift_cash(s) = 0, clinic_finance.shift_cash(s)::text);
  v := pg_temp.ab_call('su', s, 'تجربة سبب');
  insert into ab_res values ('05 pending handover refused', coalesce(v->>'error', '') like '%مستنية%', coalesce(v->>'error', 'it closed'));
  insert into ab_res values ('06 refusals changed nothing', (select status from clinic_finance.shifts where id = s) = 'open'
     and (ms is null or (select status from clinic_finance.shifts where id = ms) = 'open'), '');
  begin delete from clinic_finance.peer_handovers where id = h;
  exception when others then update clinic_finance.peer_handovers set status = 'cancelled' where id = h; end;
  v := pg_temp.ab_call('su', s, 'تجربة سبب الإقفال');
  insert into ab_res values ('07 empty throwaway shift closed', v->>'error' is null
     and (select status <> 'open' and counted = 0 and closed_at is not null from clinic_finance.shifts where id = s)
     and exists (select 1 from clinic_finance.audit where entity_id = s and action = 'shift_abandoned_close' and actor = (select vv::uuid from ab_ctx where kk = 'su_a'))
     and exists (select 1 from clinic_finance.audit where entity_id = s and action = 'shift_submitted'),
     coalesce(v->>'error', (select 'status=' || status || ' counted=' || coalesce(counted::text, 'null') || ' closed_at=' || coalesce(closed_at::text, 'null') from clinic_finance.shifts where id = s)));
  foreach rr in array array[real1, real2] loop
    v := pg_temp.ab_call('su', rr, 'الموظفة سابت الشغل (تجربة)');
    insert into ab_res values (case when rr = real1 then '08 real shift fc337a3d closes' else '09 real shift dae0a687 closes' end,
      v->>'error' is null and (select status <> 'open' and closed_at is not null from clinic_finance.shifts where id = rr),
      coalesce(v->>'error', (select 'status=' || status || ' counted=' || coalesce(counted::text, 'null') from clinic_finance.shifts where id = rr)));
  end loop;
  v := pg_temp.ab_call('su', s, 'تجربة سبب');
  insert into ab_res values ('10 second call refused', coalesce(v->>'error', '') like '%مش مفتوحة%', coalesce(v->>'error', 'it closed again'));
exception when others then insert into ab_res values ('00 fixture', false, sqlerrm);
end $$;
select chk, case when ok then 'PASS' else 'FAIL' end result, detail from ab_res order by ok, chk;
rollback;

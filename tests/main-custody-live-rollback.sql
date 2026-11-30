-- Live dry-run for 20261130320000_main_custody.sql («استلام عهدة الخزينة الرئيسية»). Run the WHOLE file as postgres, BEFORE the apply.
-- ONE transaction, ends with ROLLBACK — nothing is kept (no shift closed, no custody moved, no handover received).
-- As the real roles through `authenticated`:
--   1 status as the super admin (bd5a528f…): holder of the open main shift, can_take, book, pending handovers
--   2 an accountant (if any) / a reception user are refused 'take'
--   3 the super admin takes custody with a count EQUAL to the book (greedy split by denomination → no cash case expected)
--   4 still ONE open main shift, now his; the old one «submitted» for review
--   5 he receives one pending reception handover if there is one (undone by its own savepoint)
--   6 the previous holder sees taken_from_me, «seen» clears it, then he takes it back («رجوع», count = his new book)
--   7 my_collection_register for the super admin (quick actions) + grants + the rollback body
-- Output: ONE table (step, ok, detail) — main-treasury amounts and names of roles only, no patient data.
-- lock_timeout 5s (set inside, right after begin): if live traffic holds a lock it fails fast instead of deadlocking — run it again later.
do $$ begin
  if to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is not null then raise exception '20261130320000 already applied — this dry-run is for before the apply'; end if;
  if not exists (select 1 from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active) then raise exception 'super admin bd5a528f not found'; end if;
end $$;

begin;
create temp table mcu_live(n serial, step text, ok boolean, detail text);
grant insert, select on mcu_live to authenticated; grant usage on sequence mcu_live_n_seq to authenticated;

-- >>> MIGRATION BODY: supabase/migrations/20261130320000_main_custody.sql (between its begin; / commit;) >>>
-- fail fast instead of waiting / deadlocking behind live reception traffic (hub 2026-11-30)
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is not null or to_regclass('clinic_finance.main_custody_log') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.main_custodian()') is null or to_regprocedure('public.clinic_finance_open_shift(uuid,uuid)') is null
     or to_regprocedure('public.clinic_finance_main_count_status()') is null then
    raise exception 'طبّق ملفات الخزينة الرئيسية وجردها (20261019001000، 20261122200000) الأول'; end if;
end $$;

-- no foreign keys on purpose: a FK to registers / shifts / admins takes a SHARE ROW EXCLUSIVE lock on those hot tables while reception
-- works (the first live dry-run hit a deadlock). The rows are written only by clinic_finance_main_custody, inside the same transaction that
-- closes / opens the shifts, so the ids are always real.
create table clinic_finance.main_custody_log(
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null,
  from_admin uuid not null,
  to_admin uuid not null,
  closed_shift uuid not null,
  new_shift uuid not null,
  counted numeric(14,2) not null,
  expected numeric(14,2) not null,
  reason text not null check (reason in ('vacation','absent','return','other')),
  note text not null default '' check (length(note) <= 1000),
  created_at timestamptz not null default now(),
  seen_at timestamptz,
  check (from_admin <> to_admin));
create index main_custody_log_from on clinic_finance.main_custody_log(from_admin, seen_at);
alter table clinic_finance.main_custody_log enable row level security;
revoke all on clinic_finance.main_custody_log from public, anon, authenticated;

create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); custodian boolean := clinic_finance.main_custodian();
  r clinic_finance.registers%rowtype; s clinic_finance.shifts%rowtype; op clinic_finance.journal_operations%rowtype;
  c record; total numeric := 0; v_expected numeric; nid uuid; pl jsonb; res jsonb; v_reason text; v_note text; lid uuid;
begin
  p := coalesce(p, '{}'::jsonb);
  select * into r from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;

  if p_action = 'status' then
    if r.id is null then return jsonb_build_object('configured', false); end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1;
    return jsonb_build_object('configured', true, 'register_id', r.id, 'is_custodian', custodian,
      'holder', case when s.id is null then null else jsonb_build_object('id', s.cashier_id, 'mine', s.cashier_id = me, 'since', s.opened_at,
        'name', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
        'last_activity', greatest(s.opened_at, (select max(t.reviewed_at) from clinic_finance.treasury_transfers t where t.to_shift = s.id))) end,
      'can_take', custodian and s.id is not null and s.cashier_id <> me,
      -- the taker counts against the book; blind count is postponed in the trial (owner 2026-11-26), and only a custodian gets it
      'expected', case when custodian and s.id is not null and s.cashier_id <> me then clinic_finance.shift_cash(s.id) end,
      'pending', case when custodian then coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'amount', t.amount, 'at', t.created_at,
            'from', (select coalesce(nullif(trim(a.name), ''), 'موظف') from public.admins a join clinic_finance.shifts fs on fs.cashier_id = a.id where fs.id = t.from_shift),
            'register', (select rg.name from clinic_finance.shifts fs join clinic_finance.registers rg on rg.id = fs.register_id where fs.id = t.from_shift),
            'end_of_shift', exists (select 1 from clinic_finance.shifts fs where fs.id = t.from_shift and fs.ended_at is not null),
            'mine', t.created_by = me) order by t.created_at)
          from clinic_finance.treasury_transfers t where t.to_register = r.id and t.status = 'pending'), '[]'::jsonb) else '[]'::jsonb end,
      'taken_from_me', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected,
            'reason', l.reason, 'by', (select coalesce(nullif(trim(a.name), ''), 'الإدارة') from public.admins a where a.id = l.to_admin)) order by l.created_at)
          from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null), '[]'::jsonb),
      'log', case when custodian or clinic_finance.allowed('review') then coalesce((select jsonb_agg(x.j order by x.at desc) from (
            select l.created_at at, jsonb_build_object('at', l.created_at, 'counted', l.counted, 'difference', l.counted - l.expected, 'reason', l.reason, 'note', l.note,
              'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.from_admin),
              'to', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = l.to_admin)) j
              from clinic_finance.main_custody_log l order by l.created_at desc limit 30) x), '[]'::jsonb) else '[]'::jsonb end,
      -- for «⚡ إجراءات سريعة»: a collection register assigned to me with no open shift → «لسه ما فتحتش ورديتي» can be offered
      'my_collection_register', (select jsonb_build_object('id', g.id, 'name', g.name) from clinic_finance.registers g
          where g.treasury_kind = 'collection' and g.assigned_to = me
            and not exists (select 1 from clinic_finance.shifts x where x.register_id = g.id and x.status = 'open' and x.ended_at is null)
          order by g.created_at limit 1));

  elsif p_action = 'seen' then
    update clinic_finance.main_custody_log set seen_at = now() where from_admin = me and seen_at is null;
    return jsonb_build_object('ok', true);

  elsif p_action = 'take' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    perform clinic_finance.lock_day();
    v_reason := coalesce(p->>'reason', ''); v_note := left(trim(coalesce(p->>'note', '')), 1000);
    pl := jsonb_build_object('counts', p->'counts', 'reason', v_reason, 'note', v_note);
    select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
    if found then
      if op.action <> 'main_custody' or op.payload <> pl then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return op.result;
    end if;
    if not custodian then raise exception 'استلام عهدة الخزينة الرئيسية للمالك والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
    if v_reason not in ('vacation','absent','return','other') then raise exception 'اختار سبب الاستلام'; end if;
    if v_reason = 'other' and length(v_note) < 3 then raise exception 'اكتب السبب في الملاحظة'; end if;
    if r.id is null then raise exception 'جهّز الخزينة الرئيسية أولًا'; end if;
    select * into s from clinic_finance.shifts where register_id = r.id and status = 'open' order by opened_at desc limit 1 for update;
    if not found then raise exception 'الخزينة الرئيسية مش مفتوحة باسم حد — افتحها من «افتح الخزينة الرئيسية»'; end if;
    if s.cashier_id = me then raise exception 'الخزينة الرئيسية معاك بالفعل'; end if;
    -- the same checks a normal close does (clinic_finance_close_shift chain), without «must be your own shift»
    perform clinic_finance.check_shift(s.id, false);
    if exists (select 1 from clinic_finance.requests where shift_id = s.id and status = 'pending') then raise exception 'فيه طلبات مستنية على وردية الخزينة الرئيسية — تتراجع الأول'; end if;
    if clinic_finance.has_pending_shift(s.id) then raise exception 'توجد طلبات معلقة على الوردية'; end if;
    if p->'counts' is null or jsonb_typeof(p->'counts') <> 'object' or p->'counts' = '{}'::jsonb then raise exception 'أدخل جرد الفئات النقدية'; end if;
    for c in select key, value from jsonb_each_text(p->'counts') loop
      if c.key not in ('200','100','50','20','10','5','1','0.5','0.25') or c.value is null or c.value !~ '^[0-9]{1,7}$' then raise exception 'الفئات أو أعداد الأوراق غير صالحة'; end if;
      total := total + c.key::numeric * c.value::numeric;
    end loop;
    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total, denominations = p->'counts', status = 'submitted', closed_at = now(),
      note = left('استلام عهدة: ' || case v_reason when 'vacation' then 'أجازة' when 'absent' then 'مش موجود' when 'return' then 'رجوع' else 'سبب تاني' end
                  || case when v_note <> '' then ' — ' || v_note else '' end, 1000),
      close_event_no = coalesce((select max(event_no) from clinic_finance.entries), 0)
     where id = s.id;
    if total <> v_expected then insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, total - v_expected) on conflict (shift_id) do nothing; end if;
    insert into clinic_finance.audit(actor, action, entity_id) values (me, 'shift_submitted', s.id);
    nid := public.clinic_finance_open_shift(r.id, md5('main-custody:' || me::text || ':' || p_token::text)::uuid);
    insert into clinic_finance.main_custody_log(register_id, from_admin, to_admin, closed_shift, new_shift, counted, expected, reason, note)
      values (r.id, s.cashier_id, me, s.id, nid, total, v_expected, v_reason, v_note) returning id into lid;
    res := jsonb_build_object('log_id', lid, 'closed_shift', s.id, 'new_shift', nid, 'counted', total, 'expected', v_expected,
      'difference', total - v_expected, 'from', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id), 'at', now());
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'main_custody_take', s.id, res);
    insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'main_custody', pl, res, now());
    return res;
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

-- <<< END MIGRATION BODY <<<

create function pg_temp.mcu_as(p_user uuid) returns void language plpgsql as $f$
begin perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', p_user::text, true);
      perform set_config('test.admin', p_user::text, true); -- local test harness only (ignored on live) 
 end $f$;
-- greedy split of an amount into the allowed denominations
create function pg_temp.mcu_counts(p numeric) returns jsonb language plpgsql as $f$
declare d numeric; n bigint; r jsonb := '{}'::jsonb; left_ numeric := greatest(round(p * 4) / 4, 0);
begin foreach d in array array[200,100,50,20,10,5,1,0.5,0.25] loop n := floor(left_ / d); r := r || jsonb_build_object(d::text, n); left_ := left_ - n * d; end loop;
  return jsonb_build_object('200', r->'200','100', r->'100','50', r->'50','20', r->'20','10', r->'10','5', r->'5','1', r->'1','0.5', r->'0.5','0.25', r->'0.25'); end $f$;

do $$
declare sa uuid; sa_sub uuid; holder uuid; holder_sub uuid; acc_sub uuid; rx_sub uuid; st jsonb; res jsonb; res2 jsonb; old_shift uuid; t_id uuid; book numeric; cnts jsonb;
begin
  select id, user_id into sa, sa_sub from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active limit 1;
  select s.cashier_id, a.user_id, s.id into holder, holder_sub, old_shift from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'main'
    join public.admins a on a.id = s.cashier_id where s.status = 'open' order by s.opened_at desc limit 1;
  -- pick an accountant and a reception user WITHOUT any custodian role (primary or extra): a user whose extra roles include
  -- super_admin / general_manager / financial_manager IS a custodian by design and would (rightly) be allowed
  select a.user_id into acc_sub from public.admins a where a.active and a.user_id is not null and a.role = 'accountant'
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin','general_manager','financial_manager')) limit 1;
  select a.user_id into rx_sub from public.admins a where a.active and a.user_id is not null and a.role = 'reception'
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin','general_manager','financial_manager')) limit 1;
  -- report reception / accountant users that DO carry a custodian extra role (they can take custody by design)
  insert into mcu_live(step, ok, detail) select '0 users with a custodian extra role', null,
    coalesce(string_agg(coalesce(nullif(trim(a.name), ''), '?') || ' (' || a.role || ' + ' || x.role || ')', ' · '), 'none')
    from public.admins a join public.admin_extra_roles x on x.admin_id = a.id
   where a.active and a.role not in ('super_admin','general_manager','financial_manager') and x.role in ('super_admin','general_manager','financial_manager');
  if holder is null then insert into mcu_live(step, ok, detail) values ('0 main treasury', false, 'no open main shift — nothing to take'); return; end if;
  if holder = sa then insert into mcu_live(step, ok, detail) values ('0 main treasury', false, 'the super admin already holds it — run when the FM holds it'); return; end if;

  -- 1 status as SA
  perform pg_temp.mcu_as(sa_sub); execute 'set local role authenticated';
  st := public.clinic_finance_main_custody('status', '{}'::jsonb, null); execute 'reset role';
  book := (st->>'expected')::numeric;
  insert into mcu_live(step, ok, detail) values ('1 SA status', (st->>'can_take')::boolean and not (st->'holder'->>'mine')::boolean,
    'holder=' || coalesce(st->'holder'->>'name', '?') || ' · can_take=' || (st->>'can_take') || ' · book=' || coalesce(st->>'expected', '?') || ' · pending handovers=' || jsonb_array_length(st->'pending'));

  -- 2 accountant / reception refused
  if acc_sub is not null then begin perform pg_temp.mcu_as(acc_sub); execute 'set local role authenticated';
      res := public.clinic_finance_main_custody('take', jsonb_build_object('counts', jsonb_build_object('1', 1), 'reason', 'vacation'), gen_random_uuid());
      execute 'reset role'; raise exception 'MCU_NOT_REFUSED';
    exception when others then insert into mcu_live(step, ok, detail) values ('2a accountant (no custodian role) take refused', sqlerrm <> 'MCU_NOT_REFUSED' and (sqlerrm ~ 'للمالك|مسموح|صلاحي' or sqlstate = '42501'),
      case when sqlerrm = 'MCU_NOT_REFUSED' then 'NOT refused (undone)' else sqlerrm end); end;
    execute 'reset role'; end if;
  if rx_sub is not null then begin perform pg_temp.mcu_as(rx_sub); execute 'set local role authenticated';
      res := public.clinic_finance_main_custody('take', jsonb_build_object('counts', jsonb_build_object('1', 1), 'reason', 'vacation'), gen_random_uuid());
      execute 'reset role'; raise exception 'MCU_NOT_REFUSED';
    exception when others then insert into mcu_live(step, ok, detail) values ('2b reception (no custodian role) take refused', sqlerrm <> 'MCU_NOT_REFUSED',
      case when sqlerrm = 'MCU_NOT_REFUSED' then 'NOT refused (undone)' else sqlerrm end); end;
    execute 'reset role'; end if;

  -- 3 SA takes custody, count = book
  cnts := pg_temp.mcu_counts(book);
  perform pg_temp.mcu_as(sa_sub); execute 'set local role authenticated';
  res := public.clinic_finance_main_custody('take', jsonb_build_object('counts', cnts, 'reason', 'vacation', 'note', 'تجربة'), gen_random_uuid()); execute 'reset role';
  insert into mcu_live(step, ok, detail) values ('3 SA take (closes the holder''s shift)', (res->>'closed_shift')::uuid = old_shift,
    'counted=' || (res->>'counted') || ' expected=' || (res->>'expected') || ' difference=' || (res->>'difference') || ' from=' || (res->>'from'));

  -- 4 one open main shift, his; the old one submitted
  insert into mcu_live(step, ok, detail) select '4 one open main shift, SA''s; old submitted',
    count(*) filter (where s.status = 'open') = 1 and bool_or(s.status = 'open' and s.cashier_id = sa) and bool_or(s.id = old_shift and s.status = 'submitted'),
    'open main shifts=' || count(*) filter (where s.status = 'open')
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'main' where s.status = 'open' or s.id = old_shift;

  -- 5 receive one pending handover (undone)
  select t.id into t_id from clinic_finance.treasury_transfers t join clinic_finance.registers r on r.id = t.to_register and r.treasury_kind = 'main'
   where t.status = 'pending' and t.created_by <> sa order by t.created_at limit 1;
  if t_id is null then insert into mcu_live(step, ok, detail) values ('5 receive a handover', null, 'no pending handover now — skipped');
  else begin perform pg_temp.mcu_as(sa_sub); execute 'set local role authenticated';
      res2 := public.clinic_finance_treasury_command('transfer_review', jsonb_build_object('id', t_id, 'approve', true, 'note', 'استلمت المبلغ في الخزينة الرئيسية'), gen_random_uuid());
      execute 'reset role'; raise exception 'MCU_OK:%', res2->>'status';
    exception when others then insert into mcu_live(step, ok, detail) values ('5 SA receives a pending handover (undone)', sqlerrm like 'MCU_OK:approved%', sqlerrm); end;
    execute 'reset role'; end if;

  -- 6 previous holder: banner, seen, take back
  perform pg_temp.mcu_as(holder_sub); execute 'set local role authenticated';
  st := public.clinic_finance_main_custody('status', '{}'::jsonb, null);
  insert into mcu_live(step, ok, detail) values ('6a holder sees taken_from_me', jsonb_array_length(st->'taken_from_me') = 1 and (st->>'can_take')::boolean, 'by=' || coalesce(st->'taken_from_me'->0->>'by', '?'));
  perform public.clinic_finance_main_custody('seen', '{}'::jsonb, null);
  st := public.clinic_finance_main_custody('status', '{}'::jsonb, null);
  insert into mcu_live(step, ok, detail) values ('6b seen clears it', jsonb_array_length(st->'taken_from_me') = 0, 'ok');
  book := (st->>'expected')::numeric;
  res := public.clinic_finance_main_custody('take', jsonb_build_object('counts', pg_temp.mcu_counts(book), 'reason', 'return'), gen_random_uuid());
  st := public.clinic_finance_main_custody('status', '{}'::jsonb, null); execute 'reset role';
  insert into mcu_live(step, ok, detail) values ('6c holder takes it back («رجوع»)', (st->'holder'->>'mine')::boolean and jsonb_array_length(st->'log') = 2 + (select count(*) from clinic_finance.main_custody_log where created_at < now() - interval '1 second'),
    'counted=' || (res->>'counted') || ' difference=' || (res->>'difference') || ' · log rows=' || jsonb_array_length(st->'log'));

  -- 7 quick actions + grants
  perform pg_temp.mcu_as(sa_sub); execute 'set local role authenticated';
  st := public.clinic_finance_main_custody('status', '{}'::jsonb, null); execute 'reset role';
  insert into mcu_live(step, ok, detail) values ('7a SA my_collection_register', true, coalesce(st->'my_collection_register'->>'name', 'none yet (expected until the register script is run)'));
  insert into mcu_live(step, ok, detail) select '7b grants', has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute'), 'ok'
    from pg_proc p where p.oid = 'public.clinic_finance_main_custody(text,jsonb,uuid)'::regprocedure;
end $$;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261130320000_main_custody.rollback.sql >>>
set local lock_timeout = '5s';
drop function if exists public.clinic_finance_main_custody(text, jsonb, uuid);
drop table if exists clinic_finance.main_custody_log;
-- <<< END ROLLBACK BODY <<<
insert into mcu_live(step, ok, detail) select '8 rollback body', to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is null and to_regclass('clinic_finance.main_custody_log') is null, 'dropped';

select step, ok, detail from mcu_live order by n;
rollback;

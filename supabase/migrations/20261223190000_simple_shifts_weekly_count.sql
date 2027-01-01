-- Simple shifts, step 7 (owner 2026-12-23): the main and branch safes are counted once a week instead of living by shifts.
--   * Branch safe (an active intermediate register): a count is a row of its own. The shift is NOT closed, so a payout waiting for approval is
--     never blocked or moved, and no second case is forced on one shift (cash_cases holds one per shift).
--   * Main safe: the count is today's «جرد الخزينة الرئيسية» (closes and reopens at once). New: while the switch is ON a count that matches
--     exactly needs no second person. A difference goes to review and to «فروق الخزينة» exactly as today.
--   * Blind: whoever may count a safe gets no balance, no expected amount and no difference. The first count that doesn't match asks for
--     another one, without a figure; the next one is saved as it is.
--   * A branch difference changes nothing until somebody else decides: «سجّل الفرق» books it (Dr cash / Cr 4119, or Dr 5227 / Cr cash; the same
--     accounts and entry source as the settlement of a cash case), or «يتعدّ تاني». Neither the counter nor the holder of the safe can decide.
--     Nobody is charged here. Only while the counted shift is still open: a shift that ended had its own closing count, which already holds
--     the same difference, and booking both would count it twice.
--   * «دفتر الأيام»: opening, in, out and closing BOOK balance per business day (04:00). Worked out from the ledger when opened: no job, no table.
--   * The bell: «ميعاد عدّ الخزنة» for the holder 7 days after the last count, and a difference line for the reviewers. No amounts, no job.
-- The switch is not touched. While it is OFF nobody can count here and the main count behaves exactly as before.
-- Rollback: supabase/rollbacks/20261223190000_simple_shifts_weekly_count.rollback.sql — live dry-run: tests/simple-shifts-weekly-count-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.safe_counts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.money_notices_feed()') is null then raise exception 'طبّق ملف «مين لسه عنده فلوس» (20261223180000) الأول'; end if;
  if to_regprocedure('public.clinic_finance_main_count(jsonb,text,uuid)') is null or to_regprocedure('clinic_finance.main_custodian()') is null
     or not exists (select 1 from clinic_finance.accounts where code = '4119') or not exists (select 1 from clinic_finance.accounts where code = '5227') then
    raise exception 'جرد الخزينة الرئيسية أو تسوية فروق الخزن مش موجودين'; end if;
end $$;

create table clinic_finance.safe_counts (
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null references clinic_finance.registers(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  counted_by uuid not null references public.admins(id),
  amount numeric(14,2) not null check (amount >= 0),
  counts jsonb,
  expected_amount numeric(14,2) not null,                         -- the book at that moment; reviewers only
  status text not null check (status in ('first', 'matched', 'waiting', 'booked', 'again', 'replaced', 'main')),
  at timestamptz not null default clock_timestamp(),
  decided_by uuid references public.admins(id), decided_at timestamptz, note text check (length(note) <= 500),
  entry_id uuid references clinic_finance.entries(id),
  token uuid not null,
  unique (counted_by, token),
  check (decided_by is distinct from counted_by),
  check ((status = 'booked') = (entry_id is not null)));
create index safe_counts_register on clinic_finance.safe_counts(register_id, at desc);
create unique index safe_counts_one_waiting on clinic_finance.safe_counts(register_id) where status = 'waiting';
alter table clinic_finance.safe_counts enable row level security;
revoke all on clinic_finance.safe_counts from public, anon, authenticated;

-- every safe with who holds it, its last real count and when the next one is due. An unused main (no open shift, no balance) is left out
create function clinic_finance.safes_state() returns table(register_id uuid, name text, main boolean, branch_id uuid, shift_id uuid, holder uuid,
  last_id uuid, last_at timestamptz, last_by uuid, last_status text, due_at timestamptz)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return query
  select r.id, r.name::text, r.treasury_kind = 'main', r.branch_id, s.id, coalesce(s.cashier_id, r.assigned_to), c.id, c.at, c.who, c.st,
         case when c.at is null then coalesce(st.updated_at, r.created_at) when c.st = 'again' then c.dec
              else ((clinic_reception.business_day(c.at) + 7)::timestamp + interval '4 hours') at time zone 'Africa/Cairo' end
    from clinic_finance.registers r
    cross join (select y.updated_at from clinic_finance.simple_shift_settings y where y.id) st
    left join lateral (select x.id, x.cashier_id from clinic_finance.shifts x where x.register_id = r.id and x.status = 'open' and x.ended_at is null order by x.opened_at desc limit 1) s on true
    left join lateral (
      select z.* from (
        select k.id, k.at, k.counted_by as who, case when k.status = 'waiting' and k.shift_id is distinct from s.id then 'replaced' else k.status end as st, k.decided_at as dec
          from clinic_finance.safe_counts k where k.register_id = r.id and r.treasury_kind <> 'main' and k.status <> 'first'
        union all
        select m.id, m.closed_at, m.cashier_id, case when m.status = 'submitted' then 'main_waiting' else 'matched' end, null
          from clinic_finance.shifts m where m.register_id = r.id and r.treasury_kind = 'main' and m.closed_at is not null and m.counted is not null) z
      order by z.at desc limit 1) c on true
   where r.treasury_kind = 'main' and (s.id is not null or clinic_finance.treasury_balance(r.id) <> 0)
      or r.treasury_kind = 'collection' and exists (select 1 from clinic_finance.intermediate_registers i where i.register_id = r.id and i.active);
end $$;

create function clinic_finance.safe_counter(p_main boolean, p_branch uuid, p_holder uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.simple_shifts_on() and case when p_main then clinic_finance.main_custodian() and p_holder is not distinct from public.my_admin_id()
    else public.my_admin_id() = p_holder or exists (select 1 from clinic_finance.hand_in_receivers c where c.branch_id = p_branch and public.my_admin_id() in (c.receiver_admin, c.deputy_admin)) end $$;

create function public.clinic_finance_safes(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); boss boolean; z record; k clinic_finance.safe_counts%rowtype; sid uuid; amt numeric; cn jsonb; expected numeric; st text; res jsonb;
  may boolean; reviewer boolean; e uuid; txt text; diff numeric;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  boss := public.has_role('super_admin') or public.has_role('financial_manager') or public.has_role('general_manager');
  reviewer := boss and clinic_finance.allowed('review');

  if p_action = 'list' then
    return jsonb_build_object('enabled', clinic_finance.simple_shifts_on(), 'safes', coalesce((select jsonb_agg(jsonb_build_object(
        'id', q.register_id, 'name', q.name, 'main', q.main, 'holder', clinic_finance.hand_in_name(q.holder), 'last_at', q.last_at, 'last_by', clinic_finance.hand_in_name(q.last_by),
        'last_status', q.last_status, 'due_at', q.due_at, 'due', q.due_at <= now(), 'can_count', q.cnt, 'can_book', boss and not q.cnt,
        'balance', case when boss and not q.cnt then clinic_finance.treasury_balance(q.register_id) end,
        'waiting', case when q.last_status = 'waiting' and boss and not q.cnt then (select jsonb_build_object('id', w.id, 'counted', w.amount, 'expected', w.expected_amount, 'difference', w.amount - w.expected_amount,
             'can_decide', reviewer and me <> w.counted_by and me is distinct from q.holder) from clinic_finance.safe_counts w where w.id = q.last_id) end)
        order by q.main, q.name)
      from (select f.*, clinic_finance.safe_counter(f.main, f.branch_id, f.holder) cnt from clinic_finance.safes_state() f) q
     where clinic_finance.branch_visible(q.branch_id) and (boss or q.cnt)), '[]'::jsonb));
  end if;

  if p_action = 'book' then
    select * into z from clinic_finance.safes_state() f where f.register_id::text = p->>'register_id' and clinic_finance.branch_visible(f.branch_id);
    if not found or not boss then raise exception 'الخزنة دي مش متاحة ليك' using errcode = '42501'; end if;
    if clinic_finance.safe_counter(z.main, z.branch_id, z.holder) then raise exception 'إنت اللي بتعدّ الخزنة دي، فالأرقام مخفية عنك' using hint = 'blind'; end if;
    return jsonb_build_object('days', (
        with moves as (select clinic_reception.business_day(n.created_at) dy, sum(l.debit) i, sum(l.credit) o from clinic_finance.entries n join clinic_finance.lines l on l.entry_id = n.id
                         join clinic_finance.shifts x on x.id = n.shift_id where x.register_id = z.register_id and clinic_finance.is_cash_account(l.account) group by 1),
             span as (select g::date dy from generate_series(clinic_reception.business_day(now()) - 13, clinic_reception.business_day(now()), interval '1 day') g),
             run as (select a.dy, coalesce(m.i, 0) i, coalesce(m.o, 0) o, coalesce((select sum(b.i - b.o) from moves b where b.dy < a.dy), 0) opening from span a left join moves m on m.dy = a.dy)
        select jsonb_agg(jsonb_build_object('day', run.dy, 'opening', run.opening, 'in', run.i, 'out', run.o, 'closing', run.opening + run.i - run.o) order by run.dy desc) from run),
      'counts', coalesce((select jsonb_agg(jsonb_build_object('at', h.at, 'by', clinic_finance.hand_in_name(h.counted_by), 'counted', h.amount, 'difference', h.amount - h.expected_amount,
          'status', case when h.status = 'waiting' and h.shift_id is distinct from z.shift_id then 'replaced' else h.status end, 'decided_by', clinic_finance.hand_in_name(h.decided_by), 'note', h.note) order by h.at desc)
        from (select * from clinic_finance.safe_counts c where c.register_id = z.register_id order by c.at desc limit 10) h), '[]'::jsonb));
  end if;

  if p_action not in ('count', 'decide') then raise exception 'إجراء غير معروف'; end if;
  perform clinic_finance.lock_day();

  if p_action = 'count' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    amt := clinic_finance.hand_in_amount(p); cn := case when jsonb_typeof(p->'counts') = 'object' and p->'counts' <> '{}'::jsonb then p->'counts' end;
    select * into k from clinic_finance.safe_counts c where c.counted_by = me and c.token = p_token;
    if found then
      if k.register_id::text is distinct from p->>'register_id' or k.amount <> amt then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return jsonb_build_object('status', case when k.status = 'first' then 'recount' else 'done' end);
    end if;
    if not clinic_finance.simple_shifts_on() then raise exception 'العدّ الأسبوعي لسه مقفول'; end if;
    select * into z from clinic_finance.safes_state() f where f.register_id::text = p->>'register_id' and clinic_finance.branch_visible(f.branch_id);
    if not found then raise exception 'الخزنة مش موجودة'; end if;
    if not clinic_finance.safe_counter(z.main, z.branch_id, z.holder) then
      raise exception '%', case when z.main then 'العدّ للي ماسك الخزينة الرئيسية بس' else 'العدّ للي ماسك الخزنة أو المستلم أو النايب بس' end using errcode = '42501'; end if;
    sid := z.shift_id;
    if sid is null then
      if z.holder is distinct from me then raise exception 'الخزنة مقفولة دلوقتي. لازم اللي ماسكها يفتحها الأول'; end if;
      sid := clinic_finance.hand_in_receiver_shift(z.register_id);
    end if;
    if z.main and cn is null then
      if amt <> 0 then raise exception 'الخزينة الرئيسية بتتعدّ بالفئات' using hint = 'counts'; end if;
      cn := '{"200": 0}'; end if;
    expected := clinic_finance.shift_available(sid); st := case when amt = expected then 'matched' else 'waiting' end;
    if st = 'waiting' and not exists (select 1 from clinic_finance.safe_counts c where c.register_id = z.register_id and c.counted_by = me and c.status = 'first' and c.at > now() - interval '1 hour'
         and not exists (select 1 from clinic_finance.safe_counts d where d.register_id = c.register_id and d.status <> 'first' and d.at > c.at)) then
      insert into clinic_finance.safe_counts(register_id, shift_id, counted_by, amount, counts, expected_amount, status, token) values (z.register_id, sid, me, amt, cn, expected, 'first', p_token);
      return jsonb_build_object('status', 'recount');
    end if;
    if z.main then
      res := public.clinic_finance_main_count(cn, 'العدّ الأسبوعي', md5('safe-count:' || p_token::text)::uuid);
      if res->>'closed_shift' is distinct from sid::text then raise exception 'دي مش الخزينة الرئيسية بتاعة فرعك'; end if;
      st := 'main';
    else
      update clinic_finance.safe_counts set status = 'replaced' where register_id = z.register_id and status = 'waiting';
    end if;
    insert into clinic_finance.safe_counts(register_id, shift_id, counted_by, amount, counts, expected_amount, status, token) values (z.register_id, sid, me, amt, cn, expected, st, p_token) returning id into e;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'safe_counted', e, jsonb_build_object('register_id', z.register_id, 'counted', amt, 'expected', expected, 'status', st));
    return jsonb_build_object('status', 'done');
  end if;

  -- decide: somebody who neither counted nor holds the safe
  if not reviewer then raise exception 'القرار للإدارة المالية بس' using errcode = '42501'; end if;
  select * into k from clinic_finance.safe_counts c where c.id::text = p->>'id' for update;
  if not found then raise exception 'العدّ ده مش موجود'; end if;
  select * into z from clinic_finance.safes_state() f where f.register_id = k.register_id and clinic_finance.branch_visible(f.branch_id);
  if not found then raise exception 'الخزنة دي مش متاحة ليك' using errcode = '42501'; end if;
  if me = k.counted_by or me is not distinct from z.holder then raise exception 'القرار لازم يكون من شخص تاني غير اللي عدّ وغير اللي ماسك الخزنة' using errcode = '42501'; end if;
  if p->>'book' is null or p->>'book' not in ('true', 'false') then raise exception 'حدد القرار'; end if;
  if k.status = (case when (p->>'book')::boolean then 'booked' else 'again' end) and k.decided_by = me then return jsonb_build_object('status', k.status); end if;
  if k.status <> 'waiting' then raise exception 'العدّ ده خلاص اتقرر فيه أو اتعدّ بعده'; end if;
  if k.shift_id is distinct from z.shift_id then raise exception 'الخزنة اتقفلت بعد العدّ ده، وفرقها اتحسب في عدّ القفل' using hint = 'shift_ended'; end if;
  txt := left(btrim(coalesce(p->>'note', '')), 500); if length(txt) < 3 then raise exception 'اكتب السبب' using hint = 'note'; end if;
  diff := k.amount - k.expected_amount;
  if (p->>'book')::boolean then
    if diff < 0 and clinic_finance.shift_available(k.shift_id) < -diff then raise exception 'رصيد الخزنة دلوقتي أقل من الفرق. اطلب عدّ تاني'; end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('cash_case_settlement', k.id, 'فرق العدّ الأسبوعي — ' || z.name, k.shift_id, me) returning id into e;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (e, case when diff > 0 then '1111' else '5227' end, abs(diff), 0), (e, case when diff > 0 then '4119' else '1111' end, 0, abs(diff));
    st := 'booked';
  else st := 'again'; end if;
  update clinic_finance.safe_counts set status = st, decided_by = me, decided_at = now(), note = txt, entry_id = e where id = k.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'safe_count_' || st, k.id, jsonb_build_object('difference', diff, 'note', txt, 'entry_id', e));
  return jsonb_build_object('status', st);
end $$;

-- the main count, everywhere it is used: a second person only when there is a difference
alter function public.clinic_finance_main_count(jsonb, text, uuid) rename to main_count_before_weekly;
alter function public.main_count_before_weekly(jsonb, text, uuid) set schema clinic_finance;
create function public.clinic_finance_main_count(p_counts jsonb, p_note text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.main_count_before_weekly(p_counts, p_note, p_token); sid uuid := nullif(v->>'closed_shift', '')::uuid;
begin
  if clinic_finance.simple_shifts_on() and sid is not null and (v->>'difference')::numeric = 0 then
    update clinic_finance.shifts set status = 'reviewed', review_note = 'مطابق بالظبط، مش محتاج مراجعة', reviewed_by = null, reviewed_at = now()
     where id = sid and status = 'submitted' and is_main and counted = clinic_finance.shift_cash(id);
    if found then insert into clinic_finance.audit(actor, action, entity_id, detail) values (public.my_admin_id(), 'shift_reviewed', sid, jsonb_build_object('difference', 0, 'auto', true)); end if;
  end if;
  return v;
end $$;

-- the bell lines join the money lines of step 6
alter function clinic_finance.money_notices_feed() rename to money_notices_before_safes;
create function clinic_finance.money_notices_feed() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); base jsonb := clinic_finance.money_notices_before_safes(); extra jsonb;
begin
  if me is null or not clinic_finance.simple_shifts_on() then return base; end if;
  begin
    select jsonb_agg(jsonb_build_object('key', q.key, 'type', q.type, 'id', q.id, 'at', q.at, 'native_read', false, 'message', q.message,
        'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = q.key)) order by q.at desc) into extra
    from (
      select 'money_count:' || f.register_id || ':' || to_char(f.due_at at time zone 'Africa/Cairo', 'YYYYMMDD') as key, 'money_count' as type, f.register_id::text as id, f.due_at as at, 'ميعاد عدّ «' || f.name || '»' as message
        from clinic_finance.safes_state() f where f.holder = me and f.due_at <= now() and clinic_finance.safe_counter(f.main, f.branch_id, f.holder)
      union all
      select 'money_diff:' || f.last_id, 'money_diff', f.register_id::text, f.last_at, 'فيه فرق في عدّ «' || f.name || '» مستني قرارك'
        from clinic_finance.safes_state() f where f.last_status = 'waiting' and me <> f.last_by and me is distinct from f.holder and clinic_finance.branch_visible(f.branch_id)
         and not clinic_finance.safe_counter(f.main, f.branch_id, f.holder) and clinic_finance.allowed('review')
         and (public.has_role('super_admin') or public.has_role('financial_manager') or public.has_role('general_manager'))) q;
  exception when others then return base; end;
  return coalesce(base, '[]'::jsonb) || coalesce(extra, '[]'::jsonb);
end $$;

revoke all on function clinic_finance.safes_state() from public, anon, authenticated;
revoke all on function clinic_finance.safe_counter(boolean, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.main_count_before_weekly(jsonb, text, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.money_notices_before_safes() from public, anon, authenticated;
revoke all on function clinic_finance.money_notices_feed() from public, anon, authenticated;
revoke all on function public.clinic_finance_main_count(jsonb, text, uuid) from public, anon;
grant execute on function public.clinic_finance_main_count(jsonb, text, uuid) to authenticated;
revoke all on function public.clinic_finance_safes(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_safes(text, jsonb, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;

-- «تظبيط الخزينة الرئيسية برقم واحد» (owner 2026-12-24, relayed by the main chat): no two-person count plan. The owner gives ONE real figure, the
-- main safe's book is levelled to it, and the settlements that were booked because of a system error are reversed and named so.
-- New: public.clinic_finance_owner_safe_level(action, payload, token) — super_admin only
--   'status'   the main safes I may see: the open shift, the book now, cash on its way out, and the settled differences that can still be reversed
--   'preview'  {shift_id, counted, reverse:[case ids]} → book before, what the reversals bring back, the book after them and the last difference.
--              Nothing is written.
--   'apply'    the same + reason + shown_difference (the number the owner saw). If anything moved in between it refuses and nothing is written.
-- What is posted, all on the main safe's OPEN shift, dated today (the old days and the old entries stay as they are):
--   * a shortage written off on this safe by a system error:   Dr safe / Cr 5227
--   * a surplus booked as income by a system error:            Dr 4119 / Cr safe  (the same cash was already in the safe's book once)
--   * the difference that is left, if any:                     surplus Dr safe / Cr 4119, shortage Dr 5227 / Cr safe
-- A case can be reversed once (primary key + the entry's unique source). Refused: a case not settled, charged to an employee, a shortage of another
-- place, another branch's, or a surplus that a patient's receipt was already taken from. The cases themselves are not edited.
-- No existing function, guard or table is changed.
-- Rollback: supabase/rollbacks/20261224190000_owner_safe_level.rollback.sql — live dry-run: tests/owner-safe-level-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.safe_levels') is not null or to_regprocedure('public.clinic_finance_owner_safe_level(text,jsonb,uuid)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regprocedure('clinic_finance.branch_visible(uuid)') is null
     or to_regclass('clinic_finance.cash_cases') is null or to_regclass('clinic_finance.cross_shift_settlements') is null
     or not exists (select 1 from clinic_finance.accounts where code = '4119') or not exists (select 1 from clinic_finance.accounts where code = '5227') then
    raise exception 'مكونات الخزينة وفروقها غير موجودة'; end if;
end $$;

create table clinic_finance.safe_levels(
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null references clinic_finance.registers(id),
  shift_id uuid not null references clinic_finance.shifts(id),
  book_before numeric(14,2) not null,
  brought_back numeric(14,2) not null,
  counted numeric(14,2) not null check (counted >= 0),
  difference numeric(14,2) not null,
  entry_id uuid references clinic_finance.entries(id),
  reason text not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  token uuid not null,
  unique (created_by, token));
create table clinic_finance.safe_level_reversals(
  case_id uuid primary key references clinic_finance.cash_cases(id),
  level_id uuid not null references clinic_finance.safe_levels(id),
  entry_id uuid not null references clinic_finance.entries(id),
  amount numeric(14,2) not null);
alter table clinic_finance.safe_levels enable row level security;
alter table clinic_finance.safe_level_reversals enable row level security;
revoke all on clinic_finance.safe_levels from public, anon, authenticated;
revoke all on clinic_finance.safe_level_reversals from public, anon, authenticated;

-- the settled differences that may be reversed on this safe. effect = what the reversal does to the safe's book
create function clinic_finance.safe_level_cases(p_register uuid)
returns table(case_id uuid, effect numeric, kind text, place text, happened_at timestamptz, settled_at timestamptz, note text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select k.id, case k.settle_kind when 'shortage_expense' then a.v else -a.v end, k.settle_kind, g.name, coalesce(s.ended_at, s.closed_at, s.opened_at), k.settle_reviewed_at, k.settle_note
    from clinic_finance.cash_cases k
    join clinic_finance.shifts s on s.id = k.shift_id
    join clinic_finance.registers g on g.id = s.register_id
    join clinic_finance.registers safe on safe.id = p_register and safe.branch_id = g.branch_id
    cross join lateral (select sum(l.debit) v from clinic_finance.lines l where l.entry_id = k.settle_entry_id
                          and l.account = case k.settle_kind when 'shortage_expense' then '5227' else l.account end) a
   where k.settle_status = 'approved' and k.settle_entry_id is not null and a.v > 0
     and (k.settle_kind = 'surplus_income' or (k.settle_kind = 'shortage_expense' and g.id = safe.id))
     and not exists (select 1 from clinic_finance.safe_level_reversals x where x.case_id = k.id)
     and not exists (select 1 from clinic_finance.cross_shift_settlements x where x.case_id = k.id)
     and not exists (select 1 from clinic_finance.entries e where e.source = 'manual_reversal' and e.source_id = k.settle_entry_id)
$$;
revoke all on function clinic_finance.safe_level_cases(uuid) from public, anon, authenticated;

create function public.clinic_finance_owner_safe_level(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'); prev clinic_finance.safe_levels%rowtype; sh clinic_finance.shifts%rowtype;
  safe clinic_finance.registers%rowtype; ids uuid[]; real_cash numeric; book numeric; back numeric := 0; left_over numeric; found_n int; why text;
  lev uuid := gen_random_uuid(); ent uuid; one record; made int := 0;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'تظبيط الخزينة لصاحب المركز بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('status', 'preview', 'apply') then raise exception 'إجراء غير معروف'; end if;

  if p_action = 'status' then
    return jsonb_build_object('safes', coalesce((select jsonb_agg(jsonb_build_object('register_id', g.id, 'name', g.name, 'shift_id', o.id,
        'book', case when o.id is not null then clinic_finance.shift_available(o.id) end,
        'on_its_way_out', case when o.id is not null then clinic_finance.shift_in_transit(o.id) end,
        'cases', coalesce((select jsonb_agg(jsonb_build_object('id', c.case_id, 'effect', c.effect, 'kind', c.kind, 'place', c.place, 'at', c.happened_at,
                    'settled_at', c.settled_at, 'note', c.note) order by c.happened_at desc) from clinic_finance.safe_level_cases(g.id) c), '[]'::jsonb),
        'last', (select jsonb_build_object('at', z.created_at, 'counted', z.counted, 'difference', z.difference, 'reason', z.reason)
                   from clinic_finance.safe_levels z where z.register_id = g.id order by z.created_at desc limit 1)) order by g.name)
      from clinic_finance.registers g
      left join lateral (select s.id from clinic_finance.shifts s where s.register_id = g.id and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1) o on true
     where g.treasury_kind = 'main' and clinic_finance.branch_visible(g.branch_id)), '[]'::jsonb));
  end if;

  if p_action = 'apply' then
    if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
    perform clinic_finance.lock_day();
    select * into prev from clinic_finance.safe_levels z where z.created_by = me and z.token = p_token;
    if found then
      if prev.shift_id::text is distinct from p->>'shift_id' or prev.counted::text is distinct from (case when p->>'counted' ~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then round((p->>'counted')::numeric, 2)::text end) then
        raise exception 'مفتاح العملية مستخدم في تظبيط تاني'; end if;
      return jsonb_build_object('id', prev.id, 'book', prev.book_before, 'brought_back', prev.brought_back, 'counted', prev.counted, 'difference', prev.difference, 'replayed', true);
    end if;
  end if;
  if coalesce(p->>'counted', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'اكتب الفلوس اللي في الخزينة فعلاً' using hint = 'counted'; end if;
  real_cash := round((p->>'counted')::numeric, 2);
  if p_action = 'apply' then select * into sh from clinic_finance.shifts s where s.id::text = p->>'shift_id' for update;
  else select * into sh from clinic_finance.shifts s where s.id::text = p->>'shift_id'; end if;
  if sh.id is null then raise exception 'الخزينة مش موجودة'; end if;
  select * into safe from clinic_finance.registers g where g.id = sh.register_id;
  if safe.treasury_kind is distinct from 'main' or not clinic_finance.branch_visible(safe.branch_id) then raise exception 'التظبيط للخزينة الرئيسية بس' using errcode = '42501'; end if;
  if sh.status <> 'open' or sh.ended_at is not null then raise exception 'وردية الخزينة الرئيسية اتقفلت — افتحها وابدأ من الأول' using hint = 'moved'; end if;
  if jsonb_typeof(coalesce(p->'reverse', '[]'::jsonb)) <> 'array' then raise exception 'قايمة الفروق مش صحيحة'; end if;
  select coalesce(array_agg(distinct t.v::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(p->'reverse', '[]'::jsonb)) t(v);
  if p_action = 'apply' then perform 1 from clinic_finance.cash_cases k where k.id = any(ids) order by k.id for update; end if;
  select coalesce(sum(c.effect), 0), count(*) into back, found_n from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids);
  if found_n <> cardinality(ids) then raise exception 'فيه فرق في القايمة مش ممكن يترجع (اترجع قبل كده، أو متحمّل على موظف، أو مش بتاع الخزينة دي)' using hint = 'moved'; end if;
  book := clinic_finance.shift_available(sh.id);
  left_over := real_cash - (book + back);
  if p_action = 'preview' then
    return jsonb_build_object('book', book, 'brought_back', back, 'after', book + back, 'counted', real_cash, 'difference', left_over);
  end if;

  why := btrim(coalesce(p->>'reason', ''));
  if length(why) not between 5 and 500 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason'; end if;
  if coalesce(p->>'shown_difference', '') !~ '^-?[0-9]{1,11}(\.[0-9]{1,2})?$' or (p->>'shown_difference')::numeric <> left_over then
    raise exception 'فيه حركة حصلت على الخزينة بعد ما الرقم ظهرلك — راجع الرقم الجديد' using hint = 'moved'; end if;
  if left_over = 0 and found_n = 0 then raise exception 'الخزينة مظبوطة، مفيش حاجة تتسجل'; end if;
  insert into clinic_finance.safe_levels(id, register_id, shift_id, book_before, brought_back, counted, difference, reason, created_by, token)
    values (lev, safe.id, sh.id, book, back, real_cash, left_over, why, me, p_token);
  for one in select c.* from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids) order by c.effect desc, c.case_id loop
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('safe_level_reversal', one.case_id, case when one.effect > 0 then 'رجوع عجز اتسجل بخطأ من السيستم — ' else 'رجوع زيادة اتسجلت إيراد بخطأ من السيستم — ' end || one.place, sh.id, me)
      returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (ent, case when one.effect > 0 then '1111' else '4119' end, abs(one.effect), 0), (ent, case when one.effect > 0 then '5227' else '1111' end, 0, abs(one.effect));
    insert into clinic_finance.safe_level_reversals(case_id, level_id, entry_id, amount) values (one.case_id, lev, ent, one.effect);
    made := made + 1;
  end loop;
  if left_over <> 0 then
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values ('safe_level', lev, 'تظبيط الخزينة الرئيسية على الرقم الفعلي — ' || safe.name, sh.id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (ent, case when left_over > 0 then '1111' else '5227' end, abs(left_over), 0), (ent, case when left_over > 0 then '4119' else '1111' end, 0, abs(left_over));
    update clinic_finance.safe_levels set entry_id = ent where id = lev;
  end if;
  if clinic_finance.shift_available(sh.id) <> real_cash then raise exception 'الخزينة ما اتظبطتش على الرقم — مفيش حاجة اتسجلت'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'safe_levelled', lev,
    jsonb_build_object('shift_id', sh.id, 'book', book, 'brought_back', back, 'counted', real_cash, 'difference', left_over, 'reversed', to_jsonb(ids), 'reason', why));
  return jsonb_build_object('id', lev, 'book', book, 'brought_back', back, 'counted', real_cash, 'difference', left_over, 'reversed', made);
end $$;
revoke all on function public.clinic_finance_owner_safe_level(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_owner_safe_level(text, jsonb, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

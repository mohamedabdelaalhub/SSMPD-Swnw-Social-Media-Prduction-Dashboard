-- A shortage of a safe is not written off after a later count found the safe level (main chat, 2026-12-24; draft, applied only with the owner's word).
-- Fault: a shortage case could be requested and approved weeks after the shift it belongs to, although the same safe had been counted and closed as
-- equal to its book since then. The write-off then took out of the book cash that the last count said was there.
-- Now, for a shortage of a safe that carries its cash from shift to shift (clinic_finance.carries_cash: the main safe, the platform custody):
--   1. the last counted close since the case is compared with the book up to that close. Nothing missing → the request AND the approval are refused
--      (hint 'count_first') with the date, the count and the book, and what to do: count again, close with the real figure.
--   2. a count that is still short lets it go on, never for more than that count misses (one shortage shows in the case of every later shift of a safe).
--   3. public.clinic_finance_case_count_override(case, reason): the owner only, a written reason, good for that count only, audited. The settlement
--      itself stays with two persons as today.
-- Not changed: collection drawers (they open empty, a later count says nothing about them), surpluses, refusing a request, what the count screens show.
-- No data is touched and nothing is posted by this file. In-place anchored patch of clinic_finance_case_settle (old body saved).
-- Rollback: supabase/rollbacks/20261224260000_late_shortage_fresh_count.rollback.sql — live dry-run: tests/late-shortage-fresh-count-live-rollback.sql
begin;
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
notify pgrst, 'reload schema';
commit;

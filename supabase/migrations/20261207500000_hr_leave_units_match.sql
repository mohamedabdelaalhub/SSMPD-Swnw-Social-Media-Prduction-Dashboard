-- HR leaves: the days of a leave must match its period (owner 2026-12-07, EMP-000008: «انا عامله الاجازة بنفسي، ليه ما اتسجلتش زي
-- ما عملتها؟» — a 20-day annual leave was saved 15/11 → 15/12 with 1 day because the form's «الكمية» kept its default 1).
-- The form now fills the days from the period (calendar days من … إلى) and shows them for review; the server refuses a leave whose
-- days (units) differ from the period unless a written reason is given in «سبب الاستثناء» (notice_reason, ≥ 3 letters).
-- Casual / sick / birth / excused were already forced equal by clinic_people.leave_rules(); this adds annual (and any future type).
-- Applies on INSERT, and on an UPDATE that changes from_date / to_date / units — except the approved early return
-- (clinic_people.leave_return_apply: return_status → 'approved'), which has its own reviewed reason and day count.
-- Live check 2026-12-07: all 9 pending / approved leaves already match their period (0 mismatched), so nothing existing is refused.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_people.requests') is null or to_regprocedure('clinic_people.leave_rules()') is null then raise exception 'قواعد الإجازات مش متطبّقة'; end if;
  if to_regprocedure('clinic_people.leave_units_match()') is not null then raise exception '20261207500000 متطبّق قبل كده'; end if;
end $$;

create function clinic_people.leave_units_match() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare days integer;
begin
  if new.kind is distinct from 'leave' or new.from_date is null or new.to_date is null or new.units is null then return new; end if;
  if tg_op = 'UPDATE' then
    if (new.from_date, new.to_date, new.units) is not distinct from (old.from_date, old.to_date, old.units) then return new; end if;
    if new.return_status = 'approved' and old.return_status is distinct from 'approved' then return new; end if;
  end if;
  days := new.to_date - new.from_date + 1;
  if new.units <> days and length(btrim(coalesce(new.notice_reason, ''))) < 3 then
    raise exception 'عدد أيام الإجازة (%) مش زي مدتها من % لـ % (% يوم) — صحّحه أو اكتب السبب في «سبب الاستثناء»',
      trim_scale(new.units), new.from_date, new.to_date, days;
  end if;
  return new;
end $$;
revoke all on function clinic_people.leave_units_match() from public, anon, authenticated;
create trigger requests_leave_units_match before insert or update on clinic_people.requests
  for each row execute function clinic_people.leave_units_match();

commit;

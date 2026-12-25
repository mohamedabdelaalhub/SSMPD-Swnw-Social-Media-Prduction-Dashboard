-- A safe is not closed with the count from before its last hand-overs came in (main chat, 2026-12-24; draft, applied only with the owner's word).
-- Fault: a hand-over enters the safe, minutes later the safe is counted or taken over and the number from before it is written down. The close went
-- through and the hand-over became a shortage, although the cash was there.
-- Now, for a safe that carries its cash (clinic_finance.carries_cash: the main safe, the platform custody), a count below the book is refused (hint
-- 'same_old_count') and the shift stays open when cash was received since the last count of that safe, and one of these holds:
--   * the count is the very number of the last count, or
--   * what is missing is exactly one of the hand-overs received since then, or exactly the newest of them together (the last 1, 2, 3 ...).
-- The message names the hand-overs. If they are in the safe: count again. If they really are not there: write «عدّيت تاني» in the note and save; the
-- close goes on as today, its case is opened, and the audit keeps the list ('same_old_count_confirmed').
-- One trigger, so every way of closing goes through it (the main count, the custody take, the plain close) and no function is replaced. Drawers that
-- open at 0, a count above or equal to the book, and a different shortage are not touched. Nothing is posted and no data is changed.
-- Rollback: supabase/rollbacks/20261224420000_same_old_safe_count.rollback.sql — live dry-run: tests/same-old-safe-count-live-rollback.sql
begin;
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
notify pgrst, 'reload schema';
commit;

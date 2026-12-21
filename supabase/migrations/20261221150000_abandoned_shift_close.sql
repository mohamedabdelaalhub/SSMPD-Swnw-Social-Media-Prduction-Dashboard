-- «قفل وردية موظف ساب الشغل» (owner 2026-12-21 via main chat 10: «موافق» on the idea, «موافق ابنيه» on the mockup).
-- An employee left and their collection shift stays «open» forever in «ورديات مستنية استلام» with nothing in it. Only a super admin
-- may close such a shift without a count, and only when it is EMPTY: open, not the main treasury, not the caller's own shift,
-- book cash 0, every channel (cash / bank / card / wallets) nets 0 on the shift, and nothing pending on it (requests, advance uses,
-- doctor payouts, supplier actions, business requests, cash vouchers, month-end cash, peer handovers, transfers to a treasury).
-- The shift is closed exactly as a normal close leaves it (status «submitted», counted 0, closed_at, close_event_no, audit
-- «shift_submitted»), plus an audit row «shift_abandoned_close» with who and why. No money moves, no entry is posted.
-- New function only — nothing existing is renamed or changed. No table is added.
-- Rollback: supabase/rollbacks/20261221150000_abandoned_shift_close.rollback.sql — live dry-run: tests/abandoned-shift-close-live-rollback.sql
begin;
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
commit;

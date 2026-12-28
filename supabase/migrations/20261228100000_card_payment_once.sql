-- A payment to the partner for the card purchases can be made once only (via the main chat, 2026-12-28; a fix, no new screen).
-- The screen «مصروفات ومطالبات» shows: the card file's balance less the approved payments the file does not have yet.
-- The hole: «does not have yet» was read from the queue. The queue says «done» the moment the line is written, but the dashboard reads the file only later
-- (up to an hour). In between nothing was subtracted: a payment already made showed as owed, and a second request for it was accepted.
-- Now: a payment counts as «in the file» only when its line (code SSMPD-…) has really been read back from the file.
-- Also: the balance was checked when a payment was asked for, never when it was approved. It is checked again on approval, from any screen.
-- Changes: two new functions, one trigger on clinic_finance.partner_moves, and two conditions inside public.clinic_finance_expenses_claims (found by text).
-- Nothing is posted and no row changes. The edge function ec-sync, which now writes before it reads, goes with it; either works without the other.
-- Rollback: supabase/rollbacks/20261228100000_card_payment_once.rollback.sql. Live dry-run: tests/card-payment-once-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.ec_payment_in_file(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.ec_partner_payments') is null or to_regprocedure('clinic_finance.ec_partner_file_balance()') is null then raise exception 'طبّق «مصروفات ومطالبات» الأول'; end if;
end $$;

-- the payment's own line, as read from the file (the code is the one ec_partner_move_posted queues)
create function clinic_finance.ec_payment_in_file(p_move uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.ec_source_rows s
    where s.source = 'sheet' and s.tab in ('tx', 'oe') and s.missing_since is null and s.payload->>'kind' = 'payment'
      and upper(btrim(s.payload->>'op_code')) = 'SSMPD-' || upper(left(replace(p_move::text, '-', ''), 10)))
$$;
revoke all on function clinic_finance.ec_payment_in_file(uuid) from public, anon, authenticated;

create function clinic_finance.ec_partner_move_check() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare left_ numeric;
begin
  if new.status = 'approved' and old.status = 'pending' and exists (select 1 from clinic_finance.ec_partner_payments where move_id = new.id) then
    select z.file + z.extra - coalesce((select sum(m.amount) from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
        where m.id <> new.id and m.status = 'approved' and not clinic_finance.ec_payment_in_file(m.id)), 0)
      into left_ from clinic_finance.ec_partner_file_balance() z;
    if new.amount > left_ then
      raise exception 'المبلغ بقى أكبر من رصيد الشريك في فايل الكروت (%). ارفض الطلب، ولو لسه فيه مستحق اعمل طلب جديد', round(left_, 2) using hint = 'balance_changed'; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.ec_partner_move_check() from public, anon, authenticated;
create trigger aa_ec_partner_move_check before update of status on clinic_finance.partner_moves for each row execute function clinic_finance.ec_partner_move_check();

do $$
declare f regprocedure; b text; n int; a constant text := 'not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = ''payment_row'' and o.ref_id = m.id and o.status = ''done'')'; z constant text := 'not clinic_finance.ec_payment_in_file(m.id)';
begin
  select count(*), min(p.oid::regprocedure::text) into n, b from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'ro_inner') and p.prosrc like '%ec_partner_payments%' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع (%)', n; end if;
  f := b::regprocedure; b := pg_get_functiondef(f);
  if (length(b) - length(replace(b, a, ''))) / length(a) <> 2 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع'; end if;
  execute replace(b, a, z);
end $$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;

-- «اللي سلّم خزنته ما يظهرلوش تاني إن عليه فلوس» (owner, repeated 2026-12-17 via main chat 10: «تسليم الخزن فيه مشكلة حقيقية … لما حد
-- بيسلم خزنة وما يتمش استلامها بيبعتله تانية انه لازم يسلمها ودا مش طبيعي»). Live evidence 2026-12-17: Zeina 5,710 owed twice, Mazen
-- 11,744.98 / Manar 422.50 / «خزينة مريم» 500 carried into every new shift, the intermediate's openings −645 → −1,290 → −2,580.
-- Cause: a new shift's opening_book is a SNAPSHOT of the whole register book (public.clinic_finance_open_shift, clinic_booking_shift).
-- The previous shift's handover posts its transfer only when the receiver confirms («استلمت») / the main custodian approves, so a shift
-- opened in between copies the cash already handed; the later receipt posts on the OLD shift and the snapshot never shrinks
-- → shift_cash (opening_book + own lines) asks the cashier for money she no longer has, and the next snapshot repeats it.
-- Rule (the same one cash cases already use since 20261206300000: «a collection drawer starts every shift physically empty — the
-- previous handover took everything»): a NON-MAIN shift on a 'collection' register always opens with opening_book = 0.
--   * one BEFORE INSERT trigger on clinic_finance.shifts — every opener is covered (clinic_finance_open_shift, clinic_booking_shift,
--     the reception bridge) without patching them;
--   * NOT applied to: main shifts / 'main' registers (custody really carries), the platform custody register(s)
--     (clinic_finance.platform_custody — its holder keeps the money across shifts by design), and any other register kind;
--   * the register book itself is untouched (it is the sum of real entries): a real old residue stays visible to the accountant on the
--     register (treasury_balance) and in its cash cases — it is just never owed again by the next cashier.
-- Existing shifts are NOT changed by this file (rule 11 / owner's word per data op): the cleanup is a separate ops script.
-- Rollback: supabase/rollbacks/20261218010000_shift_opening_zero.rollback.sql — live dry-run: tests/shift-opening-zero-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_opening_zero()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.shifts') is null or to_regclass('clinic_finance.registers') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'treasury_kind')
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'is_main') then
    raise exception 'أعمدة الخزن/الورديات المتوقعة مش موجودة'; end if;
end $$;

create function clinic_finance.shift_opening_zero() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare custody boolean := false;
begin
  if coalesce(new.opening_book, 0) = 0 or coalesce(new.is_main, false)
     or not exists (select 1 from clinic_finance.registers r where r.id = new.register_id and r.treasury_kind = 'collection') then
    return new;
  end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into custody using new.register_id;
  end if;
  if not custody then new.opening_book := 0; end if;
  return new;
end $$;
revoke all on function clinic_finance.shift_opening_zero() from public, anon, authenticated;

create trigger ab_shift_opening_zero before insert on clinic_finance.shifts
  for each row execute function clinic_finance.shift_opening_zero();
commit;

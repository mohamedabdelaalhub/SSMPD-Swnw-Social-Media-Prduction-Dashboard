-- F1 (finance-audit chat + owner 2026-12-18 via main chat 10: «لما حد يختار سلّم واقفل ورديتي يسلم ويقفل الوردية ما يسيبهاش مفتوحة»).
-- A reception collection drawer must never be «closed» while it still holds cash: a plain «قفل الوردية» leaves the money in a drawer no
-- shift owns any more (the next shift opens at 0 since 20261218010000), so nobody hands it and nobody receives it. The cash must go out
-- through «سلّم» (to a colleague / the intermediate «خزنة مريم» / the main treasury), which ends AND closes the shift on receipt.
-- Rule: public.clinic_finance_close_shift refuses when the shift is on a non-main 'collection' register (platform custody excluded — its
-- holder keeps money across shifts by design) and the counted total of p_counts is > 0. A count of 0 closes exactly as today.
-- How: the live public function is renamed to clinic_finance.close_shift_before_cash_guard (its body — the platform-share wrapper of
-- 20261207100000 — is untouched) and a thin public wrapper with the same signature / grants is put in front. Nothing else changes.
-- Rollback: supabase/rollbacks/20261218140000_close_shift_cash_guard.rollback.sql — live dry-run: tests/close-shift-cash-guard-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.close_shift_before_cash_guard(uuid,jsonb,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_close_shift(uuid,jsonb,text)') is null then raise exception 'دالة قفل الوردية مش موجودة'; end if;
end $$;

alter function public.clinic_finance_close_shift(uuid, jsonb, text) rename to close_shift_before_cash_guard;
alter function public.close_shift_before_cash_guard(uuid, jsonb, text) set schema clinic_finance;
revoke all on function clinic_finance.close_shift_before_cash_guard(uuid, jsonb, text) from public, anon, authenticated;

create function public.clinic_finance_close_shift(p_shift uuid, p_counts jsonb, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare total numeric := 0; c record; drawer boolean := false; custody boolean := false;
begin
  select exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                  where s.id = p_shift and s.status = 'open' and not coalesce(s.is_main, false) and r.treasury_kind = 'collection') into drawer;
  if drawer and to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select exists (select 1 from clinic_finance.platform_custody pc join clinic_finance.shifts s on s.register_id = pc.register_id where s.id = $1)'
      into custody using p_shift;
  end if;
  if drawer and not custody and jsonb_typeof(p_counts) = 'object' then
    for c in select key, value from jsonb_each_text(p_counts) loop
      if c.key ~ '^[0-9]+(\.[0-9]+)?$' and c.value ~ '^[0-9]{1,7}$' then total := total + c.key::numeric * c.value::numeric; end if;
    end loop;
    if total > 0 then
      raise exception 'في الدرج % ج كاش — الوردية ما تتقفلش والفلوس جواها. سلّمها بـ«سلّم» (لزميل أو للخزنة الوسيطة أو للرئيسية) وهي بتقفل الوردية لوحدها بعد الاستلام', total
        using hint = 'close_with_cash';
    end if;
  end if;
  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);
end $$;
revoke all on function public.clinic_finance_close_shift(uuid, jsonb, text) from public, anon;
grant execute on function public.clinic_finance_close_shift(uuid, jsonb, text) to authenticated;
commit;

-- Exact rollback of 20261213920000_intermediate_zero_handover: the saved peer_handover_pre_main body and the original amount CHECK.
-- Refused while a zero handover exists (the original CHECK would not hold) — decide those rows first.
begin;
set local lock_timeout = '5s';
do $$
declare d text; c record;
begin
  if to_regclass('clinic_finance.zero_handover_saved_defs') is null then raise exception 'الملف 20261213920000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.peer_handovers where amount = 0) then raise exception 'فيه تسليم بصفر مسجّل؛ مينفعش ترجع القيد القديم'; end if;
  select def into d from clinic_finance.zero_handover_saved_defs where sig = 'clinic_finance.peer_handover_pre_main(text,jsonb,uuid)';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
  alter table clinic_finance.peer_handovers drop constraint peer_handovers_amount_check;
  for c in select substr(sig, 12) n, def from clinic_finance.zero_handover_saved_defs where sig like 'constraint:%' loop
    execute format('alter table clinic_finance.peer_handovers add constraint %I %s', c.n, c.def);
  end loop;
end $$;
revoke all on function clinic_finance.peer_handover_pre_main(text, jsonb, uuid) from public, anon, authenticated;
drop table clinic_finance.zero_handover_saved_defs;
notify pgrst, 'reload schema';
commit;

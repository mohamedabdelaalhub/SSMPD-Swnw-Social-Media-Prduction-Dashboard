-- Rollback of 20261201170000_finance_expenses_gmail.sql («الإيميلات المربوطة»).
-- Refuses once a mail was read and kept (it is reference documentation, owner 2026-12-01) — the owner decides first.
-- Removes the vault refresh tokens of both mailboxes (= unlinks them). Raw rows already stored (source 'gmail') stay with the PR1 tables.
begin;
do $$ begin
  if to_regclass('clinic_finance.ec_gmail_accounts') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_email_messages) then raise exception 'فيه إيميلات اتقرت واتحفظت — الرجوع محتاج قرار المالك'; end if;
end $$;
delete from vault.secrets where name in (select 'swnw_ec_gmail_' || replace(id::text, '-', '') from clinic_finance.ec_gmail_accounts);
drop function public.clinic_finance_expenses_gmail(text, jsonb);
drop function public.ec_gmail_synced(uuid, boolean, int, text), public.ec_gmail_store(uuid, jsonb), public.ec_gmail_known(uuid, text[]), public.ec_gmail_due(),
  public.ec_gmail_finish(uuid, text, text), public.ec_gmail_begin(uuid, text);
drop table clinic_finance.ec_email_messages, clinic_finance.ec_gmail_states, clinic_finance.ec_gmail_accounts;
drop function clinic_finance.ec_service();
commit;

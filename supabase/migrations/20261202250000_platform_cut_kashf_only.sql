-- Platform share on «كشف» only (owner 2026-12-02: «نسبة المنصة بتتخصم من الكشف فقط، لا بتتخصم من جلسات ولا بتتخصم من استشارة او
-- متابعة، هي من الكشف فقط»). Until now the platform branch counted a booked service whose clinic_reception.consult_kind is K (كشف) OR
-- S (استشارة); from now on K only. Sessions and متابعة were already excluded. Three places carry that rule, each patched in ONE
-- place (exact text checked once, previous definition saved in clinic_reception.auto_time_saved_defs):
--   * clinic_reception.platform_cut(order, net)  — the platform share taken off the doctor's fee first (20261126200000)
--   * clinic_finance.month_end_lines(party, ...) — «حسابات آخر الشهر» / period audit: what the centre owes the platform (20261126180000)
--   * clinic_finance.ec_claim_audit(claim)       — «مطالبات المنصات»: the platform's own visits that are not in its claim (20261201150000)
-- Not retroactive: orders already executed keep the fee they got, and period audits already requested / approved keep their frozen
-- figure. A استشارة from a platform executed from now on: doctor fee on the full net, and nothing owed to the platform for it.
-- Rollback: supabase/rollbacks/20261202250000_platform_cut_kashf_only.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ declare k text; f regprocedure; d text;
  a constant text := $a$coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S')$a$;
  b constant text := $b$coalesce(clinic_reception.consult_kind(s.name), '') = 'K'$b$;
begin
  if to_regclass('clinic_reception.auto_time_saved_defs') is null then raise exception 'جدول النسخ المحفوظة غير موجود'; end if;
  if exists (select 1 from clinic_reception.auto_time_saved_defs where name like '%_before_kashf_only') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach k in array array['clinic_reception.platform_cut(uuid,numeric)', 'clinic_finance.month_end_lines(text,date,date)', 'clinic_finance.ec_claim_audit(uuid)'] loop
    f := to_regprocedure(k);
    if f is null then raise exception 'الدالة % غير موجودة', k; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'شرط الكشف/الاستشارة في % مش النسخة المتوقعة (md5 %)', k, md5(d); end if;
    insert into clinic_reception.auto_time_saved_defs values (split_part(split_part(k, '(', 1), '.', 2) || '_before_kashf_only', d);
    execute replace(d, a, b);
  end loop;
end $$;
revoke all on function clinic_reception.platform_cut(uuid, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_lines(text, date, date) from public, anon, authenticated;
revoke all on function clinic_finance.ec_claim_audit(uuid) from public, anon, authenticated;
commit;

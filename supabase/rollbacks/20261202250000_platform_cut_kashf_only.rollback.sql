-- Rollback of 20261202250000_platform_cut_kashf_only.sql: the three saved definitions come back (كشف + استشارة again).
-- Orders executed in between keep the fee they got.
begin;
set local lock_timeout = '5s';
do $$ declare k text; d text; begin
  foreach k in array array['platform_cut_before_kashf_only', 'month_end_lines_before_kashf_only', 'ec_claim_audit_before_kashf_only'] loop
    select def into d from clinic_reception.auto_time_saved_defs where name = k;
    if d is null then raise exception 'النسخة المحفوظة % مش موجودة', k; end if;
    execute d;
  end loop;
  delete from clinic_reception.auto_time_saved_defs where name like '%_before_kashf_only';
end $$;
revoke all on function clinic_reception.platform_cut(uuid, numeric) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_lines(text, date, date) from public, anon, authenticated;
revoke all on function clinic_finance.ec_claim_audit(uuid) from public, anon, authenticated;
commit;

-- Rollback of 20261213300000: approval_case_json gets its saved text back (no approved_by_me); stays VOLATILE.
begin;
do $$ declare d text; begin
  select def into d from clinic_reception.approval_cases_saved_defs where name = 'approval_case_json_before_refund_me';
  if d is null then raise exception 'الملف ده مش متطبّق'; end if;
  execute d;
  alter function clinic_reception.approval_case_json(uuid, boolean, uuid) volatile;
  delete from clinic_reception.approval_cases_saved_defs where name = 'approval_case_json_before_refund_me';
end $$;
revoke all on function clinic_reception.approval_case_json(uuid, boolean, uuid) from public, anon, authenticated;
commit;

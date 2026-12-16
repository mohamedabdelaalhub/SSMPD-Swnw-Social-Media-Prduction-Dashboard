-- RCM phase 1c/1d (finance screen, rule 9 «the button whose server answer is a refusal does not show»): the refund in the case JSON
-- (clinic_reception.approval_case_json → last_refund) gets one more field approved_by_me — true when the person reading approved that
-- refund. The financial manager who approved a refund cannot record its bank transfer (clinic_reception.approval_pay_refund), so the
-- screen hides «سجّل التحويل البنكي» for him. Exact anchor patch (count-checked), the previous text saved in
-- clinic_reception.approval_cases_saved_defs ('approval_case_json_before_refund_me'); volatility stays VOLATILE (20261213200000). Nothing removed.
-- Rollback: supabase/rollbacks/20261213300000_rcm_case_json_refund_me.rollback.sql
begin;
-- >>> body (copied verbatim into tests/approval-cases-finance-live-rollback.sql) >>>
do $$ declare d text; n int;
  a constant text := $a$'approved_by', clinic_reception.admin_name(rf.approved_by),$a$;
begin
  if to_regprocedure('clinic_reception.approval_case_json(uuid,boolean,uuid)') is null then raise exception 'طبّق 20261213100000 الأول'; end if;
  if exists (select 1 from clinic_reception.approval_cases_saved_defs where name = 'approval_case_json_before_refund_me') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في approval_case_json اتغيّرت (md5 %)', md5(d); end if;
  insert into clinic_reception.approval_cases_saved_defs(name, def) values ('approval_case_json_before_refund_me', d);
  execute replace(d, a, a || $b$ 'approved_by_me', rf.approved_by is not null and rf.approved_by = p_me,$b$);
  if (select provolatile from pg_proc where oid = 'clinic_reception.approval_case_json(uuid,boolean,uuid)'::regprocedure) <> 'v' then
    alter function clinic_reception.approval_case_json(uuid, boolean, uuid) volatile; end if;
end $$;
revoke all on function clinic_reception.approval_case_json(uuid, boolean, uuid) from public, anon, authenticated;
-- <<< body end <<<
commit;

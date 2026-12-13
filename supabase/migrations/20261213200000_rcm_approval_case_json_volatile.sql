-- RCM phase 1b fix (found by the live dry-run of tests/approval-cases-ui-live-rollback.sql, step 07): «ابدأ» (public.clinic_reception_approval
-- action 'start') answered NULL. clinic_reception.approval_case_json was declared STABLE, and it was called in the SAME statement as
-- clinic_reception.approval_case_start (which inserts the case): a STABLE function reads with the snapshot of the calling statement, so it
-- did not see the row just inserted. The only change: the function becomes VOLATILE (each call reads the latest rows). Body, arguments,
-- grants and every caller stay exactly as they are; nothing is removed.
-- Rollback: supabase/rollbacks/20261213200000_rcm_approval_case_json_volatile.rollback.sql
begin;
-- >>> body (copied verbatim into tests/approval-cases-ui-live-rollback.sql) >>>
do $$ begin
  if to_regprocedure('clinic_reception.approval_case_json(uuid,boolean,uuid)') is null then raise exception 'طبّق 20261213100000 الأول'; end if;
end $$;
alter function clinic_reception.approval_case_json(uuid, boolean, uuid) volatile;
-- <<< body end <<<
commit;

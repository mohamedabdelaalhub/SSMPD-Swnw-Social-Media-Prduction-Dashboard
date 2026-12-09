-- «راجع هنا قبل ما تقرر» for the financial manager (live check 2026-12-09 after #1302: clinic_reception_doctor_payout('detail') answered
-- 42501 «ليس لديك صلاحية هذه المساحة» for the FM while GM / super_admin were ok — the FM approves desk payouts but has no reception
-- «book» access, so the approval window could not show the doctor's balance and cases).
-- ONE read-only gate change: in clinic_finance.doctor_payout_before_review (the live layer that holds the access checks of
-- public.clinic_reception_doctor_payout), the 'detail' action now passes for clinic_finance.desk_approver() (financial_manager /
-- general_manager / super_admin / can_approve_doctor_payouts — the people who already approve these payouts) OR reception «book»
-- access as before. Every other action keeps its exact gate ('board', 'request', 'handover', 'receipt', 'approve', 'reject', …): a
-- desk approver without «book» is still refused on 'request' / 'board' / 'handover'. The provider must still belong to the workspace.
-- Exact anchor patch with a count check; the previous body is saved for the rollback.
-- Rollback: supabase/rollbacks/20261209500000_fm_desk_payout_detail.rollback.sql — live dry-run: tests/fm-desk-payout-detail-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.fm_desk_detail_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.desk_approver()') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'مكونات صرف الديسك مش موجودة'; end if;
end $$;

create table clinic_finance.fm_desk_detail_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.fm_desk_detail_saved_defs enable row level security;
revoke all on clinic_finance.fm_desk_detail_saved_defs from public, anon, authenticated;
insert into clinic_finance.fm_desk_detail_saved_defs(name, def)
  values ('doctor_payout_before_review', pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure));

do $$
declare
  d text := pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure);
  a text := E'  elsif p_action = ''detail'' then\n    perform clinic_reception.access(ws, ''book'');\n';
  b text := E'  elsif p_action = ''detail'' then\n    -- 20261209500000: desk approvers (FM / GM / super_admin) may READ the detail without reception «book» access\n'
            || E'    if not clinic_finance.desk_approver() then perform clinic_reception.access(ws, ''book''); end if;\n';
  n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في doctor_payout_before_review اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
notify pgrst, 'reload schema';

commit;

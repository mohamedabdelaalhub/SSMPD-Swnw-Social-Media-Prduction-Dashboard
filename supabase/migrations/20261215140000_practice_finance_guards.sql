-- «وضع التجربة» — finance-side leak guards (owner 2026-12-14 via main chat 9: «absolutely nothing from training may reach finance»).
-- Training = a NON-LIVE clinic_reception workspace (mode <> 'live'). Spec: docs/module-chats/ops/training-mode-finance-gaps.md (f1–f5b).
-- Reuses clinic_reception.ws_is_live(uuid) from 20261214280000_practice_leak_guards (#1453). Every change is an anchored in-place patch of
-- the LAST effective body on main (each anchor must be found exactly once, otherwise nothing is applied); old bodies are saved in
-- clinic_finance.practice_finance_guard_saved_defs. Live behaviour is unchanged: every guard is «not live → refuse / skip» and a live
-- call runs the same statements as before.
--   f1  public.clinic_reception_line_relief — term_request / term_decide / term_cancel / term_end (clinic_finance.doctor_fee_waiver_terms,
--       a real contract) refused for a non-live p_workspace: «شروط التنازل للمساحة الحقيقية بس» (body: 20261214170000 + 20261214220000).
--   f2  public.clinic_finance_patient_bank_command — 'propose' refused for a patient of a non-live workspace, 'approve' refused for an
--       account of a non-live workspace; clinic_reception.approval_pay_refund refused for a non-live p_workspace (20261213100000).
--   f2b clinic_reception.approval_case_start refused when the booking's workspace is not live (no approval case is created in training;
--       clinic_reception.rcm_ws_branch is NOT changed) (20261213100000).
--   f3  clinic_finance.instapay_ref_used counts reception payments of LIVE workspaces only — a training reference never blocks a real
--       InstaPay deposit (20261205470000).
--   f4  clinic_reception.pre_service_holds_convert returns {"skipped":"not_live"} at once for a non-live workspace; public.clinic_reception_holds
--       'take' (the only path that creates a hold) is refused in a non-live workspace (20261214180000; caller 20261214210000 untouched).
--   f5a public.clinic_reception_doctor_payout 'request' refused before any insert when payload.workspace_id is not live (the outer wrapper
--       of 20261214240000 — every inner layer runs as before for live).
--   f5b clinic_finance.own_case_retro_orders / own_case_retro_check_orders / own_case_retro_candidates scan orders of LIVE workspaces only
--       (20261210910000) — so a retro re-fee / referrer mark never touches a training order.
-- Nothing removed. Rollback: supabase/rollbacks/20261215140000_practice_finance_guards.rollback.sql
-- Live dry-run (rolled back): tests/practice-finance-guards-live-rollback.sql — PGlite: tests/practice-finance-guards-sql.cjs
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.practice_finance_guard_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.ws_is_live(uuid)') is null then raise exception 'طبّق 20261214280000 (practice_leak_guards) الأول'; end if;
  if to_regprocedure('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_patient_bank_command(text,jsonb)') is null
     or to_regprocedure('clinic_reception.approval_pay_refund(uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.approval_case_start(uuid,uuid,uuid,text)') is null
     or to_regprocedure('clinic_finance.instapay_ref_used(text)') is null
     or to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_holds(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.doctor_payout_before_business_date(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.uuid_or_null(text)') is null
     or to_regprocedure('clinic_finance.own_case_retro_orders(uuid,date)') is null
     or to_regprocedure('clinic_finance.own_case_retro_check_orders(uuid,date,uuid[])') is null
     or to_regprocedure('clinic_finance.own_case_retro_candidates(uuid,date)') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create table clinic_finance.practice_finance_guard_saved_defs(sig text primary key, def text not null, patched text);
alter table clinic_finance.practice_finance_guard_saved_defs enable row level security;
revoke all on clinic_finance.practice_finance_guard_saved_defs from public, anon, authenticated;

do $$
declare d text; n int; v_sig text; a text; b text; i int;
  p text[] := array[
    -- f1: contract waiver terms (a real contract) — live workspaces only
    'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)',
    $a$  -- ---------------------------------------------------------------- contract terms
  if p_action = 'term_request' then$a$,
    $b$  -- ---------------------------------------------------------------- contract terms
  if p_action in ('term_request', 'term_decide', 'term_cancel', 'term_end') and not clinic_reception.ws_is_live(p_workspace) then
    raise exception 'شروط التنازل للمساحة الحقيقية بس'; end if;
  if p_action = 'term_request' then$b$,
    -- f2: a patient's bank account — proposed for a live patient only
    'public.clinic_finance_patient_bank_command(text,jsonb)',
    $a$    if not found then raise exception 'المريض مش موجود'; end if;
    br := clinic_reception.rcm_ws_branch(pat.workspace_id);$a$,
    $b$    if not found then raise exception 'المريض مش موجود'; end if;
    if not clinic_reception.ws_is_live(pat.workspace_id) then raise exception 'حساب البنك لمريض المساحة الحقيقية بس'; end if;
    br := clinic_reception.rcm_ws_branch(pat.workspace_id);$b$,
    -- f2: … and approved for a live workspace only
    'public.clinic_finance_patient_bank_command(text,jsonb)',
    $a$  if p_action in ('approve', 'reject') then
    if a.status <> 'pending' then$a$,
    $b$  if p_action in ('approve', 'reject') then
    if p_action = 'approve' and not clinic_reception.ws_is_live(a.workspace_id) then raise exception 'حساب البنك لمريض المساحة الحقيقية بس'; end if;
    if a.status <> 'pending' then$b$,
    -- f2: the approval refund by bank
    'clinic_reception.approval_pay_refund(uuid,jsonb,uuid)',
    $a$begin
  select * into rf from clinic_reception.approval_case_refunds$a$,
    $b$begin
  if not clinic_reception.ws_is_live(p_workspace) then raise exception 'رد فرق الموافقة للمساحة الحقيقية بس'; end if;
  select * into rf from clinic_reception.approval_case_refunds$b$,
    -- f2b: no approval case in a non-live workspace
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)',
    $a$  if not found then raise exception 'الحجز مش موجود'; end if;
  if ap.payer_kind is distinct from 'contract'$a$,
    $b$  if not found then raise exception 'الحجز مش موجود'; end if;
  if not clinic_reception.ws_is_live(ap.workspace_id) then raise exception 'موافقة التأمين المستنية للمساحة الحقيقية بس'; end if;
  if ap.payer_kind is distinct from 'contract'$b$,
    -- f3: reception references of live workspaces only
    'clinic_finance.instapay_ref_used(text)',
    $a$exists (select 1 from clinic_reception.payments p
       where p.method in ('bank', 'instapay', 'wallet')$a$,
    $b$exists (select 1 from clinic_reception.payments p
       join clinic_reception.workspaces pw_ on pw_.id = p.workspace_id and pw_.mode = 'live'
       where p.method in ('bank', 'instapay', 'wallet')$b$,
    -- f4: holds never become a real receipt from a non-live workspace …
    'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)',
    $a$begin
  if p_actor is null or p_actor is distinct from public.my_admin_id() then$a$,
    $b$begin
  if not clinic_reception.ws_is_live(p_workspace) then return '{"skipped":"not_live"}'::jsonb; end if;
  if p_actor is null or p_actor is distinct from public.my_admin_id() then$b$,
    -- f4: … and are never taken there
    'public.clinic_reception_holds(uuid,text,jsonb,uuid)',
    $a$    if not v_can then perform clinic_reception.access(p_workspace, 'collect'); end if;
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;$a$,
    $b$    if not v_can then perform clinic_reception.access(p_workspace, 'collect'); end if;
    if not clinic_reception.ws_is_live(p_workspace) then raise exception 'فلوس قبل الخدمة للمساحة الحقيقية بس' using hint = 'not_live'; end if;
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;$b$,
    -- f5a: the desk payout request, before any layer inserts
    'public.clinic_reception_doctor_payout(text,jsonb,uuid)',
    $a$begin
  out := clinic_finance.doctor_payout_before_business_date(p_action, p_payload, p_token);$a$,
    $b$begin
  if p_action = 'request' and not clinic_reception.ws_is_live(clinic_finance.uuid_or_null(p_payload->>'workspace_id')) then
    raise exception 'صرف حساب الطبيب للمساحة الحقيقية بس'; end if;
  out := clinic_finance.doctor_payout_before_business_date(p_action, p_payload, p_token);$b$,
    -- f5b: the retro own-case rate scans live orders only
    'clinic_finance.own_case_retro_orders(uuid,date)',
    $a$    from clinic_reception.orders o join clinic_reception.doctor_agreements ag on ag.id = o.agreement_id
$a$,
    $b$    from clinic_reception.orders o join clinic_reception.doctor_agreements ag on ag.id = o.agreement_id
    join clinic_reception.workspaces pw_ on pw_.id = o.workspace_id and pw_.mode = 'live'
$b$,
    'clinic_finance.own_case_retro_check_orders(uuid,date,uuid[])',
    $a$      from clinic_reception.orders oo
$a$,
    $b$      from clinic_reception.orders oo
      join clinic_reception.workspaces pw_ on pw_.id = oo.workspace_id and pw_.mode = 'live'
$b$,
    'clinic_finance.own_case_retro_candidates(uuid,date)',
    $a$    from clinic_reception.orders oo
$a$,
    $b$    from clinic_reception.orders oo
    join clinic_reception.workspaces pw_ on pw_.id = oo.workspace_id and pw_.mode = 'live'
$b$];
begin
  i := 1;
  while i < array_length(p, 1) loop
    v_sig := p[i]; a := p[i + 1]; b := p[i + 2];
    d := pg_get_functiondef(v_sig::regprocedure);
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n <> 1 then raise exception '% : نقطة الربط موجودة % مرة', v_sig, n; end if;
    insert into clinic_finance.practice_finance_guard_saved_defs(sig, def) values (v_sig, d) on conflict (sig) do nothing;
    execute replace(d, a, b);
    i := i + 3;
  end loop;
  update clinic_finance.practice_finance_guard_saved_defs s set patched = pg_get_functiondef(s.sig::regprocedure);
end $$;

notify pgrst, 'reload schema';
commit;

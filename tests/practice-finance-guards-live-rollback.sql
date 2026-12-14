-- Live dry-run of 20261215140000_practice_finance_guards — ONE transaction ending in ROLLBACK (nothing kept, nothing sent, no money moved).
-- The body is applied, then checked against the REAL live functions. Fixture inside the transaction only: a throwaway TRIAL workspace
-- (owner = an active admin without a personal trial workspace, a super admin first), a provider / patient / booking / payment in it.
-- Every guarded call on the trial workspace must be refused / skipped with the new message; the same call on the live workspace must
-- still end on its ORIGINAL check (an error that is not the new one) — nothing is written for live: each call stops on a validation,
-- inside its own sub-block. Never session_replication_role; all ids are read before the calls. Output: table + «999».
begin;
set local statement_timeout = '120s';
create temp table pg_res(n serial, chk text, ok boolean, detail text) on commit drop;
-- >>> body >>>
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
-- <<< body <<<

do $post$
declare tw uuid; own uuid; ou uuid; live_ws uuid; pr uuid; pt uuid; ptl uuid; ap uuid; apl uuid; err text; r jsonb; b boolean; refk text; ct uuid;
  tok uuid := gen_random_uuid(); live_only text := 'للمساحة الحقيقية بس';
begin
  insert into pg_res(chk, ok, detail) values ('00 body applied (every anchor found once)', (select count(*) = 11 from clinic_finance.practice_finance_guard_saved_defs),
    (select count(*) || ' functions: ' || string_agg(sig, ', ' order by sig) from clinic_finance.practice_finance_guard_saved_defs));
  -- ids first (all reads before any call)
  select id into live_ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() order by created_at limit 1;
  select a.id, a.user_id into own, ou from public.admins a where a.active and a.user_id is not null
     and not exists (select 1 from clinic_reception.workspaces w where w.owner_id = a.id and w.mode = 'trial')
   order by (a.role = 'super_admin') desc, a.created_at limit 1;
  select p.id into ptl from clinic_reception.patients p where p.workspace_id = live_ws order by p.created_at limit 1;
  select a.id into apl from clinic_reception.appointments a where a.workspace_id = live_ws and not coalesce(a.payer_pending, false) order by a.created_at desc limit 1;
  select clinic_finance.instapay_ref_key(p.reference) into refk from clinic_reception.payments p where p.workspace_id = live_ws and p.method in ('bank', 'instapay', 'wallet')
     and nullif(btrim(p.reference), '') is not null order by p.created_at desc limit 1;
  select c.id into ct from clinic_finance.doctor_contracts c order by c.created_at desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', ou, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', ou::text, true);
  -- the throwaway trial workspace
  begin
    insert into clinic_reception.workspaces(name, owner_id, mode, branch_id) values ('تجربة حماية الحسابات — تتلغي', own, 'trial', public.default_branch_id()) returning id into tw;
    insert into clinic_reception.providers(workspace_id, name, department, branch, active)
      select tw, 'دكتور تجربة الحسابات', p.department, p.branch, true from clinic_reception.providers p where p.workspace_id = live_ws limit 1 returning id into pr;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (tw, 'ZZ-PF-1', 'مريض تجربة الحسابات', '', own) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      select tw, pt, pr, s.id, now() + interval '2 days', now() + interval '2 days 20 minutes', 'booked', own from clinic_reception.services s where s.workspace_id = live_ws limit 1
      returning id into ap;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('01 throwaway trial workspace + patient + booking', tw is not null and pt is not null and ap is not null, coalesce(err, 'admin ' || coalesce(own::text, 'none')));

  -- f1
  err := null; begin perform public.clinic_reception_line_relief(tw, 'term_request', '{}'::jsonb, tok); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('02 f1 trial term_request refused', err like '%شروط التنازل للمساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_reception_line_relief(tw, 'term_end', jsonb_build_object('id', gen_random_uuid()), null); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('03 f1 trial term_end refused', err like '%شروط التنازل للمساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_reception_line_relief(live_ws, 'term_request', '{}'::jsonb, null); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('04 f1 live term_request: original check', err not like '%' || live_only || '%'
    and (err like '%مفتاح الطلب مطلوب%' or err like '%التنازل الدائم بتطلبه الحسابات%'), coalesce(left(err, 200), 'no error'));
  -- f2
  err := null; begin perform public.clinic_finance_patient_bank_command('propose', jsonb_build_object('patient_id', pt)); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('05 f2 trial bank account propose refused', err like '%حساب البنك لمريض المساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_finance_patient_bank_command('propose', jsonb_build_object('patient_id', ptl)); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('06 f2 live bank account propose: original check', ptl is null or err not like '%' || live_only || '%'
    and (err like '%اكتب اسم صاحب الحساب%' or err like '%الفرع ده مش من فروعك%'), coalesce(left(err, 200), 'no error'));
  err := null; begin perform clinic_reception.approval_pay_refund(tw, '{}'::jsonb, own); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('07 f2 trial bank refund refused', err like '%رد فرق الموافقة للمساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform clinic_reception.approval_pay_refund(live_ws, jsonb_build_object('refund_id', gen_random_uuid()), own); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('08 f2 live bank refund: original check', err like '%طلب الرد مش موجود%', coalesce(left(err, 200), 'no error'));
  -- f2b
  err := null; begin perform clinic_reception.approval_case_start(ap, null, own, 'dry_run'); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('09 f2b trial approval case refused', err like '%موافقة التأمين المستنية للمساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform clinic_reception.approval_case_start(apl, null, own, 'dry_run'); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('10 f2b live booking: original check', apl is null or err like '%الحجز ده مش «تأمين — الموافقة مستنية»%', coalesce(left(err, 200), 'no live booking'));
  -- f3
  err := null; b := null;
  begin
    insert into clinic_reception.payments(workspace_id, patient_id, method, amount, reference, created_by) values (tw, pt, 'instapay', 1, 'ZZPF-' || left(tok::text, 13), own);
    b := clinic_finance.instapay_ref_used(clinic_finance.instapay_ref_key('ZZPF-' || left(tok::text, 13)));
  exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('11 f3 a trial InstaPay reference blocks nothing', b is false, coalesce(err, b::text));
  insert into pg_res(chk, ok, detail) values ('12 f3 a live reference still counts', refk is null or clinic_finance.instapay_ref_used(refk), coalesce(refk, 'no live reference (n/a)'));
  -- f4
  err := null; r := null; begin r := clinic_reception.pre_service_holds_convert(tw, gen_random_uuid(), own); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('13 f4 trial holds convert skipped', r = '{"skipped":"not_live"}'::jsonb, coalesce(left(err, 200), r::text));
  err := null; begin perform clinic_reception.pre_service_holds_convert(live_ws, gen_random_uuid(), gen_random_uuid()); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('14 f4 live holds convert: original check', err like '%التحويل لإيصال بيتعمل باسم اللي معاه الفلوس بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_reception_holds(tw, 'take', jsonb_build_object('patient_id', pt, 'amount', 1), tok); exception when others then err := sqlerrm; end;
  -- refused either by this guard or by an earlier existing one (live 2026-12-14: «استخدم مساحة الحجز المتصلة بملفات المرضى») — any refusal is right
  insert into pg_res(chk, ok, detail) values ('15 f4 trial hold take refused', err is not null
    and (err like '%فلوس قبل الخدمة للمساحة الحقيقية بس%' or err like '%استخدم مساحة الحجز المتصلة بملفات المرضى%'), coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_reception_holds(live_ws, 'take', '{}'::jsonb, null); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('16 f4 live hold take: original check', err not like '%' || live_only || '%', coalesce(left(err, 200), 'no error'));
  -- f5a
  err := null; begin perform public.clinic_reception_doctor_payout('request', jsonb_build_object('workspace_id', tw, 'provider_id', pr), tok); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('17 f5a trial desk payout request refused', err like '%صرف حساب الطبيب للمساحة الحقيقية بس%', coalesce(left(err, 200), 'no error'));
  err := null; begin perform public.clinic_reception_doctor_payout('request', jsonb_build_object('workspace_id', live_ws), null); exception when others then err := sqlerrm; end;
  insert into pg_res(chk, ok, detail) values ('18 f5a live desk payout request: original check', err not like '%' || live_only || '%', coalesce(left(err, 200), 'no error'));
  -- f5b
  insert into pg_res(chk, ok, detail) values ('19 f5b retro scans join live workspaces (definitions)',
    (select bool_and(position('pw_.mode = ''live''' in pg_get_functiondef(s::regprocedure)) > 0) from unnest(array['clinic_finance.own_case_retro_orders(uuid,date)',
      'clinic_finance.own_case_retro_check_orders(uuid,date,uuid[])', 'clinic_finance.own_case_retro_candidates(uuid,date)']) s), 'checked');
  err := null;
  begin
    perform count(*) from clinic_finance.own_case_retro_orders(coalesce(ct, gen_random_uuid()), date_trunc('month', current_date)::date);
    perform clinic_finance.own_case_retro_candidates(coalesce(ct, gen_random_uuid()), date_trunc('month', current_date)::date);
  exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('20 f5b retro scans still run', err is null, coalesce(err, 'ok'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into pg_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 21, count(*) filter (where ok) || '/' || count(*) from pg_res;
select n, chk, ok, detail from pg_res order by n;
rollback;

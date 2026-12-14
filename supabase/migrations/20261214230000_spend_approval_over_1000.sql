-- «اعتماد صرف» above 1,000 EGP (owner 2026-12-14, relayed by Finance chat 4): a shift expense / large spend OVER 1000 needs a spend
-- approval BEFORE the money leaves the drawer, through the existing request → review chain (maker ≠ checker). At or below 1000 nothing
-- changes. Context: the cashier drawer's per-spend limit is now 2000 and the main / intermediate registers have no per-spend limit, so the
-- approval is the control above 1000.
-- Cash-out paths from a shift (audit 2026-12-14):
--   ALREADY gated by a request + a second person's review (untouched): drawer requests (clinic_finance_drawer_request: advance / incentive /
--     supplier), the intermediate-register payouts (doctor payout_review, general expenses, month-end settle_request — 20261206620000 /
--     20261206640000), business requests (clinic_finance_business_command review), supplier payments (supplier review), doctor payouts
--     (payout_review / desk approve), cash vouchers (review), the reception request kinds expense / doctor_payout / supplier_payout
--     (finance review, 20261129240000), recurring expenses, float refills, refunds.
--   DIRECT (no approval before the money moves) — gated here:
--     * public.clinic_finance_shift_expense('spend') on every register (collection drawers, the intermediate register of 20261213930000,
--       a main register): amount > threshold → the request is saved PENDING (nothing posted, nothing leaves the drawer). It is approved or
--       rejected by ANOTHER person with clinic_finance.allowed('review') (FM / GM / super admin) — never the requester or the shift's
--       cashier. On approval the SAME posting as a direct spend is made at once on the cashier's shift (source 'shift_expense',
--       Dr the item's account / Cr the register cash, same description), after re-checking the register's limits and the shift's
--       proven cash; its post-review is marked ok (the approver saw the receipt). The requester can cancel a pending one.
--     * public.clinic_finance_drawer_float('spend') (the envelope float, per-spend max set by the super admin, 300 live): above the
--       threshold it is refused («العهدة للمصاريف الصغيرة بس») — a bigger spend goes through «مصروفات الوردية» / the accounts.
--   NOT gated (open question for the owner, other in-flight area): the urgent pharmacy purchase from the drawer in the execute window
--     (20261202130000) — it posts at once and only flags > 500 for review because «the patient is in front of us».
-- The threshold is ONE owner-editable setting: clinic_finance.spend_approval_settings (default 1000), changed by the super admin only
-- (public.clinic_finance_spend_approval 'set_threshold'), audited.
-- Reviewers see the pending spend where they already see requests: it is a pending clinic_finance.requests row, so it counts in
-- «اعتمادات مستنياك» (clinic_finance_overview) and lists in «الطلبات» and «طلبات مستنية موافقتك» (public.clinic_review_inbox, wrapped here
-- to tag it with the register / cashier / item / receipt). Every existing «اعتماد / رفض» button keeps calling the existing
-- public.clinic_finance_review_request — wrapped here so a pending shift spend is decided by the spend-approval path (correct posting)
-- and every other request goes to the unchanged body. A BEFORE UPDATE trigger refuses any other status change of a pending shift spend.
-- A pending spend also blocks closing the shift (the existing «راجع طلبات الوردية المعلقة قبل الإغلاق»): approve, reject or cancel first.
-- In-place anchored patches (each anchor exactly once, old bodies saved in clinic_finance.spend_approval_saved_defs):
--   public.clinic_finance_shift_expense(text,jsonb) and public.clinic_finance_drawer_float(text,jsonb,uuid).
-- Rename-wraps (ACL kept as is, so the rollback moves them back exactly): public.clinic_finance_review_request(uuid,boolean,text) →
--   clinic_finance.review_request_before_spend_approval; public.clinic_review_inbox() → clinic_finance.review_inbox_before_spend_approval.
-- Nothing removed. Rollback: supabase/rollbacks/20261214230000_spend_approval_over_1000.rollback.sql
-- Live dry-run (ROLLBACK): tests/spend-approval-over-1000-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regclass('clinic_finance.open_expense_saved_defs') is null
     or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('public.clinic_finance_review_request(uuid,boolean,text)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_finance_drawer_float(text,jsonb,uuid)') is null then
    raise exception 'طبّق مصروفات الوردية والخزينة الوسيطة المفتوحة (20261213930000) وعهدة الدرج وصندوق المراجعة الأول'; end if;
  if to_regclass('clinic_finance.spend_approval_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.clinic_finance_review_request(uuid,boolean,text)') is not null
     or to_regprocedure('clinic_finance.review_request_before_spend_approval(uuid,boolean,text)') is not null
     or to_regprocedure('clinic_finance.clinic_review_inbox()') is not null
     or to_regprocedure('clinic_finance.review_inbox_before_spend_approval()') is not null then
    raise exception 'اسم الدالة المحفوظة مستخدم قبل كده — راجع قبل التطبيق'; end if;
end $$;

create table clinic_finance.spend_approval_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.spend_approval_saved_defs enable row level security;
revoke all on clinic_finance.spend_approval_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the one owner-editable setting
create table clinic_finance.spend_approval_settings(
  id boolean primary key default true check (id),
  threshold numeric(14,2) not null default 1000 check (threshold > 0 and threshold <= 1000000),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
insert into clinic_finance.spend_approval_settings(id) values (true);
alter table clinic_finance.spend_approval_settings enable row level security;
revoke all on clinic_finance.spend_approval_settings from public, anon, authenticated;

create function clinic_finance.spend_approval_threshold() returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce((select threshold from clinic_finance.spend_approval_settings where id), 1000)
$$;
create function clinic_finance.shift_expense_pending(p_shift uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(sum(amount), 0) from clinic_finance.requests where shift_id = p_shift and payload->>'source' = 'shift_allowance' and status = 'pending'
$$;
revoke all on function clinic_finance.spend_approval_threshold(), clinic_finance.shift_expense_pending(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ in-place anchored patches
do $$
declare d text; p text; i int; n int;
  se text[][] := array[
    array[$a$why text; f date; t date;$a$,
          $b$why text; f date; t date; thr numeric := clinic_finance.spend_approval_threshold();$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),$a$,
          $b$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),
      'approval_threshold', thr, 'pending_total', clinic_finance.shift_expense_pending(sh.id),$b$],
    array[$a$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review) order by q.created_at desc)$a$,
          $b$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review, 'status', q.status, 'decision_note', q.review_note) order by q.created_at desc)$b$],
    array[$a$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true); end if;$a$,
          $b$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true, 'pending', r.status = 'pending'); end if;$b$],
    array[$a$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id);$a$,
          $b$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$cash := clinic_finance.shift_cash(sh.id);$a$,
          $b$cash := clinic_finance.shift_cash(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), 'approved', now(), 'اعتماد تلقائي — في حدود مصروفات الوردية', 'pending')
      returning id into v;
    perform clinic_finance.post('shift_expense', v,$a$,
          $b$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), case when amt > thr then 'pending' else 'approved' end,
        case when amt > thr then null else now() end, case when amt > thr then null else 'اعتماد تلقائي — في حدود مصروفات الوردية' end,
        case when amt > thr then null else 'pending' end)
      returning id into v;
    if amt > thr then   -- 20261214230000: above the threshold → «اعتماد صرف» first; nothing leaves the drawer until another person approves
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_request', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'shift', sh.id, 'threshold', thr));
      return jsonb_build_object('id', v, 'amount', amt, 'pending', true, 'threshold', thr);
    end if;
    perform clinic_finance.post('shift_expense', v,$b$],
    array[$a$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'),$a$,
          $b$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'), 'approval_threshold', thr, 'can_set_threshold', coalesce(public.is_super(), false),$b$],
    array[$a$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me)$a$,
          $b$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me, 'status', q.status, 'decision_note', q.review_note)$b$],
    array[$a$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;$a$,
          $b$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;
    if r.status <> 'approved' then raise exception 'المصروف ده لسه مستني اعتماد الصرف أو اترفض — مفيش مراجعة بعد الصرف عليه'; end if;$b$]];
  fl text[][] := array[
    array[$a$if amt > f.per_spend_max then raise exception$a$,
          $b$if amt > clinic_finance.spend_approval_threshold() then raise exception 'أكتر من % جنيه محتاج اعتماد صرف — العهدة للمصاريف الصغيرة بس؛ اطلبه من «مصروفات الوردية» أو من الحسابات', clinic_finance.spend_approval_threshold() using hint = 'over_approval'; end if;
    if amt > f.per_spend_max then raise exception$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(s.id))$a$,
          $b$'spent', clinic_finance.shift_expense_spent(s.id), 'approval_threshold', clinic_finance.spend_approval_threshold())$b$]];
begin
  d := pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure);
  insert into clinic_finance.spend_approval_saved_defs values ('public.clinic_finance_shift_expense(text,jsonb)', d);
  p := d;
  for i in 1 .. array_length(se, 1) loop
    n := (length(p) - length(replace(p, se[i][1], ''))) / length(se[i][1]);
    if n <> 1 then raise exception 'clinic_finance_shift_expense anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, se[i][1], se[i][2]);
  end loop;
  execute p;

  d := pg_get_functiondef('public.clinic_finance_drawer_float(text,jsonb,uuid)'::regprocedure);
  insert into clinic_finance.spend_approval_saved_defs values ('public.clinic_finance_drawer_float(text,jsonb,uuid)', d);
  p := d;
  for i in 1 .. array_length(fl, 1) loop
    n := (length(p) - length(replace(p, fl[i][1], ''))) / length(fl[i][1]);
    if n <> 1 then raise exception 'clinic_finance_drawer_float anchor % found % times (expected 1, md5 %)', i, n, md5(d); end if;
    p := replace(p, fl[i][1], fl[i][2]);
  end loop;
  execute p;
end $$;

-- ------------------------------------------------------------------------------------------------ approve / reject / cancel / setting
create function public.clinic_finance_spend_approval(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q clinic_finance.requests%rowtype; sh record; thr numeric; note text; ok boolean;
  cash numeric; left_ numeric; e uuid;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  thr := clinic_finance.spend_approval_threshold();
  if p_action = 'settings' then
    return jsonb_build_object('threshold', thr, 'can_edit', coalesce(public.is_super(), false));
  elsif p_action = 'set_threshold' then
    if not coalesce(public.is_super(), false) then raise exception 'تعديل حد اعتماد الصرف للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
    thr := round(coalesce(nullif(p->>'threshold', '')::numeric, 0), 2);
    if thr <= 0 or thr > 1000000 then raise exception 'اكتب حد اعتماد الصرف بالجنيه (أكبر من صفر)'; end if;
    update clinic_finance.spend_approval_settings set threshold = thr, updated_by = me, updated_at = now() where id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_threshold', null, jsonb_build_object('threshold', thr));
    return jsonb_build_object('ok', true, 'threshold', thr);
  elsif p_action not in ('approve', 'reject', 'cancel') then
    raise exception 'إجراء غير معروف';
  end if;

  perform clinic_finance.lock_day();
  select * into q from clinic_finance.requests where id = nullif(p->>'id', '')::uuid and payload->>'source' = 'shift_allowance' for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  note := nullif(btrim(coalesce(p->>'note', '')), '');

  if p_action = 'cancel' then
    if q.created_by <> me then raise exception 'إلغاء طلب الصرف لصاحبه بس' using errcode = '42501'; end if;
    if q.status <> 'pending' then raise exception 'الطلب ده اتاخد فيه قرار خلاص'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'rejected', reviewed_by = me, reviewed_at = now(),
      review_note = left('ألغاه صاحب الطلب' || coalesce(' — ' || note, ''), 1000) where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_cancel', q.id, jsonb_build_object('amount', q.amount));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'cancelled');
  end if;

  if not coalesce(clinic_finance.allowed('review'), false) then raise exception 'اعتماد الصرف للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
  ok := p_action = 'approve';
  if q.status <> 'pending' then
    if q.reviewed_by = me and q.status = (case when ok then 'approved' else 'rejected' end) then
      return jsonb_build_object('ok', true, 'id', q.id, 'status', q.status, 'duplicate', true); end if;
    raise exception 'سبق اتخاذ قرار في الطلب';
  end if;
  if q.created_by = me or exists (select 1 from clinic_finance.shifts s where s.id = q.shift_id and s.cashier_id = me) then
    raise exception 'مينفعش تعتمد أو ترفض صرف طلبته بنفسك — لازم حد تاني' using errcode = '42501'; end if;

  if not ok then
    if note is null or length(note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = left(note, 1000) where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_reject', q.id, jsonb_build_object('amount', q.amount, 'note', note));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'rejected');
  end if;

  -- approve: the same rules as a direct spend at this moment, then the same posting on the cashier's shift
  select s.id, s.status, x.shift_expense_allowance a, x.shift_expense_max m into sh
    from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = q.shift_id for update of s;
  if not found or sh.status <> 'open' then raise exception 'الوردية اتقفلت — المصروف ده محتاج طلب جديد'; end if;
  if clinic_finance.intermediate_register_of(sh.id) is null then
    if sh.a <= 0 or sh.m <= 0 then raise exception 'مصروفات الوردية مش مفعّلة للخزنة دي'; end if;
    if q.amount > sh.m then raise exception 'المبلغ أكبر من حد المصروف الواحد للخزنة دي (% جنيه)', sh.m using hint = 'over_max'; end if;
    left_ := sh.a - clinic_finance.shift_expense_spent(sh.id);
    if q.amount > left_ then raise exception 'المبلغ أكبر من الباقي من مصروفات الوردية (% جنيه)', greatest(left_, 0) using hint = 'over_allowance'; end if;
  end if;
  cash := clinic_finance.shift_cash(sh.id);
  if q.amount > cash then raise exception 'النقدية اللي في الوردية (% جنيه) أقل من المبلغ', cash using hint = 'over_cash'; end if;
  perform set_config('clinic_finance.spend_decision', q.id::text, true);
  update clinic_finance.requests set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(coalesce(note, 'اعتماد صرف'), 1000),
    post_review = 'ok', post_reviewed_by = me, post_reviewed_at = now(), post_review_note = 'اتراجع بالإيصال قبل الصرف (اعتماد صرف)' where id = q.id;
  perform set_config('clinic_finance.spend_decision', '', true);
  e := clinic_finance.post('shift_expense', q.id, 'مصروفات الوردية — ' || (q.payload->>'item_label'), q.shift_id, q.payload->>'account', '1111', q.amount);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'shift_expense', q.id, jsonb_build_object('amount', q.amount, 'item', q.payload->>'item', 'shift', q.shift_id));
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_approve', q.id, jsonb_build_object('amount', q.amount, 'requested_by', q.created_by, 'note', note));
  return jsonb_build_object('ok', true, 'id', q.id, 'status', 'approved', 'amount', q.amount, 'entry_id', e);
end $$;
revoke all on function public.clinic_finance_spend_approval(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_spend_approval(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ only that path decides a pending shift spend
create function clinic_finance.spend_approval_guard() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if coalesce(current_setting('clinic_finance.spend_decision', true), '') is distinct from old.id::text then
    raise exception 'ده طلب اعتماد صرف لمصروف وردية — القرار من «اعتماد الصرف» بس' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function clinic_finance.spend_approval_guard() from public, anon, authenticated;
create trigger zz_spend_approval_guard before update of status on clinic_finance.requests for each row
  when (old.status = 'pending' and new.status is distinct from old.status and old.payload->>'source' = 'shift_allowance')
  execute function clinic_finance.spend_approval_guard();

-- ------------------------------------------------------------------------------------------------ the existing review buttons
alter function public.clinic_finance_review_request(uuid, boolean, text) set schema clinic_finance;
alter function clinic_finance.clinic_finance_review_request(uuid, boolean, text) rename to review_request_before_spend_approval;
create function public.clinic_finance_review_request(p_id uuid, p_approve boolean, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_approve is not null and exists (select 1 from clinic_finance.requests where id = p_id and status = 'pending' and payload->>'source' = 'shift_allowance') then
    perform public.clinic_finance_spend_approval(case when p_approve then 'approve' else 'reject' end, jsonb_build_object('id', p_id, 'note', p_note));
    return p_id;
  end if;
  return clinic_finance.review_request_before_spend_approval(p_id, p_approve, p_note);
end $$;
revoke all on function public.clinic_finance_review_request(uuid, boolean, text) from public, anon;
grant execute on function public.clinic_finance_review_request(uuid, boolean, text) to authenticated;

-- ------------------------------------------------------------------------------------------------ reviewers' inbox: tag the pending spend
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_spend_approval;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := coalesce(clinic_finance.review_inbox_before_spend_approval(), '{}'::jsonb); sp jsonb;
begin
  if jsonb_typeof(r->'requests') is distinct from 'array' or not coalesce(clinic_finance.allowed('review'), false) then return r; end if;
  select coalesce(jsonb_object_agg(q.id::text, jsonb_build_object('spend_approval', true, 'register', x.name, 'cashier', ad.name,
           'item', q.payload->>'item_label', 'vendor', nullif(q.payload->>'vendor', ''), 'receipt', q.evidence, 'shift_id', q.shift_id,
           'threshold', clinic_finance.spend_approval_threshold())), '{}'::jsonb)
    into sp
    from clinic_finance.requests q join clinic_finance.shifts s on s.id = q.shift_id join clinic_finance.registers x on x.id = s.register_id
    left join public.admins ad on ad.id = s.cashier_id
   where q.status = 'pending' and q.payload->>'source' = 'shift_allowance';
  if sp = '{}'::jsonb then return r; end if;
  return jsonb_set(r, '{requests}', (select coalesce(jsonb_agg(case when e->>'source' = 'fin_request' and sp ? (e->>'id') then e || (sp->(e->>'id')) else e end order by o), '[]'::jsonb)
    from jsonb_array_elements(r->'requests') with ordinality t(e, o)));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
commit;

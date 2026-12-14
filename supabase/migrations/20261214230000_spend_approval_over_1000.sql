-- «اعتماد صرف» (owner 2026-12-14, relayed by Finance chat 4 / main):
--   * a CASHIER spend (reception / collection / intermediate drawer, the drawer float, the urgent pharmacy purchase paid from the drawer)
--     OVER 1000 EGP needs a spend approval BEFORE the money leaves, through the request → review chain (maker ≠ checker). At or below
--     1000 nothing changes. The 1000 is ONE setting (clinic_finance.spend_approval_settings), changed by the super admin only.
--   * owner: «ايه علاقة السوبر أدمن بحد ال ١٠٠٠ والمدير المالي مالوش حد لكن لابد ليه من اعتماد اي صرف يطلع من عنده» — a spend from the
--     MAIN treasury, or made by a financial manager / accountant, has NO amount limit but EVERY such spend needs another person's approval,
--     at ANY amount: for them the effective threshold is 0 (clinic_finance.spend_threshold_for).
-- Direct spends gated here (everything else that moves money out already needs a second person — see the PR's gate table):
--   1. public.clinic_finance_shift_expense('spend') on any register: amount > spend_threshold_for(shift) → the request is saved PENDING, nothing
--      posted. A main register (or a main shift) has no per-spend max / shift allowance (like the intermediate register), only the approval.
--   2. public.clinic_finance_drawer_float('spend'): amount > spend_threshold_for(shift) → a PENDING request (payload.source 'float_spend');
--      the float's per-spend max does not refuse it any more (owner: «ما يترفضش»); the float balance still has to cover it.
--   3. public.clinic_reception_pharmacy_buy paid_from 'drawer': total > spend_threshold_for(shift) → the purchase and the stock are recorded
--      (the patient is served) but the drawer posting WAITS: status needs_approval, entry_id null («اعتماد صرف — الفلوس لسه في الدرج»).
--      public.clinic_reception_pharmacy_review then needs the finance review right for it (not a stock manager), maker ≠ checker:
--      approve → the SAME drawer posting (Dr 1131 / Cr the drawer cash, source pharmacy_purchase, same description) on the buyer's shift
--      (still open, cash re-checked); reject → nothing leaves the drawer and the purchase is owed to «صيدليات خارجية» (Dr 1131 / Cr 2111 +
--      supplier event, exactly the existing «الخزنة الرئيسية» path), paid later through the supplier payment and its own approval.
-- Approval of 1 / 2: public.clinic_finance_spend_approval('approve' / 'reject' / 'cancel'): another person with clinic_finance.allowed('review')
--   (FM / GM / super admin), never the requester or the shift's cashier; approve re-checks the limits, an open shift and the proven cash (float:
--   its balance) and makes the SAME posting as a direct spend (shift_expense: Dr item / Cr register cash on the cashier's shift; float_spend:
--   a float_moves 'spend' row + Dr item / Cr the float account); its post-review is marked ok. The requester can cancel a pending one.
--   The existing public.clinic_finance_review_request is rename-wrapped so every «اعتماد / رفض / راجع» button already on the screens routes a
--   pending spend here; any other request goes to the unchanged body. A trigger refuses any other status change of a pending spend.
--   public.clinic_review_inbox is rename-wrapped to tag the pending spends (register / cashier / item / receipt) and the money-pending
--   pharmacy purchases. A pending spend on a shift blocks closing it (the existing «راجع طلبات الوردية المعلقة قبل الإغلاق»).
-- In-place anchored patches (each anchor exactly once, md5 in the error, old bodies in clinic_finance.spend_approval_saved_defs):
--   public.clinic_finance_shift_expense(text,jsonb) · public.clinic_finance_drawer_float(text,jsonb,uuid) ·
--   public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid) · public.clinic_reception_pharmacy_review(uuid,text,jsonb).
-- Rename-wraps (ACL kept, so the rollback moves them back exactly): public.clinic_finance_review_request(uuid,boolean,text) →
--   clinic_finance.review_request_before_spend_approval; public.clinic_review_inbox() → clinic_finance.review_inbox_before_spend_approval.
-- Nothing removed. Rollback: supabase/rollbacks/20261214230000_spend_approval_over_1000.rollback.sql
-- Live dry-run (ROLLBACK): tests/spend-approval-over-1000-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_shift_expense(text,jsonb)') is null or to_regclass('clinic_finance.open_expense_saved_defs') is null
     or to_regprocedure('clinic_finance.intermediate_register_of(uuid)') is null or to_regprocedure('clinic_finance.allowed(text)') is null
     or to_regprocedure('public.clinic_finance_review_request(uuid,boolean,text)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_finance_drawer_float(text,jsonb,uuid)') is null or to_regclass('clinic_finance.float_moves') is null
     or to_regprocedure('public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_pharmacy_review(uuid,text,jsonb)') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'طبّق مصروفات الوردية والخزينة الوسيطة المفتوحة (20261213930000) وعهدة الدرج ومشتريات الصيدليات وصندوق المراجعة الأول'; end if;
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

-- ------------------------------------------------------------------------------------------------ the one setting + who it applies to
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
-- a main-treasury shift, or a spend made by a financial manager / accountant → 0 (every spend needs another person); a cashier → the setting
create function clinic_finance.spend_threshold_for(p_shift uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select case when coalesce(public.has_role('financial_manager'), false) or coalesce(public.has_role('accountant'), false)
                or exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                            where s.id = p_shift and (r.treasury_kind = 'main' or s.is_main))
              then 0::numeric else clinic_finance.spend_approval_threshold() end
$$;
-- no per-spend max / shift allowance: the intermediate register (20261213930000) and now the main treasury
create function clinic_finance.spend_open_limits(p_shift uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select clinic_finance.intermediate_register_of(p_shift) is not null
      or exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                  where s.id = p_shift and (r.treasury_kind = 'main' or s.is_main))
$$;
create function clinic_finance.shift_expense_pending(p_shift uuid) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(sum(amount), 0) from clinic_finance.requests where shift_id = p_shift and payload->>'source' = 'shift_allowance' and status = 'pending'
$$;
revoke all on function clinic_finance.spend_approval_threshold(), clinic_finance.spend_threshold_for(uuid), clinic_finance.spend_open_limits(uuid),
  clinic_finance.shift_expense_pending(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ in-place anchored patches
do $$
declare d text; p text; i int; n int; k int; sigs text[] := array['public.clinic_finance_shift_expense(text,jsonb)',
    'public.clinic_finance_drawer_float(text,jsonb,uuid)', 'public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)',
    'public.clinic_reception_pharmacy_review(uuid,text,jsonb)'];
  pairs text[][]; se text[][]; fl text[][]; pb text[][]; pr text[][];
begin
  se := array[
    array[$a$why text; f date; t date;$a$,
          $b$why text; f date; t date; thr numeric := clinic_finance.spend_approval_threshold();$b$],
    array[$a$'open_limits', clinic_finance.intermediate_register_of(sh.id) is not null,$a$,
          $b$'open_limits', clinic_finance.spend_open_limits(sh.id),$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),$a$,
          $b$'spent', clinic_finance.shift_expense_spent(sh.id), 'cash', clinic_finance.shift_cash(sh.id), 'items', clinic_finance.shift_expense_items(),
      'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'pending_total', clinic_finance.shift_expense_pending(sh.id),$b$],
    array[$a$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review) order by q.created_at desc)$a$,
          $b$'reason', q.reason, 'vendor', q.payload->>'vendor', 'post_review', q.post_review, 'status', q.status, 'decision_note', q.review_note) order by q.created_at desc)$b$],
    array[$a$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true); end if;$a$,
          $b$if found then return jsonb_build_object('id', r.id, 'amount', r.amount, 'duplicate', true, 'pending', r.status = 'pending'); end if;$b$],
    array[$a$if clinic_finance.intermediate_register_of(sh.id) is null and (sh.a <= 0 or sh.m <= 0) then$a$,
          $b$if not clinic_finance.spend_open_limits(sh.id) and (sh.a <= 0 or sh.m <= 0) then$b$],
    array[$a$if it is null then raise exception 'اختار البند'; end if;$a$,
          $b$if it is null then raise exception 'اختار البند'; end if;
    thr := clinic_finance.spend_threshold_for(sh.id);   -- 20261214230000: cashier → the setting; main treasury / FM / accountant → 0$b$],
    array[$a$if amt > sh.m and clinic_finance.intermediate_register_of(sh.id) is null then$a$,
          $b$if amt > sh.m and not clinic_finance.spend_open_limits(sh.id) then$b$],
    array[$a$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id);$a$,
          $b$left_ := sh.a - clinic_finance.shift_expense_spent(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$if amt > left_ and clinic_finance.intermediate_register_of(sh.id) is null then$a$,
          $b$if amt > left_ and not clinic_finance.spend_open_limits(sh.id) then$b$],
    array[$a$cash := clinic_finance.shift_cash(sh.id);$a$,
          $b$cash := clinic_finance.shift_cash(sh.id) - clinic_finance.shift_expense_pending(sh.id);$b$],
    array[$a$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), 'approved', now(), 'اعتماد تلقائي — في حدود مصروفات الوردية', 'pending')
      returning id into v;
    perform clinic_finance.post('shift_expense', v,$a$,
          $b$me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()), case when amt > thr then 'pending' else 'approved' end,
        case when amt > thr then null else now() end, case when amt > thr then null else 'اعتماد تلقائي — في حدود مصروفات الوردية' end,
        case when amt > thr then null else 'pending' end)
      returning id into v;
    if amt > thr then   -- 20261214230000: «اعتماد صرف» first; nothing leaves the drawer until another person approves
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_request', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'shift', sh.id, 'threshold', thr));
      return jsonb_build_object('id', v, 'amount', amt, 'pending', true, 'threshold', thr);
    end if;
    perform clinic_finance.post('shift_expense', v,$b$],
    array[$a$'left', case when clinic_finance.intermediate_register_of(sh.id) is null then left_ - amt end$a$,
          $b$'left', case when not clinic_finance.spend_open_limits(sh.id) then left_ - amt end$b$],
    array[$a$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'),$a$,
          $b$return jsonb_build_object('from', f, 'to', t, 'can_review', clinic_finance.allowed('review'), 'approval_threshold', thr, 'can_set_threshold', coalesce(public.is_super(), false),$b$],
    array[$a$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me)$a$,
          $b$'reviewed_by', rv.name, 'review_note', q.post_review_note, 'own', q.created_by = me, 'status', q.status, 'decision_note', q.review_note)$b$],
    array[$a$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;$a$,
          $b$if r.created_by = me then raise exception 'مينفعش تراجع مصروف صرفته بنفسك'; end if;
    if r.status <> 'approved' then raise exception 'المصروف ده لسه مستني اعتماد الصرف أو اترفض — مفيش مراجعة بعد الصرف عليه'; end if;$b$]];
  fl := array[
    array[$a$if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;$a$,
          $b$if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;
    select q.id into v from clinic_finance.requests q where q.created_by = me and q.token = p_token and q.payload->>'source' = 'float_spend';
    if v is not null then return jsonb_build_object('id', v, 'duplicate', true, 'pending', true); end if;$b$],
    array[$a$if amt > f.per_spend_max then raise exception$a$,
          $b$if amt > f.per_spend_max and amt <= clinic_finance.spend_threshold_for(sh) then raise exception$b$],
    array[$a$insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)$a$,
          $b$if amt > clinic_finance.spend_threshold_for(sh) then   -- 20261214230000: «اعتماد صرف» first, the float is not touched until approval
      insert into clinic_finance.requests(kind, shift_id, amount, reason, evidence, payload, created_by, token, status)
        values ('expense', sh, amt, left((it->>'label') || ' — ' || why, 1000), left(coalesce(ev, 'no-receipt'), 200),
          jsonb_build_object('source', 'float_spend', 'float_id', f.id, 'item', it->>'key', 'item_label', it->>'label', 'account', it->>'account',
            'why', left(why, 500), 'receipt_path', ev), me, p_token, 'pending')
        returning id into v;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_request', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'float', f.id, 'shift', sh));
      return jsonb_build_object('id', v, 'amount', amt, 'pending', true, 'threshold', clinic_finance.spend_threshold_for(sh));
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)$b$],
    array[$a$'spent', clinic_finance.shift_expense_spent(s.id))$a$,
          $b$'spent', clinic_finance.shift_expense_spent(s.id), 'approval_threshold', clinic_finance.spend_threshold_for(s.id))$b$],
    array[$a$'items', clinic_finance.shift_expense_items(),$a$,
          $b$'items', clinic_finance.shift_expense_items(),
      'pending_spends', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'amount', q.amount, 'item', q.payload->>'item_label', 'at', q.created_at,
          'mine', q.created_by = me) order by q.created_at) from clinic_finance.requests q
        where q.status = 'pending' and q.payload->>'source' = 'float_spend' and q.payload->>'float_id' = f.id::text), '[]'::jsonb),$b$]];
  pb := array[
    array[$a$case when ev = 'no-receipt' then 'من غير فاتورة' end);$a$,
          $b$case when ev = 'no-receipt' then 'من غير فاتورة' end,
                              case when paid = 'drawer' and tot > clinic_finance.spend_threshold_for(shid) then 'اعتماد صرف — الفلوس لسه في الدرج' end);$b$],
    array[$a$    e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot);$a$,
          $b$    if tot > clinic_finance.spend_threshold_for(shid) then e := null;   -- 20261214230000: waits for «اعتماد صرف»
    else e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot); end if;$b$],
    array[$a$'approval_reason', nullif(areason, ''));$a$,
          $b$'approval_reason', nullif(areason, ''), 'money_pending', paid = 'drawer' and e is null);$b$]];
  pr := array[
    array[$a$return jsonb_build_object('can_cost', see_cost,$a$,
          $b$return jsonb_build_object('can_cost', see_cost, 'can_spend_approve', fin,$b$],
    array[$a$'receipt', x.receipt, 'note', x.note,$a$,
          $b$'receipt', x.receipt, 'note', x.note, 'money_pending', x.paid_from = 'drawer' and x.entry_id is null and x.status = 'needs_approval',$b$],
    array[$a$if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;$a$,
          $b$if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if r.paid_from = 'drawer' and r.entry_id is null then   -- 20261214230000: the drawer money waits for «اعتماد صرف»
      if not fin then raise exception 'اعتماد الصرف للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
      if p_action = 'approve' then
        if not exists (select 1 from clinic_finance.shifts s where s.id = r.finance_shift_id and s.status = 'open' and s.ended_at is null) then
          raise exception 'وردية اللي اشترى اتقفلت — ارفض الشراء ده (هيتسجّل على «صيدليات خارجية») أو خليه يفتح ورديته'; end if;
        if r.total > clinic_finance.cash_limit(r.finance_shift_id) then
          raise exception 'النقدية اللي في الدرج (% جنيه) أقل من المبلغ', clinic_finance.cash_limit(r.finance_shift_id); end if;
        update clinic_reception.pharmacy_purchases set entry_id = clinic_finance.post('pharmacy_purchase', r.id,
            'شراء عاجل من صيدلية — ' || (select ii.name from public.inventory_items ii where ii.id = r.inventory_item_id) || ' — ' || r.pharmacy,
            r.finance_shift_id, '1131', '1111', r.total) where id = r.id;
      else
        update clinic_reception.pharmacy_purchases set paid_from = 'supplier', finance_shift_id = null,
            supplier_id = (select su.id from public.inventory_suppliers su where su.name = 'صيدليات خارجية') where id = r.id;
        insert into clinic_finance.supplier_events(supplier_id, movement_id, amount, description)
          select su.id, r.movement_id, r.total, left('شراء عاجل من صيدلية خارجية — ' || r.pharmacy || ' — اعتماد الصرف من الدرج اترفض', 300)
            from public.inventory_suppliers su where su.name = 'صيدليات خارجية';
        update clinic_reception.pharmacy_purchases set entry_id = clinic_finance.post('pharmacy_purchase', r.id,
            'شراء عاجل من صيدلية (للمورد «صيدليات خارجية») — ' || (select ii.name from public.inventory_items ii where ii.id = r.inventory_item_id) || ' — ' || r.pharmacy,
            null, '1131', '2111', r.total) where id = r.id;
      end if;
    end if;$b$]];
  for k in 1 .. 4 loop
    pairs := case k when 1 then se when 2 then fl when 3 then pb else pr end;
    d := pg_get_functiondef(sigs[k]::regprocedure);
    insert into clinic_finance.spend_approval_saved_defs values (sigs[k], d);
    p := d;
    for i in 1 .. array_length(pairs, 1) loop
      n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', sigs[k], i, n, md5(d); end if;
      p := replace(p, pairs[i][1], pairs[i][2]);
    end loop;
    execute p;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ approve / reject / cancel / setting
create function public.clinic_finance_spend_approval(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q clinic_finance.requests%rowtype; sh record; fl record; thr numeric; note text; ok boolean;
  cash numeric; left_ numeric; e uuid; mv uuid; src text;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  thr := clinic_finance.spend_approval_threshold();
  if p_action = 'settings' then
    return jsonb_build_object('threshold', thr, 'my_threshold', clinic_finance.spend_threshold_for(null), 'can_edit', coalesce(public.is_super(), false));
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
  select * into q from clinic_finance.requests where id = nullif(p->>'id', '')::uuid and payload->>'source' in ('shift_allowance', 'float_spend') for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  src := q.payload->>'source';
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

  if src = 'float_spend' then
    -- approve a float spend: the float still has to hold it; the SAME float_moves row + posting as a direct float spend
    select x.id, x.account_code into fl from clinic_finance.drawer_floats x where x.id = (q.payload->>'float_id')::uuid and x.active for update;
    if not found then raise exception 'العهدة مش موجودة أو موقوفة'; end if;
    if q.amount > clinic_finance.float_balance(fl.id) then
      raise exception 'الباقي في العهدة (% جنيه) أقل من المبلغ — اطلب تعويض الأول', clinic_finance.float_balance(fl.id) using hint = 'over_float'; end if;
    perform set_config('clinic_finance.spend_decision', q.id::text, true);
    update clinic_finance.requests set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = left(coalesce(note, 'اعتماد صرف'), 1000),
      post_review = 'ok', post_reviewed_by = me, post_reviewed_at = now(), post_review_note = 'اتراجع بالإيصال قبل الصرف (اعتماد صرف)' where id = q.id;
    perform set_config('clinic_finance.spend_decision', '', true);
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review,
                                           reviewed_by, reviewed_at, review_note, created_by, token)
      values (fl.id, 'spend', q.amount, q.payload->>'item', q.payload->>'item_label', q.payload->>'account', coalesce(q.payload->>'why', ''),
              nullif(q.payload->>'receipt_path', ''), q.shift_id, 'posted', 'ok', me, now(), 'اتعتمد قبل الصرف (اعتماد صرف)', q.created_by, q.token)
      returning id into mv;
    e := clinic_finance.post('float_spend', mv, 'صرف من عهدة الدرج — ' || (q.payload->>'item_label'), null, q.payload->>'account', fl.account_code, q.amount);
    update clinic_finance.float_moves set entry_id = e where id = mv;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend', mv, jsonb_build_object('amount', q.amount, 'item', q.payload->>'item', 'shift', q.shift_id));
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'spend_approval_approve', q.id, jsonb_build_object('amount', q.amount, 'requested_by', q.created_by, 'note', note, 'float_move', mv));
    return jsonb_build_object('ok', true, 'id', q.id, 'status', 'approved', 'amount', q.amount, 'entry_id', e, 'float_move', mv);
  end if;

  -- approve a shift spend: the same rules as a direct spend at this moment, then the same posting on the cashier's shift
  select s.id, s.status, x.shift_expense_allowance a, x.shift_expense_max m into sh
    from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = q.shift_id for update of s;
  if not found or sh.status <> 'open' then raise exception 'الوردية اتقفلت — المصروف ده محتاج طلب جديد'; end if;
  if not clinic_finance.spend_open_limits(sh.id) then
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

-- ------------------------------------------------------------------------------------------------ only that path decides a pending spend
create function clinic_finance.spend_approval_guard() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if coalesce(current_setting('clinic_finance.spend_decision', true), '') is distinct from old.id::text then
    raise exception 'ده طلب اعتماد صرف — القرار من «اعتماد الصرف» بس' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function clinic_finance.spend_approval_guard() from public, anon, authenticated;
create trigger zz_spend_approval_guard before update of status on clinic_finance.requests for each row
  when (old.status = 'pending' and new.status is distinct from old.status and old.payload->>'source' in ('shift_allowance', 'float_spend'))
  execute function clinic_finance.spend_approval_guard();

-- ------------------------------------------------------------------------------------------------ the existing review buttons
alter function public.clinic_finance_review_request(uuid, boolean, text) set schema clinic_finance;
alter function clinic_finance.clinic_finance_review_request(uuid, boolean, text) rename to review_request_before_spend_approval;
create function public.clinic_finance_review_request(p_id uuid, p_approve boolean, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_approve is not null and exists (select 1 from clinic_finance.requests where id = p_id and status = 'pending'
                                        and payload->>'source' in ('shift_allowance', 'float_spend')) then
    perform public.clinic_finance_spend_approval(case when p_approve then 'approve' else 'reject' end, jsonb_build_object('id', p_id, 'note', p_note));
    return p_id;
  end if;
  return clinic_finance.review_request_before_spend_approval(p_id, p_approve, p_note);
end $$;
revoke all on function public.clinic_finance_review_request(uuid, boolean, text) from public, anon;
grant execute on function public.clinic_finance_review_request(uuid, boolean, text) to authenticated;

-- ------------------------------------------------------------------------------------------------ reviewers' inbox: tag the pending spends
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_spend_approval;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := coalesce(clinic_finance.review_inbox_before_spend_approval(), '{}'::jsonb); sp jsonb; ph jsonb;
begin
  if jsonb_typeof(r->'requests') is distinct from 'array' then return r; end if;
  select coalesce(jsonb_object_agg(q.id::text, jsonb_build_object('spend_approval', true, 'spend_source', q.payload->>'source',
           'register', case when q.payload->>'source' = 'float_spend' then coalesce((select df.name from clinic_finance.drawer_floats df where df.id::text = q.payload->>'float_id'), 'عهدة الدرج') else x.name end,
           'cashier', ad.name, 'item', q.payload->>'item_label', 'vendor', nullif(q.payload->>'vendor', ''), 'receipt', q.evidence, 'shift_id', q.shift_id,
           'threshold', case when q.payload->>'source' = 'float_spend' then null else clinic_finance.spend_approval_threshold() end)), '{}'::jsonb)
    into sp
    from clinic_finance.requests q left join clinic_finance.shifts s on s.id = q.shift_id left join clinic_finance.registers x on x.id = s.register_id
    left join public.admins ad on ad.id = q.created_by
   where q.status = 'pending' and q.payload->>'source' in ('shift_allowance', 'float_spend') and coalesce(clinic_finance.allowed('review'), false);
  select coalesce(jsonb_object_agg(x.id::text, jsonb_build_object('money_pending', true)), '{}'::jsonb) into ph
    from clinic_reception.pharmacy_purchases x where x.status = 'needs_approval' and x.paid_from = 'drawer' and x.entry_id is null;
  if sp = '{}'::jsonb and ph = '{}'::jsonb then return r; end if;
  return jsonb_set(r, '{requests}', (select coalesce(jsonb_agg(case when e->>'source' = 'fin_request' and sp ? (e->>'id') then e || (sp->(e->>'id'))
                                                                    when e->>'source' = 'pharmacy' and ph ? (e->>'id') then e || (ph->(e->>'id'))
                                                                    else e end order by o), '[]'::jsonb)
    from jsonb_array_elements(r->'requests') with ordinality t(e, o)));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

notify pgrst, 'reload schema';
commit;

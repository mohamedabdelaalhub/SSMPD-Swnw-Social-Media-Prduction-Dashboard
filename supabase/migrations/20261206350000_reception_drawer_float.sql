-- «عهدة درج الاستقبال المستديمة» (owner 2026-12-06: «عايزك تعمل عهدة درج الاستقبال، ولما حد يصرف منها يسلم الباقي للي هيستلم بعده
-- الشيفت، ويبقي فيه تقرير بالحركات … وطريقة اعادة تعبئة الدرج من التحصيل اليومي او بشكل آخر»; mockup
-- docs/ui-references/mockups/reception-drawer-float.html; decisions «موافق على العهدة: 300، المدير المالي والمحاسب، من العهدة بس في
-- حالة ان الموظف حصل كاش يسمح بالصرف، لو مفيش كاش يسمح يصرف من العهدة» — relayed by main chat 7).
-- An imprest float (fixed amount, 1,000 by default — the owner sets it) that stays in the reception drawer in its own envelope.
--   * Its own ledger account 01020812 «عهدة درج الاستقبال المستديمة» under the group 010208 «مدينون و ارصدة مدينة اخرى» (beside
--     01020805 «عهد», which is a posting account on live and cannot have children). It is NOT a cash account
--     (clinic_finance.cash_accounts), so it never enters shift_cash / cash_limit / a shift's expected handover / cash_cases
--     (the «خزينة مازن» lesson: a float mixed into a drawer's count makes false shortages).
--   * spend (reception cashier, own open collection shift): a shift_expense_items() item, amount ≤ per_spend_max (300), reason,
--     receipt photo in 'shift-expense-receipts' (tips: no receipt, reason ≥ 5) — ONLY when the shift's own cash cannot pay it
--     (shift_cash < amount); otherwise the existing «مصروفات الوردية» path is used (the screen shows the source before confirming).
--     Posts at once Dr the item's account / Cr the float (source 'float_spend', no shift). Mandatory post-review by a finance
--     reviewer (FM / GM / super admin), never the spender.
--   * doctor fees (owner 2026-12-06 «كمّل صرف مستحقات الأطباء من العهدة»): the existing «صرف حساب الطبيب» request / approval is
--     unchanged (approver ≠ requester, payable-now checks). At approval, when the reception shift's cash cannot pay the amount, it is
--     paid from the float instead (if the float balance covers it): Dr 2120 / Cr the float (source 'doctor_payment', no shift) and a
--     float spend row «مستحقات طبيب» linked to the payout (already approved, so its review is «ok»); the refill brings it back.
--     The payout shows «من العهدة» (desk_payout_json 'paid_from' / 'pay_source') so reception hands the cash from the envelope.
--   * refill: amount = target − book balance (= the slips spent since the last refill). Requested by a cashier, the accountant or
--     the financial manager; approved by the financial manager or the accountant (owner), never the requester — the accountant
--     gets THIS approval only, no other review. Sources: an open reception collection shift (Dr float / Cr that drawer — its
--     expected handover drops by the same amount, so no false shortage), the main treasury's open shift, or an account
--     (bank 1112 / wallets 1115 / a partner's current account). Source 'float_refill' gets the same narrow cash-out exception
--     as drawer_payout / shift_instapay_deposit (clinic_finance.float_refill_ok: that pending refill, its shift, its amount,
--     being approved right now by me); the proven-cash limit (cash_limit) still applies.
--   * handover: the holder (or a finance reviewer) counts the float envelope by denomination → expected = book balance; the next
--     cashier confirms («استلمت») or refuses with a reason. A difference is recorded on the count (owner sees it in the report);
--     it is NOT a cash case and nothing is posted or deducted.
--   * report / finance view: finance view (accountant / FM / GM / super admin). Setup (target / per-expense max / name): super admin.
-- New: account 01020812, tables clinic_finance.drawer_floats / float_moves, public.clinic_finance_drawer_float(p_action, p, p_token).
-- In-place anchor patches (saved for rollback): clinic_finance.post and clinic_finance.cash_line_guard (one anchor each),
-- clinic_finance.doctor_payout_before_review (the approval's cash check + posting) and clinic_finance.desk_payout_json (one key).
-- Nothing existing is removed; «مصروفات الوردية» keeps working exactly as before.
-- Rollback: supabase/rollbacks/20261206350000_reception_drawer_float.rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text; a1 constant text := $a$and p_source<>'shift_expense'$a$; a2 constant text := $a$and e.source<>'shift_expense'$a$;
begin
  if to_regclass('clinic_finance.drawer_floats') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if exists (select 1 from clinic_finance.accounts where code = '01020812') then raise exception 'الحساب 01020812 مستخدم'; end if;
  if not exists (select 1 from clinic_finance.account_config where code = '010208' and not is_postable and active and not archived) then
    raise exception 'حساب التجميع 010208 «مدينون و ارصدة مدينة اخرى» مش موجود أو مش تجميع مفعّل'; end if;
  if to_regprocedure('clinic_finance.shift_expense_items()') is null or to_regprocedure('clinic_finance.cash_limit(uuid)') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null then raise exception 'مكونات الخزينة المتوقعة مش موجودة'; end if;
  d := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure);
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 'نقطة الربط في clinic_finance.post اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure);
  if position($a$if clinic_finance.shift_cash(q.shift_id) < q.gross - q.withheld then raise exception 'الكاش اللي في وردية الاستقبال (%) أقل من مبلغ الصرف', clinic_finance.shift_cash(q.shift_id); end if;
    perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference, q.shift_id, '2120', '1111', q.gross - q.withheld);$a$ in d) = 0
     or (length(d) - length(replace(d, $a$perform clinic_finance.post('doctor_payment', q.id,$a$, ''))) / length($a$perform clinic_finance.post('doctor_payment', q.id,$a$) <> 1 then
    raise exception 'نقطة الربط في doctor_payout_before_review اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)'::regprocedure);
  if (length(d) - length(replace(d, $a$'receipt_path', d.receipt_path,$a$, ''))) / length($a$'receipt_path', d.receipt_path,$a$) <> 1 then
    raise exception 'نقطة الربط في desk_payout_json اتغيّرت (md5 %)', md5(d); end if;
end $$;

create table clinic_finance.float_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.float_saved_defs from public, anon, authenticated;
insert into clinic_finance.float_saved_defs values
  ('post', pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)),
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('doctor_payout_before_review', pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure)),
  ('desk_payout_json', pg_get_functiondef('clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)'::regprocedure));

insert into clinic_finance.accounts(code, name, kind) values ('01020812', 'عهدة درج الاستقبال المستديمة', 'asset');
insert into clinic_finance.account_config(code, parent_code, is_postable, is_system) values ('01020812', '010208', true, true)
  on conflict (code) do nothing;

create table clinic_finance.drawer_floats (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 80),
  account_code text not null unique references clinic_finance.accounts(code),
  target numeric(14,2) not null check (target > 0 and target <= 100000),
  per_spend_max numeric(14,2) not null check (per_spend_max > 0),
  holder_id uuid references public.admins(id),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz);
revoke all on clinic_finance.drawer_floats from public, anon, authenticated;
insert into clinic_finance.drawer_floats(name, account_code, target, per_spend_max) values ('عهدة درج الاستقبال', '01020812', 1000, 300);

create table clinic_finance.float_moves (
  id uuid primary key default gen_random_uuid(),
  float_id uuid not null references clinic_finance.drawer_floats(id),
  kind text not null check (kind in ('spend', 'refill', 'count')),
  amount numeric(14,2) not null check (amount >= 0),
  item text, item_label text, account text, reason text not null default '' check (length(reason) <= 500),
  receipt_path text check (receipt_path is null or length(receipt_path) between 2 and 300),
  shift_id uuid references clinic_finance.shifts(id),
  status text not null check (status in ('posted', 'pending', 'approved', 'rejected', 'received', 'refused')),
  post_review text check (post_review in ('pending', 'ok', 'rejected')),
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  source text check (source in ('shift', 'main', 'account')), source_shift_id uuid references clinic_finance.shifts(id), credit_account text,
  counts jsonb, expected numeric(14,2), receiver_id uuid references public.admins(id),
  decided_by uuid references public.admins(id), decided_at timestamptz, decision_note text,
  entry_id uuid references clinic_finance.entries(id),
  payout_id uuid unique references clinic_finance.doctor_payouts(id),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  token uuid not null,
  unique (created_by, token),
  check (kind <> 'spend' or (amount > 0 and status = 'posted' and post_review is not null and item is not null and account is not null)),
  check (kind <> 'refill' or (amount > 0 and status in ('pending', 'approved', 'rejected') and source is not null)),
  check (kind <> 'count' or (status in ('pending', 'received', 'refused') and counts is not null and expected is not null and receiver_id is not null)));
create index float_moves_float_created on clinic_finance.float_moves(float_id, created_at desc);
revoke all on clinic_finance.float_moves from public, anon, authenticated;

-- book balance of a float (its ledger account)
create function clinic_finance.float_balance(p_float uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.drawer_floats f on f.account_code = l.account where f.id = p_float;
$$;
-- refill approvers (owner: the financial manager and the accountant) — the accountant gets this approval only
create function clinic_finance.float_refill_approver() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.allowed('review') or (public.has_role('accountant') and clinic_finance.allowed('view'));
$$;
-- narrow cash-out exception: the pending refill being approved right now by me, from that shift, for that amount
create function clinic_finance.float_refill_ok(p_id uuid, p_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.float_moves m where m.id = p_id and m.kind = 'refill' and m.status = 'pending' and m.entry_id is null
                   and m.decided_by = public.my_admin_id() and m.source in ('shift', 'main') and m.source_shift_id = p_shift
                   and (p_amount is null or m.amount = p_amount));
$$;
-- my own open reception collection shift (the cashier's shift)
create function clinic_finance.float_my_shift() returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where s.cashier_id = public.my_admin_id() and s.status = 'open' and s.ended_at is null and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)
   order by s.opened_at desc limit 1;
$$;
create function clinic_finance.float_row(m clinic_finance.float_moves) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select to_jsonb(m) - 'token' || jsonb_build_object(
    'created_name', (select name from public.admins where id = m.created_by),
    'reviewed_name', (select name from public.admins where id = m.reviewed_by),
    'decided_name', (select name from public.admins where id = m.decided_by),
    'receiver_name', (select name from public.admins where id = m.receiver_id),
    'source_register', (select r.name from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = m.source_shift_id));
$$;
-- a reception doctor payout being approved now, when its shift's cash cannot pay: paid from the float (balance must cover it)
create function clinic_finance.float_doctor_pay(p_payout uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_finance.doctor_payouts%rowtype; f clinic_finance.drawer_floats%rowtype; amt numeric; bal numeric; v uuid; e uuid;
begin
  select * into q from clinic_finance.doctor_payouts where id = p_payout and status = 'pending';
  if not found or not exists (select 1 from clinic_finance.desk_payouts where payout_id = q.id) then raise exception 'طلب الصرف مش موجود'; end if;
  select * into f from clinic_finance.drawer_floats where active order by created_at limit 1 for update;
  amt := q.gross - q.withheld; bal := case when f.id is null then 0 else clinic_finance.float_balance(f.id) end;
  if f.id is null or bal < amt then
    raise exception 'الكاش اللي في وردية الاستقبال (%) والعهدة (%) أقل من مبلغ الصرف', clinic_finance.shift_cash(q.shift_id), bal; end if;
  insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, shift_id, status, post_review, reviewed_by, reviewed_at, review_note,
                                         payout_id, created_by, token)
    values (f.id, 'spend', amt, 'doctor_fee', 'مستحقات طبيب', '2120', left(q.reference, 500), q.shift_id, 'posted', 'ok', public.my_admin_id(), now(),
            'اتعتمد قبل الصرف (صرف حساب الطبيب)', q.id, q.created_by, gen_random_uuid())
    returning id into v;
  e := clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب من عهدة الدرج — ' || q.reference, null, '2120', f.account_code, amt);
  update clinic_finance.float_moves set entry_id = e where id = v;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (public.my_admin_id(), 'float_doctor_fee', v, jsonb_build_object('payout', q.id, 'amount', amt));
  return v;
end $$;
revoke all on function clinic_finance.float_balance(uuid), clinic_finance.float_refill_approver(), clinic_finance.float_refill_ok(uuid, uuid, numeric),
  clinic_finance.float_my_shift(), clinic_finance.float_row(clinic_finance.float_moves), clinic_finance.float_doctor_pay(uuid) from public, anon, authenticated;

-- the cash-out exception, in the two guards (same place as the InstaPay / drawer-payout exceptions)
do $$
declare d text;
begin
  d := (select def from clinic_finance.float_saved_defs where name = 'post');
  execute replace(d, $a$and p_source<>'shift_expense'$a$,
    $b$and not (p_source='float_refill' and clinic_finance.float_refill_ok(p_source_id,p_shift,p_amount)) and p_source<>'shift_expense'$b$);
  d := (select def from clinic_finance.float_saved_defs where name = 'cash_line_guard');
  execute replace(d, $a$and e.source<>'shift_expense'$a$,
    $b$and not (e.source='float_refill' and clinic_finance.float_refill_ok(e.source_id,e.shift_id,new.credit)) and e.source<>'shift_expense'$b$);
  -- doctor payout approval: the shift pays when its cash can, otherwise the float
  d := (select def from clinic_finance.float_saved_defs where name = 'doctor_payout_before_review');
  execute replace(d, $a$if clinic_finance.shift_cash(q.shift_id) < q.gross - q.withheld then raise exception 'الكاش اللي في وردية الاستقبال (%) أقل من مبلغ الصرف', clinic_finance.shift_cash(q.shift_id); end if;
    perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference, q.shift_id, '2120', '1111', q.gross - q.withheld);$a$,
    $b$if clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then
      perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference, q.shift_id, '2120', '1111', q.gross - q.withheld);
    else
      perform clinic_finance.float_doctor_pay(q.id);   -- owner 2026-12-06: no cash in the shift → from the drawer float
    end if;$b$);
  -- the payout says where the cash comes from (approved: where it came from; pending: where it would)
  d := (select def from clinic_finance.float_saved_defs where name = 'desk_payout_json');
  execute replace(d, $a$'receipt_path', d.receipt_path,$a$,
    $b$'paid_from', case when exists (select 1 from clinic_finance.float_moves fm where fm.payout_id = q.id) then 'float' when q.status = 'approved' then 'shift' end,
    'pay_source', case when q.status <> 'pending' then null when clinic_finance.shift_cash(q.shift_id) >= q.gross - q.withheld then 'shift'
      when exists (select 1 from clinic_finance.drawer_floats df where df.active and clinic_finance.float_balance(df.id) >= q.gross - q.withheld) then 'float' else 'none' end,
    'receipt_path', d.receipt_path,$b$);
end $$;

create function public.clinic_finance_drawer_float(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); f clinic_finance.drawer_floats%rowtype; m clinic_finance.float_moves%rowtype; sh uuid; it jsonb;
  amt numeric; why text; ev text; bal numeric; v uuid; e uuid; cnt numeric; k text; n numeric; src uuid; acc text; fr date; tt date;
  reviewer boolean; approver boolean; viewer boolean;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  select * into f from clinic_finance.drawer_floats where active order by created_at limit 1;
  if not found then raise exception 'مفيش عهدة درج متسجلة'; end if;
  reviewer := clinic_finance.allowed('review'); approver := clinic_finance.float_refill_approver(); viewer := clinic_finance.allowed('view');
  sh := clinic_finance.float_my_shift();

  if p_action = 'status' then
    if sh is null and not viewer then raise exception 'افتح ورديتك الأول' using errcode = '42501'; end if;
    bal := clinic_finance.float_balance(f.id);
    return jsonb_build_object('float', jsonb_build_object('id', f.id, 'name', f.name, 'target', f.target, 'max', f.per_spend_max,
        'holder_id', f.holder_id, 'holder_name', (select name from public.admins where id = f.holder_id)),
      'balance', bal, 'spent', greatest(f.target - bal, 0),
      'pending_refill', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'refill' and x.status = 'pending' limit 1),
      'shift', case when sh is null then null else (select jsonb_build_object('shift_id', s.id, 'register', r.name, 'cash', clinic_finance.shift_cash(s.id),
          'allowance', r.shift_expense_allowance, 'max', r.shift_expense_max, 'spent', clinic_finance.shift_expense_spent(s.id))
        from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = sh) end,
      'items', clinic_finance.shift_expense_items(),
      'incoming', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' and x.status = 'pending' and x.receiver_id = me limit 1),
      'outgoing', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' and x.status = 'pending' and x.created_by = me limit 1),
      'receivers', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb) from public.admins a
          where a.active and a.id <> me and exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
            where s.cashier_id = a.id and r.treasury_kind = 'collection' and s.opened_at > now() - interval '45 days')),
      'moves', (select coalesce(jsonb_agg(clinic_finance.float_row(x) order by x.created_at desc), '[]'::jsonb)
          from (select * from clinic_finance.float_moves where float_id = f.id order by created_at desc limit 8) x),
      'can_spend', sh is not null, 'can_count', (sh is not null and (f.holder_id is null or f.holder_id = me)) or reviewer,
      'can_request_refill', sh is not null or viewer);

  elsif p_action = 'spend' then
    perform clinic_finance.lock_day();
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'amount', m.amount, 'duplicate', true); end if;
    if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;
    perform 1 from clinic_finance.drawer_floats where id = f.id for update;
    select x into it from jsonb_array_elements(clinic_finance.shift_expense_items()) x where x->>'key' = p->>'item';
    if it is null then raise exception 'اختار البند'; end if;
    amt := round(coalesce(nullif(p->>'amount', '')::numeric, 0), 2); why := btrim(coalesce(p->>'reason', ''));
    if amt <= 0 then raise exception 'اكتب المبلغ'; end if;
    if length(why) < 3 then raise exception 'اكتب السبب / التفاصيل'; end if;
    if amt > f.per_spend_max then raise exception 'المبلغ أكبر من حد الصرف من العهدة (% جنيه) — اطلبه من الحسابات', f.per_spend_max using hint = 'over_max'; end if;
    -- owner: the float pays only when the shift's own cash cannot
    if clinic_finance.shift_cash(sh) >= amt then raise exception 'كاش ورديتك يكفي — اصرف من «مصروفات الوردية»' using hint = 'use_shift'; end if;
    bal := clinic_finance.float_balance(f.id);
    if amt > bal then raise exception 'الباقي في العهدة (% جنيه) أقل من المبلغ — اطلب تعويض', bal using hint = 'over_float'; end if;
    ev := btrim(coalesce(p->>'receipt_path', ''));
    if coalesce((it->>'no_receipt')::boolean, false) then
      if ev <> '' then raise exception 'البند ده من غير إيصال — شيل الصورة'; end if;
      if length(why) < 5 then raise exception 'اكتب سبب الإكرامية بالتفصيل (لمين وليه)'; end if;
      ev := null;
    elsif ev = '' or split_part(ev, '/', 1) <> auth.uid()::text
       or not exists (select 1 from storage.objects o where o.bucket_id = 'shift-expense-receipts' and o.name = ev) then
      raise exception 'صوّر الإيصال وارفعه الأول';
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)
      values (f.id, 'spend', amt, it->>'key', it->>'label', it->>'account', left(why, 500), ev, sh, 'posted', 'pending', me, p_token) returning id into v;
    e := clinic_finance.post('float_spend', v, 'صرف من عهدة الدرج — ' || (it->>'label'), null, it->>'account', f.account_code, amt);
    update clinic_finance.float_moves set entry_id = e where id = v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend', v, jsonb_build_object('amount', amt, 'item', it->>'key', 'shift', sh));
    return jsonb_build_object('id', v, 'amount', amt, 'balance', bal - amt);

  elsif p_action = 'review' then
    if not reviewer then raise exception 'مراجعة مصروفات العهدة للمدير المالي' using errcode = '42501'; end if;
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'spend' for update;
    if not found then raise exception 'المصروف مش موجود'; end if;
    if m.created_by = me then raise exception 'مينفعش تراجع مصروف إنت اللي صرفته'; end if;
    if m.post_review <> 'pending' then raise exception 'المصروف اتراجع قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if coalesce(p->>'decision', '') not in ('ok', 'rejected') then raise exception 'اختار القرار'; end if;
    if p->>'decision' = 'rejected' and length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_finance.float_moves set post_review = p->>'decision', reviewed_by = me, reviewed_at = now(), review_note = nullif(why, '') where id = m.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_spend_review', m.id, jsonb_build_object('decision', p->>'decision'));
    return jsonb_build_object('id', m.id, 'post_review', p->>'decision');

  elsif p_action = 'refill_request' then
    perform clinic_finance.lock_day();
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'amount', m.amount, 'duplicate', true); end if;
    if sh is null and not viewer then raise exception 'طلب التعويض للريسبشن والحسابات' using errcode = '42501'; end if;
    perform 1 from clinic_finance.drawer_floats where id = f.id for update;
    if exists (select 1 from clinic_finance.float_moves where float_id = f.id and kind = 'refill' and status = 'pending') then raise exception 'فيه طلب تعويض مستني الاعتماد'; end if;
    amt := f.target - clinic_finance.float_balance(f.id);
    if amt <= 0 then raise exception 'العهدة كاملة — مفيش تعويض'; end if;
    k := coalesce(p->>'source', '');
    if k = 'shift' then
      src := coalesce(nullif(p->>'shift_id', '')::uuid, sh);
      if not exists (select 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
                      where s.id = src and s.status = 'open' and s.ended_at is null and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)) then
        raise exception 'اختار وردية تحصيل مفتوحة'; end if;
      if clinic_finance.shift_cash(src) < amt then raise exception 'كاش الوردية (% جنيه) أقل من مبلغ التعويض', clinic_finance.shift_cash(src); end if;
    elsif k = 'main' then
      select s.id into src from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
       where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      if src is null then raise exception 'مفيش وردية مفتوحة على الخزينة الرئيسية'; end if;
    elsif k = 'account' then
      acc := coalesce(p->>'account', '');
      if acc not in ('1112', '1115') and not exists (select 1 from clinic_finance.partners pp where pp.account = acc and pp.active) then
        raise exception 'اختار الحساب (البنك / المحافظ / جاري شريك)'; end if;
    else raise exception 'اختار مصدر التعويض';
    end if;
    insert into clinic_finance.float_moves(float_id, kind, amount, reason, status, source, source_shift_id, credit_account, receipt_path, created_by, token)
      values (f.id, 'refill', amt, left(btrim(coalesce(p->>'note', '')), 500), 'pending', k, src, acc, nullif(btrim(coalesce(p->>'proof_path', '')), ''), me, p_token)
      returning id into v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_refill_request', v, jsonb_build_object('amount', amt, 'source', k));
    return jsonb_build_object('id', v, 'amount', amt);

  elsif p_action = 'refill_decide' then
    if not approver then raise exception 'اعتماد تعويض العهدة للمدير المالي والمحاسب' using errcode = '42501'; end if;
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'refill' for update;
    if not found then raise exception 'طلب التعويض مش موجود'; end if;
    if m.created_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي عملته'; end if;
    if m.status <> 'pending' then raise exception 'الطلب اتقرر قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if coalesce((p->>'approve')::boolean, false) then
      perform clinic_finance.lock_day();
      if m.amount <> f.target - clinic_finance.float_balance(f.id) then raise exception 'رصيد العهدة اتغيّر من وقت الطلب — اعمل طلب جديد'; end if;
      update clinic_finance.float_moves set decided_by = me where id = m.id;
      if m.source in ('shift', 'main') then
        e := clinic_finance.post('float_refill', m.id, 'تعويض عهدة الدرج', m.source_shift_id, f.account_code, '1111', m.amount);
      else
        e := clinic_finance.post('float_refill', m.id, 'تعويض عهدة الدرج', null, f.account_code, m.credit_account, m.amount);
      end if;
      update clinic_finance.float_moves set status = 'approved', decided_at = now(), decision_note = nullif(why, ''), entry_id = e where id = m.id;
    else
      if length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.float_moves set status = 'rejected', decided_by = me, decided_at = now(), decision_note = why where id = m.id;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_refill_decide', m.id, jsonb_build_object('approve', coalesce((p->>'approve')::boolean, false)));
    return jsonb_build_object('id', m.id, 'status', case when coalesce((p->>'approve')::boolean, false) then 'approved' else 'rejected' end);

  elsif p_action = 'count' then
    if p_token is null then raise exception 'مفتاح الطلب مطلوب'; end if;
    select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
    if found then return jsonb_build_object('id', m.id, 'duplicate', true); end if;
    if not ((sh is not null and (f.holder_id is null or f.holder_id = me)) or reviewer) then raise exception 'تسليم العهدة لماسكها أو للمدير المالي' using errcode = '42501'; end if;
    if exists (select 1 from clinic_finance.float_moves where float_id = f.id and kind = 'count' and status = 'pending') then raise exception 'فيه تسليم عهدة مستني التأكيد'; end if;
    if jsonb_typeof(p->'counts') <> 'object' then raise exception 'عدّ الفلوس بالفئات'; end if;
    cnt := 0;
    for k, n in select key, coalesce(nullif(value, '')::numeric, 0) from jsonb_each_text(p->'counts') loop
      if k not in ('200', '100', '50', '20', '10', '5', '1', '0.5', '0.25') or n < 0 or n <> trunc(n) then raise exception 'الفئات مش مظبوطة'; end if;
      cnt := cnt + k::numeric * n;
    end loop;
    src := nullif(p->>'receiver_id', '')::uuid;
    if src is null or src = me or not exists (select 1 from public.admins where id = src and active) then raise exception 'اختار اللي هيستلم العهدة'; end if;
    bal := clinic_finance.float_balance(f.id);
    insert into clinic_finance.float_moves(float_id, kind, amount, reason, shift_id, status, counts, expected, receiver_id, created_by, token)
      values (f.id, 'count', cnt, left(btrim(coalesce(p->>'note', '')), 500), sh, 'pending', p->'counts', bal, src, me, p_token) returning id into v;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_count', v, jsonb_build_object('counted', cnt, 'expected', bal, 'receiver', src));
    return jsonb_build_object('id', v, 'counted', cnt, 'expected', bal, 'difference', cnt - bal);

  elsif p_action in ('receive', 'refuse') then
    select * into m from clinic_finance.float_moves where id = nullif(p->>'id', '')::uuid and kind = 'count' for update;
    if not found or m.receiver_id <> me then raise exception 'التسليم ده مش ليك'; end if;
    if m.status <> 'pending' then raise exception 'التسليم اتقرر قبل كده'; end if;
    why := btrim(coalesce(p->>'note', ''));
    if p_action = 'refuse' and length(why) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_finance.float_moves set status = case when p_action = 'receive' then 'received' else 'refused' end, decided_by = me, decided_at = now(),
      decision_note = nullif(why, '') where id = m.id;
    if p_action = 'receive' then update clinic_finance.drawer_floats set holder_id = me, updated_at = now() where id = f.id; end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_' || p_action, m.id, '{}'::jsonb);
    return jsonb_build_object('id', m.id, 'status', case when p_action = 'receive' then 'received' else 'refused' end);

  elsif p_action = 'finance' then
    if not viewer then raise exception 'تقرير العهدة للحسابات' using errcode = '42501'; end if;
    fr := coalesce(nullif(p->>'from', '')::date, ((now() at time zone 'Africa/Cairo')::date - 30));
    tt := coalesce(nullif(p->>'to', '')::date, (now() at time zone 'Africa/Cairo')::date);
    if tt < fr or tt - fr > 400 then raise exception 'اختر فترة حتى سنة'; end if;
    bal := clinic_finance.float_balance(f.id);
    return jsonb_build_object('float', jsonb_build_object('id', f.id, 'name', f.name, 'target', f.target, 'max', f.per_spend_max,
        'holder_name', (select name from public.admins where id = f.holder_id)),
      'balance', bal, 'spent', greatest(f.target - bal, 0), 'from', fr, 'to', tt, 'me', me,
      'can_review', reviewer, 'can_approve', approver, 'can_setup', public.has_role('super_admin'),
      'last_count', (select clinic_finance.float_row(x) from clinic_finance.float_moves x where x.float_id = f.id and x.kind = 'count' order by x.created_at desc limit 1),
      'moves', (select coalesce(jsonb_agg(clinic_finance.float_row(x) order by x.created_at desc), '[]'::jsonb) from clinic_finance.float_moves x
          where x.float_id = f.id and ((x.created_at at time zone 'Africa/Cairo')::date between fr and tt
            or (x.kind = 'spend' and x.post_review = 'pending') or (x.status = 'pending'))),
      'shifts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'register', r.name, 'cashier', a.name, 'cash', clinic_finance.shift_cash(s.id)) order by r.name), '[]'::jsonb)
          from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id left join public.admins a on a.id = s.cashier_id
          where s.status = 'open' and s.ended_at is null and r.treasury_kind = 'collection' and not coalesce(s.is_main, false)),
      'accounts', (select jsonb_agg(x) from (select '1112' code, 'البنك' name union all select '1115', 'المحافظ الإلكترونية'
          union all select pp.account, 'جاري الشريك — ' || pp.name from clinic_finance.partners pp where pp.active) x));

  elsif p_action = 'setup' then
    if not public.has_role('super_admin') then raise exception 'إعداد العهدة للمالك بس' using errcode = '42501'; end if;
    amt := round(coalesce(nullif(p->>'target', '')::numeric, f.target), 2); n := round(coalesce(nullif(p->>'max', '')::numeric, f.per_spend_max), 2);
    if amt <= 0 or amt > 100000 or n <= 0 or n > amt then raise exception 'المبلغ والحد مش مظبوطين'; end if;
    update clinic_finance.drawer_floats set target = amt, per_spend_max = n, name = coalesce(nullif(btrim(p->>'name'), ''), name), updated_by = me, updated_at = now() where id = f.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'float_setup', f.id, jsonb_build_object('target', amt, 'max', n));
    return jsonb_build_object('target', amt, 'max', n);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_drawer_float(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_drawer_float(text, jsonb, uuid) to authenticated;

commit;

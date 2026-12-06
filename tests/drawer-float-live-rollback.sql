-- Live dry-run for 20261206350000_reception_drawer_float.sql — self-contained: the migration body verbatim (without begin/commit),
-- then the full cycle (incl. a doctor fee paid from the float) with REAL roles (plain reception cashier + receiver, docs/LIVE-TESTS.md; the financial manager; a real accountant
-- or a temporary one inside the transaction), then ROLLBACK. Nothing stays: no money moves, no shift, no float.
-- The cashier gets a fresh open collection shift (cash 0) inside the transaction so the float path is the one used.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206350000 body (verbatim, without begin/commit) =====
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
-- ===== end of migration body =====
create temp table fl_result(step text, ok boolean, detail text) on commit drop;
do $$
declare rc uuid; rc_id uuid; rv uuid; rv_id uuid; fm uuid; acc uuid; acc_id uuid; how text := 'real accountant'; reg uuid; sh uuid; mainsh uuid; x jsonb; fid uuid;
  b0 numeric; mcash0 numeric; rid uuid; sid uuid; cid uuid;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role — the cashier, together
  -- with HIS OWN collection register (treasury_shift_assignment: registers.assigned_to = the cashier) that has no open shift and at
  -- least one earlier shift row to copy
  select xr_a.id, xr_a.user_id, xr_r.id into rc_id, rc, reg from public.admins xr_a join clinic_finance.registers xr_r on xr_r.assigned_to = xr_a.id
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_r.treasury_kind = 'collection'
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = xr_a.id and s.status = 'open')
     and not exists (select 1 from clinic_finance.shifts s where s.register_id = xr_r.id and s.status = 'open')
     and exists (select 1 from clinic_finance.shifts s where s.register_id = xr_r.id)
   order by xr_a.created_at, xr_a.id limit 1;
  if rc_id is null then raise exception 'no plain reception cashier with his own collection register free of an open shift — run when one reception shift is closed'; end if;
  select xr_a.id, xr_a.user_id into rv_id, rv from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.id <> rc_id
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if rv_id is null then raise exception 'no second plain reception account to receive the float'; end if;
  select user_id into fm from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  if fm is null then raise exception 'no active financial manager'; end if;
  select xr_a.id into acc_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and exists (select 1 from public.admin_module_permissions mp where mp.admin_id = xr_a.id and mp.module_key = 'accounting' and mp.can_view)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if acc_id is null then
    acc := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (acc, 'authenticated', 'authenticated', 'float-acc-dryrun-' || left(acc::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (acc, 'float-acc-dryrun-' || left(acc::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true) returning id into acc_id;
    insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (acc_id, 'accounting', true, true, true, false)
      on conflict (admin_id, module_key) do update set can_view = true, can_create = true, can_update = true;
    how := 'temporary accountant inserted inside this transaction (rolled back)';
  end if;
  select user_id into acc from public.admins where id = acc_id;
  -- a fresh open collection shift for the cashier (copied from an existing collection shift row, inside the rolled-back txn), cash 0
  create temp table fl_shift on commit drop as select * from clinic_finance.shifts where register_id = reg order by opened_at desc limit 1;
  sh := gen_random_uuid();
  update fl_shift set id = sh, cashier_id = rc_id, status = 'open', opened_at = now(), ended_at = null, closed_at = null, opening_book = 0,
    end_counted = null, end_expected = null, end_counts = null, counted = null, reviewed_at = null, reviewed_by = null, review_note = null, token = gen_random_uuid();
  insert into clinic_finance.shifts select * from fl_shift;
  if not exists (select 1 from clinic_finance.shifts where id = sh and cashier_id = rc_id and status = 'open' and ended_at is null) then
    raise exception 'the test shift for the cashier was not created'; end if;
  select s.id into mainsh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
  select id into fid from clinic_finance.drawer_floats limit 1;
  insert into fl_result values ('00 setup', true, how || '; cashier shift on register ' || reg || '; main shift ' || coalesce(mainsh::text, 'none'));

  -- 01 FM requests the opening fund (1,000) from the main treasury (or the bank if no main shift)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm::text, true);
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('refill_request', case when mainsh is null then '{"source":"account","account":"1112"}'::jsonb else '{"source":"main"}'::jsonb end, gen_random_uuid());
    execute 'reset role'; rid := (x->>'id')::uuid;
    insert into fl_result values ('01 FM refill request (opening fund)', (x->>'amount')::numeric = 1000, x::text);
  exception when others then insert into fl_result values ('01 FM refill request (opening fund)', false, sqlerrm); end;
  -- 02 FM cannot approve his own request
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('refill_decide', jsonb_build_object('id', rid, 'approve', true)); execute 'reset role';
    insert into fl_result values ('02 requester cannot approve', false, 'NOT refused');
  exception when others then insert into fl_result values ('02 requester cannot approve', sqlerrm like '%إنت اللي عملته%', sqlerrm); end;
  -- 03 the accountant approves → balance 1,000, main cash −1,000
  mcash0 := case when mainsh is null then null else clinic_finance.shift_cash(mainsh) end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc::text, true);
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('refill_decide', jsonb_build_object('id', rid, 'approve', true)); execute 'reset role';
    insert into fl_result values ('03 accountant approves the fund', clinic_finance.float_balance(fid) = 1000
      and (mainsh is null or clinic_finance.shift_cash(mainsh) = mcash0 - 1000), 'balance ' || clinic_finance.float_balance(fid) || ', main ' || coalesce((clinic_finance.shift_cash(mainsh) - mcash0)::text, 'n/a'));
  exception when others then insert into fl_result values ('03 accountant approves the fund', false, sqlerrm); end;

  -- 04 cashier (shift cash 0) spends 200 «إكراميات» from the float
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rc::text, true);
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('spend', '{"item":"tips","amount":200,"reason":"إكرامية عامل الكهرباء"}', gen_random_uuid()); execute 'reset role';
    sid := (x->>'id')::uuid;
    insert into fl_result values ('04 cashier spends 200 from the float', clinic_finance.float_balance(fid) = 800 and clinic_finance.shift_cash(sh) = 0, 'balance ' || clinic_finance.float_balance(fid) || ', shift cash ' || clinic_finance.shift_cash(sh));
  exception when others then insert into fl_result values ('04 cashier spends 200 from the float', false, sqlerrm); end;
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('spend', '{"item":"tips","amount":350,"reason":"إكرامية كبيرة"}', gen_random_uuid()); execute 'reset role';
    insert into fl_result values ('05 over the 300 limit refused', false, 'NOT refused');
  exception when others then insert into fl_result values ('05 over the 300 limit refused', sqlerrm like '%حد الصرف%', sqlerrm); end;
  -- 06 status for the cashier
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('status'); execute 'reset role';
    insert into fl_result values ('06 cashier status', (x->>'balance')::numeric = 800 and (x->>'spent')::numeric = 200 and (x->'shift'->>'shift_id')::uuid = sh, left(x::text, 160));
  exception when others then insert into fl_result values ('06 cashier status', false, sqlerrm); end;
  -- 07 refill from the cashier's own shift refused (cash 0), from the main treasury requested
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('refill_request', '{"source":"shift"}', gen_random_uuid()); execute 'reset role';
    insert into fl_result values ('07 refill from an empty shift refused', false, 'NOT refused');
  exception when others then insert into fl_result values ('07 refill from an empty shift refused', sqlerrm like '%أقل من مبلغ التعويض%', sqlerrm); end;
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('refill_request', case when mainsh is null then '{"source":"account","account":"1112"}'::jsonb else '{"source":"main"}'::jsonb end, gen_random_uuid()); execute 'reset role';
    rid := (x->>'id')::uuid; insert into fl_result values ('08 cashier requests a refill of 200', (x->>'amount')::numeric = 200, x::text);
  exception when others then insert into fl_result values ('08 cashier requests a refill of 200', false, sqlerrm); end;
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('refill_decide', jsonb_build_object('id', rid, 'approve', true)); execute 'reset role';
    insert into fl_result values ('09 cashier cannot approve', false, 'NOT refused');
  exception when insufficient_privilege then insert into fl_result values ('09 cashier cannot approve', true, sqlerrm);
            when others then insert into fl_result values ('09 cashier cannot approve', false, 'other: ' || sqlerrm); end;

  -- 10 the accountant cannot review a spend; 11 FM reviews it; 12 accountant approves the refill
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc::text, true);
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('review', jsonb_build_object('id', sid, 'decision', 'ok')); execute 'reset role';
    insert into fl_result values ('10 accountant cannot review spends', false, 'NOT refused');
  exception when insufficient_privilege then insert into fl_result values ('10 accountant cannot review spends', true, sqlerrm);
            when others then insert into fl_result values ('10 accountant cannot review spends', false, 'other: ' || sqlerrm); end;
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('refill_decide', jsonb_build_object('id', rid, 'approve', true)); execute 'reset role';
    insert into fl_result values ('12 accountant approves the refill → 1,000', clinic_finance.float_balance(fid) = 1000, 'balance ' || clinic_finance.float_balance(fid));
  exception when others then insert into fl_result values ('12 accountant approves the refill → 1,000', false, sqlerrm); end;
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('setup', '{"target":2000}'); execute 'reset role';
    insert into fl_result values ('13 accountant cannot change the setup', false, 'NOT refused');
  exception when insufficient_privilege then insert into fl_result values ('13 accountant cannot change the setup', true, sqlerrm);
            when others then insert into fl_result values ('13 accountant cannot change the setup', false, 'other: ' || sqlerrm); end;
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('finance', '{}'); execute 'reset role';
    insert into fl_result values ('14 accountant report', jsonb_array_length(x->'moves') >= 3 and (x->>'can_approve')::boolean and not (x->>'can_review')::boolean, 'moves ' || jsonb_array_length(x->'moves'));
  exception when others then insert into fl_result values ('14 accountant report', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm::text, true);
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('review', jsonb_build_object('id', sid, 'decision', 'ok')); execute 'reset role';
    insert into fl_result values ('11 FM reviews the spend', x->>'post_review' = 'ok', x::text);
  exception when others then insert into fl_result values ('11 FM reviews the spend', false, sqlerrm); end;

  -- 15 handover: the cashier counts 5×200 and hands to the receiver; 16 the receiver confirms → holder
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rc::text, true);
  begin execute 'set local role authenticated';
    x := public.clinic_finance_drawer_float('count', jsonb_build_object('counts', jsonb_build_object('200', 5), 'receiver_id', rv_id), gen_random_uuid()); execute 'reset role';
    cid := (x->>'id')::uuid; insert into fl_result values ('15 cashier hands the float over', (x->>'difference')::numeric = 0, x::text);
  exception when others then insert into fl_result values ('15 cashier hands the float over', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rv, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rv::text, true);
  begin execute 'set local role authenticated'; x := public.clinic_finance_drawer_float('receive', jsonb_build_object('id', cid)); execute 'reset role';
    insert into fl_result values ('16 receiver confirms', (select holder_id from clinic_finance.drawer_floats where id = fid) = rv_id, x::text);
  exception when others then insert into fl_result values ('16 receiver confirms', false, sqlerrm); end;
  -- 18 doctor fee (owner «كمّل صرف مستحقات الأطباء من العهدة»): a reception payout on the cashier's EMPTY shift, approved by the FM →
  --    paid from the float (Dr 2120 / Cr float, no shift), the payout says «من العهدة», the shift cash is untouched
  declare dk text; amt numeric; prov uuid; wsp uuid; pid uuid; fb numeric;
  begin
    select pr.doctor_key, pr.id, pr.workspace_id into dk, prov, wsp from clinic_reception.providers pr
     where pr.active and pr.doctor_key is not null and clinic_finance.doctor_payable_now(pr.doctor_key) >= 1
       and not exists (select 1 from clinic_finance.doctor_payouts q where q.doctor_key = pr.doctor_key and q.status = 'pending')
     order by clinic_finance.doctor_payable_now(pr.doctor_key) desc limit 1;
    if dk is null then insert into fl_result values ('18 doctor fee from the float', true, 'SKIP: no doctor with a payable balance');
    else
      fb := clinic_finance.float_balance(fid); amt := least(floor(clinic_finance.doctor_payable_now(dk)), fb, 150);
      insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, shift_id, reference, period_from, period_to, payload, created_by, token)
        values (dk, amt, 0, 'cash', sh, 'صرف استقبال — تجربة عهدة (rollback)', current_date, current_date,
                jsonb_build_object('doctor_key', dk, 'gross', amt, 'net', amt, 'method', 'cash', 'shift_id', sh, 'channel', 'reception_desk'), rc_id, gen_random_uuid())
        returning id into pid;
      insert into clinic_finance.desk_payouts(payout_id, workspace_id, provider_id, requested_by, computed_gross) values (pid, wsp, prov, rc_id, amt);
      perform set_config('request.jwt.claims', jsonb_build_object('sub', fm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm::text, true);
      begin execute 'set local role authenticated';
        x := public.clinic_reception_doctor_payout('approve', jsonb_build_object('id', pid, 'workspace_id', wsp)); execute 'reset role';
        insert into fl_result values ('18 doctor fee from the float', x->>'status' = 'approved' and x->>'paid_from' = 'float'
           and clinic_finance.float_balance(fid) = fb - amt and clinic_finance.shift_cash(sh) = 0
           and exists (select 1 from clinic_finance.float_moves fm2 where fm2.payout_id = pid and fm2.item = 'doctor_fee' and fm2.post_review = 'ok')
           and exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'doctor_payment' and e.source_id = pid and e.shift_id is null and l.account = '01020812' and l.credit = amt),
           'amount ' || amt || ', float ' || fb || ' → ' || clinic_finance.float_balance(fid) || ', paid_from ' || coalesce(x->>'paid_from', 'null'));
      exception when others then insert into fl_result values ('18 doctor fee from the float', false, sqlerrm); end;
    end if;
  end;
  -- 17 the float never touched the shift cash, cash cases or cash accounts
  insert into fl_result values ('17 float outside the shift cash', clinic_finance.shift_cash(sh) = 0 and not clinic_finance.is_cash_account('01020812')
     and not exists (select 1 from clinic_finance.cash_cases where shift_id = sh), 'shift cash ' || clinic_finance.shift_cash(sh));
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from fl_result order by step;
do $$ begin if exists (select 1 from fl_result where not ok) then raise exception 'drawer float live check failed'; end if; end $$;
rollback;

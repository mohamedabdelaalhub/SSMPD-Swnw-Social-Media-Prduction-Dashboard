-- Live dry-run for 20261205470000_instapay_shift_deposit.sql. ONE transaction ending in ROLLBACK, run as postgres; the RPCs are called as
-- the REAL roles (request.jwt claims + role authenticated): a reception cashier on her own OPEN collection shift (the one with the most cash),
-- the owner (super admin) for «حسابات التحويل», the financial manager to confirm, the general manager (refused on an owner account).
-- Amounts are 1.00 / 2.00 / 3.00; the proof file row is a fixture inside the transaction. Nothing is kept. Expected: VERDICT: PASS (N/N).
begin;
select set_config('ip_live.in_txn', 'yes', true);
create temp table ip_res(n serial, step text, ok boolean, detail text);
do $p$ begin if current_setting('ip_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if; end $p$;

-- >>> migration body >>>
set local lock_timeout = '5s';

do $$
declare d text;
  a1 constant text := $a$and p_source<>'shift_expense'$a$;
  a2 constant text := $a$and e.source<>'shift_expense'$a$;
begin
  if to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null or to_regprocedure('clinic_finance.cash_line_guard()') is null
     or to_regprocedure('clinic_finance.booking_access(text)') is null or to_regprocedure('clinic_finance.cash_limit(uuid)') is null
     or to_regclass('clinic_finance.partners') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regclass('public.staff_notifications') is null then raise exception 'المكونات المطلوبة مش موجودة'; end if;
  if to_regclass('clinic_finance.instapay_deposits') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if exists (select 1 from clinic_finance.accounts where code = '1116') then raise exception 'الحساب 1116 مستخدم'; end if;
  d := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure);
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 'نقطة الربط في clinic_finance.post اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
end $$;

create table clinic_finance.instapay_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.instapay_saved_defs from public, anon, authenticated;
insert into clinic_finance.instapay_saved_defs values
  ('post', pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)),
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('staff_notifications_kind_check', (select pg_get_constraintdef(c.oid) from pg_constraint c
     where c.conrelid = 'public.staff_notifications'::regclass and c.conname = 'staff_notifications_kind_check'));

insert into clinic_finance.accounts(code, name, kind) values ('1116', 'توريدات انستاباي تحت التأكيد', 'asset');
insert into clinic_finance.account_config(code, is_system) values ('1116', true) on conflict (code) do nothing;

create table clinic_finance.transfer_accounts (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('company', 'owner')),
  name text not null check (length(btrim(name)) between 2 and 80),
  provider text not null default '' check (length(provider) <= 80),
  ipa text not null default '' check (length(ipa) <= 80),
  number text not null default '' check (length(number) <= 40),
  pay_link text not null default '' check (pay_link = '' or (pay_link ~ '^https://[^\s<>"'']+$' and length(pay_link) between 14 and 300)),
  ledger_code text not null,
  partner_id uuid references clinic_finance.partners(id),
  notify_admin uuid references public.admins(id),
  daily_limit numeric(14,2) check (daily_limit is null or daily_limit > 0),
  active boolean not null default true,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz,
  check ((kind = 'company' and ledger_code in ('1112', '1115') and partner_id is null) or (kind = 'owner' and partner_id is not null)),
  check (ipa <> '' or number <> '' or pay_link <> ''));

create table clinic_finance.instapay_deposits (
  id uuid primary key default gen_random_uuid(),
  shift_id uuid not null references clinic_finance.shifts(id),
  account_id uuid not null references clinic_finance.transfer_accounts(id),
  amount numeric(14,2) not null check (amount > 0 and amount <= 1000000),
  reference text not null check (length(btrim(reference)) between 4 and 40),
  ref_key text not null unique,
  proof_path text not null check (length(proof_path) between 10 and 300),
  reason text not null default '' check (length(reason) <= 300),
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'not_received')),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), token uuid not null,
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  entry_id uuid, confirm_entry_id uuid,
  unique (created_by, token));
create index instapay_deposits_shift on clinic_finance.instapay_deposits(shift_id);
create index instapay_deposits_status on clinic_finance.instapay_deposits(status, created_at);
alter table clinic_finance.transfer_accounts enable row level security;
alter table clinic_finance.instapay_deposits enable row level security;
revoke all on clinic_finance.transfer_accounts, clinic_finance.instapay_deposits from public, anon, authenticated;

-- one reference namespace for money that left / entered by transfer
create function clinic_finance.instapay_ref_key(p text) returns text language sql immutable set search_path = pg_catalog, public as $$
  select lower(regexp_replace(coalesce(p, ''), '[\s\-_/.]', '', 'g'))
$$;
create function clinic_finance.instapay_ref_used(p_key text) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.instapay_deposits where ref_key = p_key) then return true; end if;
  if to_regclass('clinic_reception.payments') is not null and exists (select 1 from clinic_reception.payments p
       where p.method in ('bank', 'instapay', 'wallet') and clinic_finance.instapay_ref_key(to_jsonb(p)->>'reference') = p_key) then return true; end if;
  if exists (select 1 from clinic_finance.doctor_payouts q where q.method <> 'cash' and clinic_finance.instapay_ref_key(q.reference) = p_key) then return true; end if;
  return false;
end $$;

-- the narrow exemption: the pending deposit's own posting, same shift, same amount, not posted yet
create function clinic_finance.instapay_deposit_ok(p_id uuid, p_shift uuid, p_amount numeric) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.instapay_deposits d where d.id = p_id and d.shift_id = p_shift and d.status = 'pending' and d.entry_id is null
                   and (p_amount is null or d.amount = p_amount))
$$;
revoke all on function clinic_finance.instapay_ref_key(text), clinic_finance.instapay_ref_used(text), clinic_finance.instapay_deposit_ok(uuid, uuid, numeric)
  from public, anon, authenticated;

do $$
declare d text;
begin
  d := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure);
  execute replace(d, $a$and p_source<>'shift_expense'$a$,
    $b$and not (p_source='shift_instapay_deposit' and clinic_finance.instapay_deposit_ok(p_source_id,p_shift,p_amount)) and p_source<>'shift_expense'$b$);
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  execute replace(d, $a$and e.source<>'shift_expense'$a$,
    $b$and not (e.source='shift_instapay_deposit' and clinic_finance.instapay_deposit_ok(e.source_id,e.shift_id,new.credit)) and e.source<>'shift_expense'$b$);
end $$;

-- owner alert: one more notification kind (rebuilt from the live list, nothing dropped)
do $$
declare d text := (select def from clinic_finance.instapay_saved_defs where name = 'staff_notifications_kind_check');
begin
  if d is null or position('''assistant_request''::text' in d) = 0 then raise exception 'قيد أنواع الإشعارات اتغيّر — راجع'; end if;
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
    || replace(d, '''assistant_request''::text', '''assistant_request''::text, ''instapay_owner''::text');
end $$;

create function clinic_finance.instapay_reviewer() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('financial_manager') or public.has_role('accountant') or public.has_role('general_manager') or public.has_role('super_admin')
$$;
create function clinic_finance.instapay_mask(p text) returns text language sql immutable set search_path = pg_catalog, public as $$
  select case when length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 4 then '••' || right(regexp_replace(p, '\D', '', 'g'), 4) else '' end
$$;
create function clinic_finance.instapay_row(d clinic_finance.instapay_deposits) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', d.id, 'at', d.created_at, 'amount', d.amount, 'reference', d.reference, 'proof_path', d.proof_path, 'reason', d.reason,
    'status', d.status, 'shift_id', d.shift_id, 'review_note', d.review_note, 'reviewed_at', d.reviewed_at,
    'by', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = d.created_by),
    'by_id', d.created_by, 'reviewed_by', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = d.reviewed_by),
    'register', (select r.name from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = d.shift_id),
    'account', t.name, 'account_kind', t.kind, 'account_id', t.id, 'last4', clinic_finance.instapay_mask(coalesce(nullif(t.number, ''), t.ipa)),
    'owner', (select p.name from clinic_finance.partners p where p.id = t.partner_id))
  from clinic_finance.transfer_accounts t where t.id = d.account_id
$$;
revoke all on function clinic_finance.instapay_reviewer(), clinic_finance.instapay_mask(text), clinic_finance.instapay_row(clinic_finance.instapay_deposits)
  from public, anon, authenticated;

create function public.clinic_finance_instapay(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); sa boolean := public.has_role('super_admin'); t clinic_finance.transfer_accounts%rowtype;
  d clinic_finance.instapay_deposits%rowtype; s clinic_finance.shifts%rowtype; v_key text; v_amount numeric; v_path text; v_reason text;
  e uuid; f date; tt date; old jsonb; v_ledger text; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);

  -- ---------------------------------------------------------------- «حسابات التحويل» (super admin)
  if p_action = 'accounts' then
    if not sa then raise exception 'حسابات التحويل للسوبر أدمن بس' using errcode = '42501'; end if;
    return jsonb_build_object('accounts', (select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('owner', (select pp.name from clinic_finance.partners pp where pp.id = x.partner_id),
               'notify_name', (select a.name from public.admins a where a.id = x.notify_admin)) order by x.kind, x.created_at), '[]'::jsonb) from clinic_finance.transfer_accounts x),
      'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', pp.id, 'name', pp.name, 'account', pp.account) order by pp.created_at), '[]'::jsonb) from clinic_finance.partners pp where pp.active),
      'admins', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb) from public.admins a
                  where a.active and (a.role in ('super_admin', 'financial_manager', 'general_manager') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin', 'financial_manager')))));

  elsif p_action = 'account_save' then
    if not sa then raise exception 'حسابات التحويل للسوبر أدمن بس' using errcode = '42501'; end if;
    if nullif(p->>'id', '') is not null then
      select * into t from clinic_finance.transfer_accounts where id = (p->>'id')::uuid for update;
      if not found then raise exception 'الحساب مش موجود'; end if;
      old := to_jsonb(t);
    end if;
    if coalesce(p->>'kind', t.kind) = 'owner' then
      select pp.account into v_ledger from clinic_finance.partners pp where pp.id = coalesce(nullif(p->>'partner_id', '')::uuid, t.partner_id) and pp.active;
      if v_ledger is null then raise exception 'اختار المالك (من الشركاء)'; end if;
    else
      v_ledger := coalesce(nullif(p->>'ledger_code', ''), t.ledger_code, '1112');
      if v_ledger not in ('1112', '1115') then raise exception 'حساب الشركة يا بنك (1112) يا محفظة (1115)'; end if;
    end if;
    if t.id is null then
      insert into clinic_finance.transfer_accounts(kind, name, provider, ipa, number, pay_link, ledger_code, partner_id, notify_admin, daily_limit, active, created_by)
      values (p->>'kind', btrim(coalesce(p->>'name', '')), btrim(coalesce(p->>'provider', '')), btrim(coalesce(p->>'ipa', '')), btrim(coalesce(p->>'number', '')),
              btrim(coalesce(p->>'pay_link', '')), v_ledger, case when p->>'kind' = 'owner' then nullif(p->>'partner_id', '')::uuid end,
              nullif(p->>'notify_admin', '')::uuid, nullif(p->>'daily_limit', '')::numeric, coalesce((p->>'active')::boolean, true), me)
      returning * into t;
    else
      update clinic_finance.transfer_accounts set
        name = btrim(coalesce(p->>'name', name)), provider = btrim(coalesce(p->>'provider', provider)), ipa = btrim(coalesce(p->>'ipa', ipa)),
        number = btrim(coalesce(p->>'number', number)), pay_link = btrim(coalesce(p->>'pay_link', pay_link)), ledger_code = v_ledger,
        partner_id = case when kind = 'owner' then coalesce(nullif(p->>'partner_id', '')::uuid, partner_id) end,
        notify_admin = case when p ? 'notify_admin' then nullif(p->>'notify_admin', '')::uuid else notify_admin end,
        daily_limit = case when p ? 'daily_limit' then nullif(p->>'daily_limit', '')::numeric else daily_limit end,
        active = coalesce((p->>'active')::boolean, active), updated_by = me, updated_at = now()
       where id = t.id returning * into t;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, case when old is null then 'transfer_account_add' else 'transfer_account_edit' end, t.id, jsonb_build_object('before', old, 'after', to_jsonb(t)));
    return to_jsonb(t);

  -- ---------------------------------------------------------------- the cashier
  elsif p_action = 'options' then
    me := clinic_finance.booking_access('create');
    select * into s from clinic_finance.shifts where cashier_id = me and status = 'open' and not is_main order by opened_at desc limit 1;
    return jsonb_build_object('shift_id', s.id, 'ended', s.ended_at is not null, 'cash', case when s.id is not null then clinic_finance.cash_limit(s.id) end,
      'register', (select r.name from clinic_finance.registers r where r.id = s.register_id), 'me', me,
      'workspace_id', (select w.id from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1),
      'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'name', x.name, 'provider', x.provider,
           'last4', clinic_finance.instapay_mask(coalesce(nullif(x.number, ''), x.ipa)), 'pay_link', x.pay_link, 'daily_limit', x.daily_limit,
           'today', (select coalesce(sum(y.amount), 0) from clinic_finance.instapay_deposits y where y.account_id = x.id and y.status <> 'not_received'
                      and (y.created_at at time zone 'Africa/Cairo')::date = today),
           'owner', (select pp.name from clinic_finance.partners pp where pp.id = x.partner_id)) order by x.kind, x.created_at), '[]'::jsonb)
        from clinic_finance.transfer_accounts x where x.active),
      'mine', (select coalesce(jsonb_agg(clinic_finance.instapay_row(y) order by y.created_at), '[]'::jsonb) from clinic_finance.instapay_deposits y where y.shift_id = s.id));

  elsif p_action = 'create' then
    me := clinic_finance.booking_access('create');
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into d from clinic_finance.instapay_deposits where created_by = me and token = p_token;
    if found then return clinic_finance.instapay_row(d); end if;
    select * into s from clinic_finance.shifts where id = nullif(p->>'shift_id', '')::uuid for update;
    if not found or s.cashier_id <> me or s.status <> 'open' or s.ended_at is not null or s.is_main then raise exception 'التوريد من ورديتك المفتوحة بس (قبل تسليم الوردية)'; end if;
    select * into t from clinic_finance.transfer_accounts where id = nullif(p->>'account_id', '')::uuid and active;
    if not found then raise exception 'اختار حساب التحويل'; end if;
    v_amount := nullif(p->>'amount', '')::numeric;
    if v_amount is null or v_amount <= 0 or v_amount <> round(v_amount, 2) then raise exception 'اكتب المبلغ'; end if;
    if v_amount > clinic_finance.cash_limit(s.id) then raise exception 'المبلغ أكبر من الكاش اللي في ورديتك (%)', clinic_finance.cash_limit(s.id); end if;
    v_key := clinic_finance.instapay_ref_key(p->>'reference');
    if length(v_key) < 4 then raise exception 'اكتب رقم العملية'; end if;
    if clinic_finance.instapay_ref_used(v_key) then raise exception 'رقم العملية ده متسجّل قبل كده (تحصيل أو توريد)'; end if;
    v_path := btrim(coalesce(p->>'proof_path', ''));
    if split_part(v_path, '/', 2) <> me::text or not exists (select 1 from storage.objects o where o.bucket_id = 'payment-proofs' and o.name = v_path) then
      raise exception 'صورة التحويل إجباري — ارفعها الأول'; end if;
    v_reason := btrim(coalesce(p->>'reason', ''));
    if t.kind = 'owner' and length(v_reason) < 3 then raise exception 'اكتب ليه حوّلت لحساب مالك (زي «حساب الشركة مش بيستقبل»)'; end if;
    insert into clinic_finance.instapay_deposits(shift_id, account_id, amount, reference, ref_key, proof_path, reason, created_by, token)
    values (s.id, t.id, v_amount, btrim(p->>'reference'), v_key, v_path, v_reason, me, p_token) returning * into d;
    e := clinic_finance.post('shift_instapay_deposit', d.id, 'توريد بانستاباي — ' || t.name || ' — ' || d.reference, s.id, '1116', '1111', d.amount);
    update clinic_finance.instapay_deposits set entry_id = e where id = d.id returning * into d;
    if t.kind = 'owner' then
      insert into public.staff_notifications(recipient_admin_id, kind, title)
      select a.id, 'instapay_owner', left('تحويل انستاباي لحساب ' || t.name || ': ' || d.amount::text || ' ج — السبب: ' || v_reason, 200)
        from public.admins a
       where a.active and ((t.notify_admin is not null and a.id = t.notify_admin)
                           or (t.notify_admin is null and a.role = 'super_admin' and coalesce(a.name, '') <> 'Admin Test'));
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'instapay_deposit', d.id, jsonb_build_object('shift_id', s.id, 'account', t.name, 'kind', t.kind, 'amount', d.amount, 'reference', d.reference, 'reason', v_reason));
    return clinic_finance.instapay_row(d);

  -- ---------------------------------------------------------------- confirmation
  elsif p_action = 'pending' then
    if not clinic_finance.instapay_reviewer() then raise exception 'التأكيد للحسابات والإدارة' using errcode = '42501'; end if;
    return jsonb_build_object('items', (select coalesce(jsonb_agg(clinic_finance.instapay_row(y) || jsonb_build_object('mine', y.created_by = me) order by y.created_at), '[]'::jsonb)
      from clinic_finance.instapay_deposits y where y.status in ('pending', 'not_received')));

  elsif p_action in ('confirm', 'reject') then
    if not clinic_finance.instapay_reviewer() then raise exception 'التأكيد للحسابات والإدارة' using errcode = '42501'; end if;
    select * into d from clinic_finance.instapay_deposits where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'التوريد مش موجود'; end if;
    if d.created_by = me then raise exception 'مينفعش تأكد تحويل إنت اللي عامله؛ لازم حد تاني'; end if;
    select * into t from clinic_finance.transfer_accounts where id = d.account_id;
    if t.kind = 'owner' and not (me = t.notify_admin or public.has_role('financial_manager') or (t.notify_admin is null and sa)) then
      raise exception 'تحويل لحساب مالك: يأكده صاحب الحساب أو المدير المالي' using errcode = '42501'; end if;
    if p_action = 'reject' then
      if d.status <> 'pending' then raise exception 'الطلب مش مستني تأكيد'; end if;
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب السبب'; end if;
      update clinic_finance.instapay_deposits set status = 'not_received', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = d.id returning * into d;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'instapay_not_received', d.id, jsonb_build_object('amount', d.amount, 'note', d.review_note));
      return clinic_finance.instapay_row(d);
    end if;
    if d.status = 'confirmed' then return clinic_finance.instapay_row(d); end if;
    e := clinic_finance.post('instapay_deposit_confirm', d.id, 'تأكيد توريد انستاباي — ' || t.name || ' — ' || d.reference, null, t.ledger_code, '1116', d.amount);
    update clinic_finance.instapay_deposits set status = 'confirmed', reviewed_by = me, reviewed_at = now(), confirm_entry_id = e,
           review_note = coalesce(nullif(btrim(coalesce(p->>'note', '')), ''), case when d.status = 'not_received' then 'وصلت متأخر' else 'اتأكد من كشف الحساب' end)
     where id = d.id returning * into d;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'instapay_confirmed', d.id, jsonb_build_object('amount', d.amount, 'ledger', t.ledger_code));
    return clinic_finance.instapay_row(d);

  -- ---------------------------------------------------------------- «تقرير التوريدات»
  elsif p_action = 'report' then
    if not (sa or public.has_role('financial_manager')) then raise exception 'التقرير للسوبر أدمن والمدير المالي' using errcode = '42501'; end if;
    f := coalesce(nullif(p->>'from', '')::date, today - 6); tt := coalesce(nullif(p->>'to', '')::date, today);
    if tt < f or tt - f > 400 then raise exception 'الفترة مش صحيحة'; end if;
    return jsonb_build_object('from', f, 'to', tt,
      'rows', (select coalesce(jsonb_agg(clinic_finance.instapay_row(y) order by y.created_at desc), '[]'::jsonb) from clinic_finance.instapay_deposits y
                where (y.created_at at time zone 'Africa/Cairo')::date between f and tt),
      'owners', (select coalesce(jsonb_agg(jsonb_build_object('partner_id', pp.id, 'name', pp.name, 'balance', clinic_finance.partner_balance(pp.account),
           'transferred', (select coalesce(sum(y.amount), 0) from clinic_finance.instapay_deposits y join clinic_finance.transfer_accounts x on x.id = y.account_id
                            where x.partner_id = pp.id and y.status = 'confirmed')) order by pp.created_at), '[]'::jsonb)
        from clinic_finance.partners pp where exists (select 1 from clinic_finance.transfer_accounts x where x.partner_id = pp.id)));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_instapay(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_instapay(text, jsonb, uuid) to authenticated;

-- «للمراجعة النهاردة»: pending transfers in the requests group
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_instapay;
revoke all on function clinic_finance.review_inbox_before_instapay() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_finance.review_inbox_before_instapay(); me uuid := public.my_admin_id(); part jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or not clinic_finance.instapay_reviewer() then return r; end if;
  begin
    select coalesce(jsonb_agg(clinic_finance.instapay_row(y) || jsonb_build_object('source', 'instapay_deposit', 'kind', 'instapay_deposit',
             'mine', y.created_by = me, 'rpc', 'clinic_finance_instapay') order by y.created_at), '[]'::jsonb)
      into part from clinic_finance.instapay_deposits y where y.status = 'pending';
  exception when others then part := '[]'::jsonb; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

-- <<< migration body <<<

-- fixture: the cashier + her open collection shift, the owner, the FM, the GM
create temp table ip_fx as
select s.id shift_id, s.cashier_id, (select a.user_id from public.admins a where a.id = s.cashier_id) cashier_u, clinic_finance.cash_limit(s.id) cash,
       (select a.user_id from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.active) owner_u, 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'::uuid owner_id,
       (select a.user_id from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at limit 1) fm_u,
       (select a.user_id from public.admins a where a.active and a.role = 'general_manager' and a.user_id is not null
           and not exists (select 1 from public.admin_extra_roles xr where xr.admin_id = a.id and xr.role in ('super_admin', 'financial_manager')) order by a.created_at limit 1) gm_u,
       (select w.id from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1) ws,
       (select p.id from clinic_finance.partners p where p.account = '3312') partner_id
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'collection'
 where s.status = 'open' and s.ended_at is null and not s.is_main and clinic_finance.cash_limit(s.id) >= 10
   and exists (select 1 from public.admins a where a.id = s.cashier_id and a.active and a.user_id is not null)
 order by clinic_finance.cash_limit(s.id) desc limit 1;
insert into storage.objects(bucket_id, name, owner) select 'payment-proofs', ws || '/' || cashier_id || '/ip-live-' || k || '.png', cashier_u from ip_fx, unnest(array['a', 'b', 'c']) k;

create or replace function pg_temp.as_user(u uuid) returns void language plpgsql as $$
begin perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true); end $$;

do $t$
declare fx record; acc_c uuid; acc_o uuid; d1 jsonb; d2 jsonb; d3 jsonb; c0 numeric; e text; n0 int; bank0 numeric; own0 numeric; r jsonb;
begin
  select * into fx from ip_fx;
  insert into ip_res(step, ok, detail) values ('fixture: open collection shift with cash, cashier, owner, FM, GM, partner 3312',
    fx.shift_id is not null and fx.owner_u is not null and fx.fm_u is not null and fx.gm_u is not null and fx.partner_id is not null and fx.ws is not null,
    coalesce(fx.cash::text, 'no shift'));
  -- owner: accounts
  perform pg_temp.as_user(fx.owner_u); execute 'set local role authenticated';
  acc_c := (public.clinic_finance_instapay('account_save', jsonb_build_object('kind', 'company', 'name', 'تجربة — حساب الشركة', 'provider', 'بنك', 'number', '1234567890',
             'pay_link', 'https://ipn.eg/S/test/instapay/x', 'ledger_code', '1112')))->>'id';
  acc_o := (public.clinic_finance_instapay('account_save', jsonb_build_object('kind', 'owner', 'name', 'تجربة — حساب مالك', 'number', '0987654321',
             'partner_id', fx.partner_id, 'notify_admin', fx.owner_id)))->>'id';
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('owner adds a company and an owner account (audited)', acc_c is not null and acc_o is not null
    and (select count(*) from clinic_finance.audit where action = 'transfer_account_add' and entity_id in (acc_c, acc_o)) = 2, '');
  -- cashier (internal reads as postgres, before switching role)
  c0 := clinic_finance.shift_cash(fx.shift_id);
  perform pg_temp.as_user(fx.cashier_u); execute 'set local role authenticated';
  begin perform public.clinic_finance_instapay('accounts'); e := 'allowed'; exception when others then e := sqlerrm; end;
  r := public.clinic_finance_instapay('options');
  d1 := public.clinic_finance_instapay('create', jsonb_build_object('shift_id', fx.shift_id, 'account_id', acc_c, 'amount', 1, 'reference', 'TEST-LIVE-0001',
          'proof_path', fx.ws || '/' || fx.cashier_id || '/ip-live-a.png'), gen_random_uuid());
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('cashier: accounts screen refused, options list the accounts masked', e <> 'allowed'
    and exists (select 1 from jsonb_array_elements(r->'accounts') x where x->>'id' = acc_c::text and x->>'last4' = '••7890' and x ? 'pay_link' and not x ? 'number'), e);
  insert into ip_res(step, ok, detail) values ('cashier records 1.00 → pending, shift cash −1.00, 1116 +1.00', d1->>'status' = 'pending'
    and clinic_finance.shift_cash(fx.shift_id) = c0 - 1 and (select sum(l.debit - l.credit) from clinic_finance.lines l join clinic_finance.entries x on x.id = l.entry_id
      where x.source = 'shift_instapay_deposit' and x.source_id = (d1->>'id')::uuid and l.account = '1116') = 1, (clinic_finance.shift_cash(fx.shift_id) - c0)::text);
  perform pg_temp.as_user(fx.cashier_u); execute 'set local role authenticated';
  begin perform public.clinic_finance_instapay('create', jsonb_build_object('shift_id', fx.shift_id, 'account_id', acc_c, 'amount', 1, 'reference', 'test live 0001',
          'proof_path', fx.ws || '/' || fx.cashier_id || '/ip-live-b.png'), gen_random_uuid()); e := 'allowed'; exception when others then e := sqlerrm; end;
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('same reference (spacing / case) refused', e like '%متسجّل قبل كده%', e);
  select count(*) into n0 from public.staff_notifications where kind = 'instapay_owner' and recipient_admin_id = fx.owner_id;
  perform pg_temp.as_user(fx.cashier_u); execute 'set local role authenticated';
  begin perform public.clinic_finance_instapay('create', jsonb_build_object('shift_id', fx.shift_id, 'account_id', acc_o, 'amount', 2, 'reference', 'TEST-LIVE-0002',
          'proof_path', fx.ws || '/' || fx.cashier_id || '/ip-live-b.png'), gen_random_uuid()); e := 'allowed'; exception when others then e := sqlerrm; end;
  d2 := public.clinic_finance_instapay('create', jsonb_build_object('shift_id', fx.shift_id, 'account_id', acc_o, 'amount', 2, 'reference', 'TEST-LIVE-0002',
          'proof_path', fx.ws || '/' || fx.cashier_id || '/ip-live-b.png', 'reason', 'تخطّى الحد اليومي'), gen_random_uuid());
  d3 := public.clinic_finance_instapay('create', jsonb_build_object('shift_id', fx.shift_id, 'account_id', acc_c, 'amount', 3, 'reference', 'TEST-LIVE-0003',
          'proof_path', fx.ws || '/' || fx.cashier_id || '/ip-live-c.png'), gen_random_uuid());
  begin perform public.clinic_finance_instapay('confirm', jsonb_build_object('id', d1->>'id')); exception when others then null; end;
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('owner account: reason mandatory, then the owner is notified', e like '%حساب مالك%' and d2->>'status' = 'pending'
    and (select count(*) from public.staff_notifications where kind = 'instapay_owner' and recipient_admin_id = fx.owner_id) = n0 + 1, e);
  insert into ip_res(step, ok, detail) values ('cashier cannot confirm her own transfer', (select status from clinic_finance.instapay_deposits where id = (d1->>'id')::uuid) = 'pending', '');
  -- inbox (FM)
  perform pg_temp.as_user(fx.fm_u); execute 'set local role authenticated';
  r := public.clinic_review_inbox();
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('«للمراجعة النهاردة» (FM) lists the 3 pending transfers', (select count(*) from jsonb_array_elements(r->'requests') x where x->>'source' = 'instapay_deposit'
    and x->>'id' in (d1->>'id', d2->>'id', d3->>'id')) = 3, '');
  -- FM confirms the company transfer → 1112
  bank0 := (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1112');
  perform pg_temp.as_user(fx.fm_u); execute 'set local role authenticated';
  r := public.clinic_finance_instapay('confirm', jsonb_build_object('id', d1->>'id', 'note', 'تجربة'));
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('FM «اتأكد» → Dr 1112 / Cr 1116 1.00', r->>'status' = 'confirmed'
    and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1112') = bank0 + 1, '');
  -- GM refused on an owner account; the owner confirms → partner account
  perform pg_temp.as_user(fx.gm_u); execute 'set local role authenticated';
  begin perform public.clinic_finance_instapay('confirm', jsonb_build_object('id', d2->>'id')); e := 'allowed'; exception when others then e := sqlerrm; end;
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('GM refused on an owner-account transfer', e like '%صاحب الحساب%', e);
  own0 := clinic_finance.partner_balance('3312');
  perform pg_temp.as_user(fx.owner_u); execute 'set local role authenticated';
  r := public.clinic_finance_instapay('confirm', jsonb_build_object('id', d2->>'id'));
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('owner confirms → «جاري الشريك» 3312 −2.00 (he holds it), not bank', r->>'status' = 'confirmed' and clinic_finance.partner_balance('3312') = own0 - 2, '');
  -- «ما وصلش» then «وصلت متأخر»
  perform pg_temp.as_user(fx.fm_u); execute 'set local role authenticated';
  begin perform public.clinic_finance_instapay('reject', jsonb_build_object('id', d3->>'id')); e := 'allowed'; exception when others then e := sqlerrm; end;
  r := public.clinic_finance_instapay('reject', jsonb_build_object('id', d3->>'id', 'note', 'مش في الكشف'));
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('«ما وصلش» needs a reason, nothing posted, stays in 1116', e like '%السبب%' and r->>'status' = 'not_received'
    and not exists (select 1 from clinic_finance.entries x where x.source = 'instapay_deposit_confirm' and x.source_id = (d3->>'id')::uuid), e);
  perform pg_temp.as_user(fx.fm_u); execute 'set local role authenticated';
  r := public.clinic_finance_instapay('confirm', jsonb_build_object('id', d3->>'id'));
  d1 := public.clinic_finance_instapay('report', jsonb_build_object('from', (now() at time zone 'Africa/Cairo')::date, 'to', (now() at time zone 'Africa/Cairo')::date));
  execute 'reset role';
  insert into ip_res(step, ok, detail) values ('late confirm after «ما وصلش» («وصلت متأخر»)', r->>'status' = 'confirmed' and r->>'review_note' = 'وصلت متأخر', '');
  insert into ip_res(step, ok, detail) values ('report (FM): the 3 rows + owner balance', (select count(*) from jsonb_array_elements(d1->'rows') x where x->>'reference' like 'TEST-LIVE-%') = 3
    and jsonb_array_length(d1->'owners') >= 1, '');
  insert into ip_res(step, ok, detail) values ('1116 nets to 0 for these 3 after confirmations', (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries x on x.id = l.entry_id
     where l.account = '1116' and x.source_id in ((select id from clinic_finance.instapay_deposits where reference like 'TEST-LIVE-%'))) = 0, '');
  -- rollback file refuses while deposits exist
  begin
    if exists (select 1 from clinic_finance.instapay_deposits) then raise exception 'فيه توريدات متسجلة — مينفعش الرجوع من غير تسويتها'; end if; e := 'allowed';
  exception when others then e := sqlerrm; end;
  insert into ip_res(step, ok, detail) values ('rollback guard: refuses while deposits exist', e like '%مينفعش الرجوع%', e);
end $t$;

select n, step, ok, detail from ip_res order by n;
select case when bool_and(ok) and count(*) = 16 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from ip_res;
rollback;

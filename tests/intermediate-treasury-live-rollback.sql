-- Live dry-run for 20261206600000_intermediate_treasury.sql («الخزينة الوسيطة» — خزينة مريم) — self-contained: the migration body
-- verbatim (without begin/commit), then the full cycle with REAL roles (Mariam = the register's accountant cashier, the financial manager,
-- the general manager, the owner) + a TEMPORARY plain accountant inserted inside the transaction, then ROLLBACK. Nothing stays: the
-- fixture cash, requests, payouts, deposit, reminders and notifications are all rolled back; no WhatsApp number is set, so nothing is queued.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206600000 body (verbatim, without begin/commit) =====
-- «الخزينة الوسيطة» — خزينة مريم (owner 2026-12-06 in main chat 7: «محمود والمدير العام وأنا بس، ونفّذ خزينة مريم»; mockup
-- docs/ui-references/mockups/mariam-intermediate-treasury.html @f08ac3a5 + the owner's answers relayed by main chat 7).
--   * Mariam's register («خزينة مريم — الحسابات», account 0102010201) STAYS a collection register under the ONE main treasury. It becomes
--     an «intermediate» register (new table clinic_finance.intermediate_registers). Receiving needs nothing new: every sub-drawer hands its
--     cash daily with the existing peer handover («سلّم كاش لزميل» → «استلمت»), and Mariam keeps her shift open.
--   * Payouts from it — ONLY three kinds, each through its EXISTING request + review path (nothing new moves money by itself):
--       doctors      : the accounting doctor payout (public.clinic_finance_doctor_command 'payout' / 'payout_review'), method cash,
--                      shift = Mariam's own open intermediate shift.
--       electricity  : the general expense request (kind 'general_expense', category 'electricity', method cash) on that shift.
--       platforms    : «طلب سداد» of a booking platform (public.clinic_finance_month_end 'settle_request', method cash) with
--                      shift_id = that shift — still capped by the platform's APPROVED «مراجعة الفترة» balance.
--     No fixed cap per payout or per week: the only cap is the proven cash of the shift (the existing post() check). Approval: the
--     existing reviews are already FM / GM / super admin and never the requester; the narrow exemption below re-checks both at posting.
--     Every other payout from that register (supplier, lab, %, petty, refunds…) stays refused exactly as today.
--   * Alert only (no block): a payout request on an intermediate shift above alert_amount (default 10,000, owner-editable) notifies
--     the approvers on the dashboard.
--   * Bank deposit = the existing «توريد كاش الوردية» (instapay_deposits) + a method: انستاباي / إيداع نقدي في البنك (deposit slip
--     number + slip photo; company bank account only). Deposits from an intermediate register are confirmed («اتأكد» / «ما وصلش»)
--     ONLY by FM / GM / super admin (not an accountant), never by the sender.
--   * Reminders: Tuesday (drawer float summary) and Wednesday (intermediate review: cash, receipts, payouts, deposits awaiting
--     confirmation; undeposited cash → hand to the main) to the register's reviewers (Mahmoud) and its cashier (Mariam): dashboard
--     notification + WhatsApp through the EXISTING outbox (public.whatsapp_outbox_enqueue → swnw agent). Nothing is called «sent»
--     unless the outbox row is acked 'sent'. Free text needs the person's own WhatsApp message in the last 24h (Meta rule); otherwise
--     an approved template set by the super admin is used, else the failure is shown.
-- Narrow exemptions (same shape as drawer_payout / float_refill): clinic_finance.post (register direction) and cash_line_guard skip ONLY
-- when clinic_finance.intermediate_pay_ok(): an open intermediate shift, the poster is FM / GM / super admin, and the source row is that
-- shift's own PENDING cash doctor payout / electricity general expense / platform settlement, not created by the poster, same amount.
-- Request creation: register_direction('pay') is skipped only for the cashier's own open intermediate shift and only for those kinds.
-- Nothing removed. In-place anchor patches with saved defs. Rollback: supabase/rollbacks/20261206600000_intermediate_treasury.rollback.sql
-- Live dry-run (ROLLBACK): tests/intermediate-treasury-live-rollback.sql

do $$ begin
  if to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null or to_regprocedure('clinic_finance.cash_line_guard()') is null
     or to_regprocedure('clinic_finance.doctor_command_before_departments(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.request_base(jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_month_end(text,jsonb)') is null or to_regprocedure('public.clinic_finance_instapay(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.instapay_row(clinic_finance.instapay_deposits)') is null or to_regclass('clinic_finance.drawer_floats') is null
     or to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.month_end_settlements') is null
     or to_regprocedure('public.whatsapp_outbox_enqueue(text,text,uuid,text,text,text)') is null or to_regclass('public.staff_notifications') is null
     or to_regprocedure('clinic_finance.float_balance(uuid)') is null then raise exception 'المكونات المطلوبة مش موجودة'; end if;
  if to_regclass('clinic_finance.intermediate_registers') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.intermediate_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.intermediate_saved_defs from public, anon, authenticated;
insert into clinic_finance.intermediate_saved_defs(name, def) values
  ('post', pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)),
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('doctor_command_before_departments', pg_get_functiondef('clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'::regprocedure)),
  ('request_base', pg_get_functiondef('clinic_finance.request_base(jsonb,uuid)'::regprocedure)),
  ('clinic_finance_month_end', pg_get_functiondef('public.clinic_finance_month_end(text,jsonb)'::regprocedure)),
  ('clinic_finance_instapay', pg_get_functiondef('public.clinic_finance_instapay(text,jsonb,uuid)'::regprocedure)),
  ('instapay_row', pg_get_functiondef('clinic_finance.instapay_row(clinic_finance.instapay_deposits)'::regprocedure)),
  ('staff_notifications_kind_check', (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conname = 'staff_notifications_kind_check'
                                        and c.conrelid = 'public.staff_notifications'::regclass));

-- ------------------------------------------------------------------------------------------------------------------ tables
create table clinic_finance.intermediate_registers (
  register_id uuid primary key references clinic_finance.registers(id),
  alert_amount numeric(14,2) not null default 10000 check (alert_amount > 0 and alert_amount <= 10000000),
  reviewer_ids uuid[] not null default '{}',
  wa_template text check (wa_template is null or length(wa_template) between 1 and 120),
  wa_template_language text check (wa_template_language is null or length(wa_template_language) between 2 and 12),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz);
create table clinic_finance.intermediate_contacts (
  admin_id uuid primary key references public.admins(id),
  wa_id text not null check (wa_id ~ '^[0-9]{8,15}$'),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
create table clinic_finance.intermediate_reminders (
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null references clinic_finance.registers(id),
  kind text not null check (kind in ('float_tuesday', 'review_wednesday', 'alert')),
  for_date date not null,
  source_id uuid,
  message text not null,
  summary jsonb not null default '{}'::jsonb,
  recipients jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now());
create unique index intermediate_reminders_once on clinic_finance.intermediate_reminders
  (register_id, kind, for_date, coalesce(source_id, '00000000-0000-0000-0000-000000000000'::uuid));
alter table clinic_finance.intermediate_registers enable row level security;
alter table clinic_finance.intermediate_contacts enable row level security;
alter table clinic_finance.intermediate_reminders enable row level security;
revoke all on clinic_finance.intermediate_registers, clinic_finance.intermediate_contacts, clinic_finance.intermediate_reminders from public, anon, authenticated;

-- Mariam's register (created 2026-12-06 by scripts/sql/mariam-accounting-register-2026-12-06.apply.sql); reviewer = the financial manager.
do $$ declare n int; begin
  insert into clinic_finance.intermediate_registers(register_id, reviewer_ids)
  select r.id, array(select a.id from public.admins a where a.active and a.role = 'financial_manager' order by a.created_at)
    from clinic_finance.registers r
   where r.account_code = '0102010201' and r.assigned_to = '55b4f324-bb44-4890-9a4c-e5b4fcb1f750' and r.treasury_kind <> 'main';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'خزينة مريم (0102010201) مش موجودة أو مش متعيّنة لمريم — راجع'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------------------------ helpers
create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer
set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active
   where s.id = p_shift and not s.is_main
$$;
create function clinic_finance.intermediate_open_shift(p_shift uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select p_shift is not null and exists (select 1 from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active
                                           where s.id = p_shift and s.status = 'open' and s.ended_at is null and not s.is_main)
$$;
create function clinic_finance.intermediate_own_shift(p_shift uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select clinic_finance.intermediate_open_shift(p_shift) and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.cashier_id = public.my_admin_id())
$$;
create function clinic_finance.intermediate_approver() returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin'))
$$;
-- TRUE only while an FM / GM / super admin approves the shift's own pending cash payout of one of the three kinds (not their own request).
create function clinic_finance.intermediate_pay_ok(p_source text, p_id uuid, p_shift uuid, p_amount numeric) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(p_source in ('doctor_payment', 'general_expense', 'month_end_settlement') and p_id is not null
    and clinic_finance.intermediate_open_shift(p_shift) and clinic_finance.intermediate_approver()
    and case p_source
      when 'doctor_payment' then exists (select 1 from clinic_finance.doctor_payouts q where q.id = p_id and q.shift_id = p_shift and q.status = 'pending'
        and q.method = 'cash' and q.created_by is distinct from public.my_admin_id() and (p_amount is null or q.gross - q.withheld = p_amount))
      when 'general_expense' then exists (select 1 from clinic_finance.requests r where r.id = p_id and r.kind = 'general_expense' and r.shift_id = p_shift
        and r.status = 'pending' and r.payload->>'category' = 'electricity' and r.payload->>'method' = 'cash'
        and r.created_by is distinct from public.my_admin_id() and (p_amount is null or r.amount = p_amount))
      when 'month_end_settlement' then exists (select 1 from clinic_finance.month_end_settlements st where st.id = p_id and st.shift_id = p_shift
        and st.status = 'pending' and st.method = 'cash' and st.party = any (array['vezeeta', 'clinidu', 'akshef', 'kafaret'])
        and st.created_by is distinct from public.my_admin_id() and (p_amount is null or st.amount = p_amount))
      else false end, false)
$$;
revoke all on function clinic_finance.intermediate_register_of(uuid), clinic_finance.intermediate_open_shift(uuid), clinic_finance.intermediate_own_shift(uuid),
  clinic_finance.intermediate_approver(), clinic_finance.intermediate_pay_ok(text, uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ anchor patches
do $$
declare d text; n int;
  pairs text[][] := array[
    array['clinic_finance.post(text,uuid,text,uuid,text,text,numeric)',
          $a$and p_source<>'shift_expense'$a$,
          $b$and not clinic_finance.intermediate_pay_ok(p_source,p_source_id,p_shift,p_amount) and p_source<>'shift_expense'$b$],
    array['clinic_finance.cash_line_guard()',
          $a$and e.source<>'shift_expense'$a$,
          $b$and not clinic_finance.intermediate_pay_ok(e.source,e.source_id,e.shift_id,new.credit) and e.source<>'shift_expense'$b$],
    array['clinic_finance.doctor_command_before_departments(text,jsonb,uuid)',
          $a$perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');$a$,
          $b$if not clinic_finance.intermediate_own_shift((p_payload->>'shift_id')::uuid) then perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');end if;$b$],
    array['clinic_finance.request_base(jsonb,uuid)',
          $a$if s is not null and k in ('expense','refund','general_expense') then perform clinic_finance.register_direction(s,'pay');end if;$a$,
          $b$if s is not null and k in ('expense','refund','general_expense') and not (k='general_expense' and p_payload->>'category'='electricity' and p_payload->>'method'='cash' and clinic_finance.intermediate_own_shift(s)) then perform clinic_finance.register_direction(s,'pay');end if;$b$],
    array['public.clinic_finance_month_end(text,jsonb)',
          $a$select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;$a$,
          $b$if nullif(p->>'shift_id', '') is not null then
        if not clinic_finance.intermediate_own_shift((p->>'shift_id')::uuid) then raise exception 'السداد النقدي يا من الخزينة الرئيسية يا من خزينتك الوسيطة المفتوحة'; end if;
        sh := (p->>'shift_id')::uuid;
      else
      select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      end if;$b$],
    array['public.clinic_finance_instapay(text,jsonb,uuid)',
          $a$insert into clinic_finance.instapay_deposits(shift_id, account_id, amount, reference, ref_key, proof_path, reason, created_by, token)
    values (s.id, t.id, v_amount, btrim(p->>'reference'), v_key, v_path, v_reason, me, p_token) returning * into d;$a$,
          $b$if coalesce(p->>'method', 'instapay') not in ('instapay', 'bank_cash') then raise exception 'اختار طريقة التوريد'; end if;
    if p->>'method' = 'bank_cash' and (t.kind <> 'company' or t.ledger_code <> '1112') then raise exception 'الإيداع النقدي في البنك لحساب الشركة البنكي بس'; end if;
    insert into clinic_finance.instapay_deposits(shift_id, account_id, amount, reference, ref_key, proof_path, reason, created_by, token, method)
    values (s.id, t.id, v_amount, btrim(p->>'reference'), v_key, v_path, v_reason, me, p_token, coalesce(p->>'method', 'instapay')) returning * into d;$b$],
    array['public.clinic_finance_instapay(text,jsonb,uuid)',
          $a$e := clinic_finance.post('shift_instapay_deposit', d.id, 'توريد بانستاباي — ' || t.name$a$,
          $b$e := clinic_finance.post('shift_instapay_deposit', d.id, case when d.method = 'bank_cash' then 'إيداع نقدي في البنك — ' else 'توريد بانستاباي — ' end || t.name$b$],
    array['public.clinic_finance_instapay(text,jsonb,uuid)',
          $a$if d.created_by = me then raise exception 'مينفعش تأكد تحويل إنت اللي عامله؛ لازم حد تاني'; end if;$a$,
          $b$if d.created_by = me then raise exception 'مينفعش تأكد تحويل إنت اللي عامله؛ لازم حد تاني'; end if;
    if clinic_finance.intermediate_register_of(d.shift_id) is not null and not clinic_finance.intermediate_approver() then
      raise exception 'توريدات الخزينة الوسيطة يأكدها المدير المالي أو المدير العام أو المالك بس' using errcode = '42501'; end if;$b$]];
  i int; sig text; prev text := '';
begin
  -- clinic_finance.instapay_deposits.method is needed by the instapay patch before it compiles
  alter table clinic_finance.instapay_deposits add column method text not null default 'instapay' check (method in ('instapay', 'bank_cash'));
  for i in 1 .. array_length(pairs, 1) loop
    sig := pairs[i][1];
    d := pg_get_functiondef(sig::regprocedure);
    n := (length(d) - length(replace(d, pairs[i][2], ''))) / length(pairs[i][2]);
    if n <> 1 then raise exception 'نقطة الربط في % اتغيّرت (لقيتها % مرة، md5 %)', sig, n, md5(d); end if;
    execute replace(d, pairs[i][2], pairs[i][3]);
  end loop;
end $$;

-- instapay_row: + method, manager_only (intermediate register), can_confirm for the caller (the review screens hide «اتأكد» otherwise)
create or replace function clinic_finance.instapay_row(d clinic_finance.instapay_deposits) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', d.id, 'at', d.created_at, 'amount', d.amount, 'reference', d.reference, 'proof_path', d.proof_path, 'reason', d.reason,
    'status', d.status, 'shift_id', d.shift_id, 'review_note', d.review_note, 'reviewed_at', d.reviewed_at,
    'by', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = d.created_by),
    'by_id', d.created_by, 'reviewed_by', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = d.reviewed_by),
    'register', (select r.name from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = d.shift_id),
    'account', t.name, 'account_kind', t.kind, 'account_id', t.id, 'last4', clinic_finance.instapay_mask(coalesce(nullif(t.number, ''), t.ipa)),
    'owner', (select p.name from clinic_finance.partners p where p.id = t.partner_id),
    'method', d.method, 'manager_only', clinic_finance.intermediate_register_of(d.shift_id) is not null,
    'can_confirm', d.created_by is distinct from public.my_admin_id()
                   and (clinic_finance.intermediate_register_of(d.shift_id) is null or clinic_finance.intermediate_approver()))
  from clinic_finance.transfer_accounts t where t.id = d.account_id
$$;
revoke all on function clinic_finance.instapay_row(clinic_finance.instapay_deposits) from public, anon, authenticated;

-- two more notification kinds (rebuilt from the saved live list, nothing dropped)
do $$
declare d text := (select def from clinic_finance.intermediate_saved_defs where name = 'staff_notifications_kind_check');
begin
  if d is null or position('''instapay_owner''::text' in d) = 0 then raise exception 'قيد أنواع الإشعارات اتغيّر — راجع'; end if;
  alter table public.staff_notifications drop constraint staff_notifications_kind_check;
  execute 'alter table public.staff_notifications add constraint staff_notifications_kind_check '
    || replace(d, '''instapay_owner''::text', '''instapay_owner''::text, ''treasury_reminder''::text, ''treasury_alert''::text');
end $$;

-- ------------------------------------------------------------------------------------------------------------------ alert (no block)
create function clinic_finance.intermediate_approver_ids() returns setof uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select a.id from public.admins a
   where a.active and coalesce(a.name, '') <> 'Admin Test'
     and (a.role in ('financial_manager', 'general_manager', 'super_admin')
          or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('financial_manager', 'general_manager')))
$$;
create function clinic_finance.intermediate_alert() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare reg uuid; lim numeric; amt numeric; what text; msg text;
begin
  if new.shift_id is null or not clinic_finance.intermediate_open_shift(new.shift_id) then return new; end if;
  if tg_table_name = 'doctor_payouts' then
    if new.method <> 'cash' then return new; end if; amt := new.gross - new.withheld; what := 'صرف لطبيب';
  elsif tg_table_name = 'requests' then
    amt := new.amount; what := case when new.kind = 'general_expense' and new.payload->>'category' = 'electricity' then 'كهربا' else 'طلب صرف' end;
  else
    if new.method <> 'cash' then return new; end if; amt := new.amount; what := 'سداد منصة';
  end if;
  reg := clinic_finance.intermediate_register_of(new.shift_id);
  select alert_amount into lim from clinic_finance.intermediate_registers where register_id = reg;
  if lim is null or amt is null or amt <= lim then return new; end if;
  msg := left('تنبيه: طلب ' || what || ' من ' || (select r.name from clinic_finance.registers r where r.id = reg) || ' بمبلغ '
    || to_char(amt, 'FM999,999,990.00') || ' ج — أكبر من ' || to_char(lim, 'FM999,999,990') || ' ج. مستني اعتمادك.', 200);
  insert into public.staff_notifications(recipient_admin_id, kind, title)
  select x, 'treasury_alert', msg from clinic_finance.intermediate_approver_ids() x where x is distinct from new.created_by;
  insert into clinic_finance.intermediate_reminders(register_id, kind, for_date, source_id, message, summary, recipients)
  values (reg, 'alert', (now() at time zone 'Africa/Cairo')::date, new.id, msg, jsonb_build_object('amount', amt, 'limit', lim, 'what', what),
          (select coalesce(jsonb_agg(jsonb_build_object('admin_id', x, 'dashboard', true)), '[]'::jsonb) from clinic_finance.intermediate_approver_ids() x where x is distinct from new.created_by))
  on conflict do nothing;
  return new;
end $$;
revoke all on function clinic_finance.intermediate_approver_ids(), clinic_finance.intermediate_alert() from public, anon, authenticated;
create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_alert();
create trigger intermediate_alert_request after insert on clinic_finance.requests for each row execute function clinic_finance.intermediate_alert();
create trigger intermediate_alert_settlement after insert on clinic_finance.month_end_settlements for each row execute function clinic_finance.intermediate_alert();

-- ------------------------------------------------------------------------------------------------------------------ week summary
create function clinic_finance.intermediate_week(p_register uuid, p_from date, p_to date) returns jsonb language sql stable security definer
set search_path = pg_catalog, public as $$
  with sh as (select s.id from clinic_finance.shifts s where s.register_id = p_register),
  mv as (
    select e.source, l.debit, l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
     where e.shift_id in (select id from sh) and clinic_finance.is_cash_account(l.account)
       and (e.created_at at time zone 'Africa/Cairo')::date between p_from and p_to)
  select jsonb_build_object('from', p_from, 'to', p_to,
    'cash', (select coalesce(sum(clinic_finance.cash_limit(s.id)), 0) from clinic_finance.shifts s where s.register_id = p_register and s.status = 'open'),
    'received', (select coalesce(sum(h.amount), 0) from clinic_finance.peer_handovers h where h.to_shift in (select id from sh) and h.status = 'accepted'
                   and (h.decided_at at time zone 'Africa/Cairo')::date between p_from and p_to),
    'received_count', (select count(*) from clinic_finance.peer_handovers h where h.to_shift in (select id from sh) and h.status = 'accepted'
                   and (h.decided_at at time zone 'Africa/Cairo')::date between p_from and p_to),
    'waiting_count', (select count(*) from clinic_finance.peer_handovers h where h.to_shift in (select id from sh) and h.status = 'pending'),
    'waiting', (select coalesce(sum(h.amount), 0) from clinic_finance.peer_handovers h where h.to_shift in (select id from sh) and h.status = 'pending'),
    'doctors', (select coalesce(sum(credit), 0) from mv where source = 'doctor_payment'),
    'electricity', (select coalesce(sum(credit), 0) from mv where source = 'general_expense'),
    'platforms', (select coalesce(sum(credit), 0) from mv where source = 'month_end_settlement'),
    'deposited', (select coalesce(sum(credit), 0) from mv where source = 'shift_instapay_deposit'),
    'to_main', (select coalesce(sum(credit), 0) from mv where source = 'treasury_transfer_out'),
    'deposits_pending', (select coalesce(sum(d.amount), 0) from clinic_finance.instapay_deposits d where d.shift_id in (select id from sh) and d.status = 'pending'),
    'deposits_not_received', (select coalesce(sum(d.amount), 0) from clinic_finance.instapay_deposits d where d.shift_id in (select id from sh) and d.status = 'not_received'),
    'approvals_waiting', (select count(*) from clinic_finance.doctor_payouts q where q.shift_id in (select id from sh) and q.status = 'pending')
                       + (select count(*) from clinic_finance.requests r where r.shift_id in (select id from sh) and r.status = 'pending')
                       + (select count(*) from clinic_finance.month_end_settlements st where st.shift_id in (select id from sh) and st.status = 'pending'))
$$;
revoke all on function clinic_finance.intermediate_week(uuid, date, date) from public, anon, authenticated;

create function clinic_finance.intermediate_money(p numeric) returns text language sql immutable set search_path = pg_catalog as $$
  select to_char(coalesce(p, 0), 'FM999,999,990.##') || ' ج'
$$;
revoke all on function clinic_finance.intermediate_money(numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ reminders
-- Called by pg_cron (Tuesday / Wednesday). One row per register + kind + day (a second run the same day does nothing).
create function clinic_finance.intermediate_remind(p_kind text, p_day date default null) returns jsonb language plpgsql security definer
set search_path = pg_catalog, public as $$
declare day date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); i clinic_finance.intermediate_registers%rowtype; g clinic_finance.registers%rowtype;
  w jsonb; msg text; recips jsonb; rid uuid; who uuid; wa text; res jsonb; out jsonb := '[]'::jsonb; f record; fb numeric; spent numeric; nspent int; pend numeric;
begin
  if p_kind not in ('float_tuesday', 'review_wednesday') then raise exception 'نوع التذكير غير معروف'; end if;
  for i in select * from clinic_finance.intermediate_registers where active loop
    select * into g from clinic_finance.registers where id = i.register_id;
    if p_kind = 'review_wednesday' then
      w := clinic_finance.intermediate_week(i.register_id, day - 6, day);
      msg := 'تذكير من داشبورد سونو — مراجعة ' || g.name || ' النهارده الأربعاء: في الخزينة ' || clinic_finance.intermediate_money((w->>'cash')::numeric)
        || '، استلمت الأسبوع ده ' || clinic_finance.intermediate_money((w->>'received')::numeric) || ' (' || (w->>'received_count') || ' تسليم)'
        || '، اتصرف ' || clinic_finance.intermediate_money((w->>'doctors')::numeric + (w->>'electricity')::numeric + (w->>'platforms')::numeric)
        || '، وتوريدات بنك مستنية تأكيد ' || clinic_finance.intermediate_money((w->>'deposits_pending')::numeric)
        || '. اعدّوا الخزينة، وأي كاش ما اتورّدش للبنك يتسلّم للرئيسية.';
    else
      w := '{}'::jsonb; msg := 'تذكير من داشبورد سونو — ملخص عهدة الدرج:';
      for f in select * from clinic_finance.drawer_floats where active order by created_at loop
        fb := clinic_finance.float_balance(f.id);
        select coalesce(sum(amount), 0), count(*) into spent, nspent from clinic_finance.float_moves
         where float_id = f.id and kind = 'spend' and status <> 'rejected' and (created_at at time zone 'Africa/Cairo')::date between day - 6 and day;
        select coalesce(sum(amount), 0) into pend from clinic_finance.float_moves where float_id = f.id and kind = 'refill' and status in ('pending', 'approved');
        w := w || jsonb_build_object(f.id::text, jsonb_build_object('name', f.name, 'balance', fb, 'target', f.target, 'spent', spent, 'spent_count', nspent, 'refill_pending', pend));
        msg := msg || ' ' || f.name || ': الرصيد ' || clinic_finance.intermediate_money(fb) || ' من ' || clinic_finance.intermediate_money(f.target)
          || '، اتصرف الأسبوع ده ' || clinic_finance.intermediate_money(spent) || ' في ' || nspent || ' صرفة، مستني تعويض ' || clinic_finance.intermediate_money(pend) || '.';
      end loop;
    end if;
    begin
      insert into clinic_finance.intermediate_reminders(register_id, kind, for_date, message, summary)
      values (i.register_id, p_kind, day, msg, w) returning id into rid;
    exception when unique_violation then continue; end;
    recips := '[]'::jsonb;
    for who in select distinct x from unnest(i.reviewer_ids || g.assigned_to) x where x is not null
                 and exists (select 1 from public.admins a where a.id = x and a.active) loop
      insert into public.staff_notifications(recipient_admin_id, kind, title) values (who, 'treasury_reminder', left(msg, 200));
      select c.wa_id into wa from clinic_finance.intermediate_contacts c where c.admin_id = who;
      res := null;
      if wa is null then
        res := jsonb_build_object('ok', false, 'error', 'NO_NUMBER', 'message', 'مفيش رقم واتساب متسجّل');
      else
        begin
          res := public.whatsapp_outbox_enqueue('send', 'whatsapp:' || wa, null, msg, null, null);
          if not coalesce((res->>'ok')::boolean, false) and res->>'error' = 'WINDOW_CLOSED' and i.wa_template is not null then
            res := public.whatsapp_outbox_enqueue('template', 'whatsapp:' || wa, null, null, i.wa_template, coalesce(i.wa_template_language, 'ar'));
          end if;
        exception when others then res := jsonb_build_object('ok', false, 'error', 'ENQUEUE_FAILED', 'message', left(sqlerrm, 200)); end;
      end if;
      recips := recips || jsonb_build_object('admin_id', who, 'dashboard', true, 'wa', res);
    end loop;
    update clinic_finance.intermediate_reminders set recipients = recips where id = rid;
    out := out || jsonb_build_object('register_id', i.register_id, 'reminder_id', rid);
  end loop;
  return out;
end $$;
revoke all on function clinic_finance.intermediate_remind(text, date) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ the screen
create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); sa boolean := public.has_role('super_admin'); appr boolean := clinic_finance.intermediate_approver();
  i clinic_finance.intermediate_registers%rowtype; g clinic_finance.registers%rowtype; sh clinic_finance.shifts%rowtype; today date := (now() at time zone 'Africa/Cairo')::date;
  f date; t date; v numeric; ct jsonb; old jsonb; ws date;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  select x.* into i from clinic_finance.intermediate_registers x join clinic_finance.registers r on r.id = x.register_id
   where x.active and (nullif(p->>'register_id', '') is null or x.register_id = (p->>'register_id')::uuid)
   order by (r.assigned_to = me) desc, x.created_at limit 1;
  if not found then raise exception 'مفيش خزينة وسيطة متعرّفة'; end if;
  select * into g from clinic_finance.registers where id = i.register_id;
  if not (appr or g.assigned_to = me) then raise exception 'الخزينة الوسيطة لأمينتها والمدير المالي والمدير العام والمالك بس' using errcode = '42501'; end if;
  select * into sh from clinic_finance.shifts where register_id = g.id and status = 'open' and ended_at is null and not is_main order by opened_at desc limit 1;
  ws := today - ((extract(isodow from today)::int + 1) % 7);   -- the week starts Saturday

  if p_action = 'status' then
    return jsonb_build_object(
      'register', jsonb_build_object('id', g.id, 'name', g.name, 'cashier_id', g.assigned_to, 'cashier', (select name from public.admins where id = g.assigned_to)),
      'me', jsonb_build_object('id', me, 'approver', appr, 'cashier', g.assigned_to = me, 'super', sa),
      'shift', case when sh.id is null then null else jsonb_build_object('id', sh.id, 'opened_at', sh.opened_at, 'cash', clinic_finance.cash_limit(sh.id), 'mine', sh.cashier_id = me) end,
      'alert_amount', i.alert_amount,
      'week', clinic_finance.intermediate_week(g.id, ws, today),
      'receipts', (select coalesce(jsonb_agg(clinic_finance.peer_json(h) order by h.created_at desc), '[]'::jsonb) from (
          select h.* from clinic_finance.peer_handovers h join clinic_finance.shifts s on s.id = h.to_shift
           where s.register_id = g.id order by h.created_at desc limit 30) h),
      'payouts', (select coalesce(jsonb_agg(x order by (x->>'at')::timestamptz desc), '[]'::jsonb) from (
          (select jsonb_build_object('kind', 'doctor', 'id', q.id, 'at', q.created_at, 'amount', q.gross - q.withheld, 'status', q.status, 'details', q.reference,
                  'by', (select name from public.admins where id = q.created_by), 'reviewed_by', (select name from public.admins where id = q.reviewed_by),
                  'over_alert', q.gross - q.withheld > i.alert_amount) x
             from clinic_finance.doctor_payouts q join clinic_finance.shifts s on s.id = q.shift_id where s.register_id = g.id and q.method = 'cash'
            order by q.created_at desc limit 30)
          union all
          (select jsonb_build_object('kind', case when r.kind = 'general_expense' and r.payload->>'category' = 'electricity' then 'electricity' else r.kind end,
                  'id', r.id, 'at', r.created_at, 'amount', r.amount, 'status', r.status, 'details', r.reason,
                  'by', (select name from public.admins where id = r.created_by), 'reviewed_by', (select name from public.admins where id = r.reviewed_by),
                  'over_alert', r.amount > i.alert_amount)
             from clinic_finance.requests r join clinic_finance.shifts s on s.id = r.shift_id where s.register_id = g.id
            order by r.created_at desc limit 30)
          union all
          (select jsonb_build_object('kind', 'platform', 'id', st.id, 'at', st.created_at, 'amount', st.amount, 'status', st.status,
                  'details', coalesce((select pp.name from clinic_finance.month_end_parties pp where pp.key = st.party), st.party) || ' — ' || st.reference,
                  'by', (select name from public.admins where id = st.created_by), 'reviewed_by', (select name from public.admins where id = st.reviewed_by),
                  'over_alert', st.amount > i.alert_amount)
             from clinic_finance.month_end_settlements st join clinic_finance.shifts s on s.id = st.shift_id where s.register_id = g.id and st.method = 'cash'
            order by st.created_at desc limit 30)) z),
      'deposits', (select coalesce(jsonb_agg(clinic_finance.instapay_row(d) order by d.created_at desc), '[]'::jsonb) from (
          select d.* from clinic_finance.instapay_deposits d join clinic_finance.shifts s on s.id = d.shift_id where s.register_id = g.id order by d.created_at desc limit 30) d),
      'reminders', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'for_date', m.for_date, 'message', m.message, 'at', m.created_at,
           'recipients', (select coalesce(jsonb_agg(jsonb_build_object('name', (select name from public.admins where id = (e->>'admin_id')::uuid),
               'dashboard', coalesce((e->>'dashboard')::boolean, false),
               'wa_status', case when e->'wa' is null then null
                                 when not coalesce((e->'wa'->>'ok')::boolean, false) then 'failed'
                                 else coalesce((select o.status from ops_private.whatsapp_outbox o where o.id = (e->'wa'->>'id')::uuid), 'unknown') end,
               'wa_error', coalesce(e->'wa'->>'message', e->'wa'->>'error',
                                    (select o.error from ops_private.whatsapp_outbox o where o.id = nullif(e->'wa'->>'id', '')::uuid)))), '[]'::jsonb)
             from jsonb_array_elements(m.recipients) e)) order by m.created_at desc), '[]'::jsonb)
        from (select * from clinic_finance.intermediate_reminders where register_id = g.id order by created_at desc limit 12) m),
      'settings', case when sa then jsonb_build_object(
          'alert_amount', i.alert_amount, 'reviewer_ids', to_jsonb(i.reviewer_ids), 'wa_template', i.wa_template, 'wa_template_language', i.wa_template_language,
          'templates', (select coalesce(jsonb_agg(jsonb_build_object('name', w.name, 'language', w.language) order by w.name), '[]'::jsonb) from ops_private.whatsapp_templates w),
          'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'role', a.role,
                       'wa_id', (select c.wa_id from clinic_finance.intermediate_contacts c where c.admin_id = a.id),
                       'reviewer', a.id = any (i.reviewer_ids), 'cashier', a.id = g.assigned_to) order by a.name), '[]'::jsonb)
                     from public.admins a where a.active and (a.id = g.assigned_to or a.id = any (i.reviewer_ids) or a.id in (select clinic_finance.intermediate_approver_ids()))))
        end);

  elsif p_action = 'report' then
    f := coalesce(nullif(p->>'from', '')::date, ws); t := coalesce(nullif(p->>'to', '')::date, today);
    if t < f or t - f > 92 then raise exception 'الفترة مش صحيحة (لحد 3 شهور)'; end if;
    return jsonb_build_object('from', f, 'to', t, 'register', g.name, 'summary', clinic_finance.intermediate_week(g.id, f, t),
      'rows', (select coalesce(jsonb_agg(jsonb_build_object('at', e.created_at, 'source', e.source, 'description', e.description,
                 'in', l.debit, 'out', l.credit, 'by', (select name from public.admins where id = e.created_by)) order by e.created_at, e.id), '[]'::jsonb)
        from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.shifts s on s.id = e.shift_id
       where s.register_id = g.id and clinic_finance.is_cash_account(l.account)
         and (e.created_at at time zone 'Africa/Cairo')::date between f and t));

  elsif p_action = 'settings' then
    if not sa then raise exception 'إعدادات الخزينة الوسيطة للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
    perform 1 from clinic_finance.intermediate_registers where register_id = i.register_id for update;
    old := to_jsonb(i) || jsonb_build_object('contacts', (select coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb) from clinic_finance.intermediate_contacts c));
    if p ? 'alert_amount' then
      v := nullif(p->>'alert_amount', '')::numeric;
      if v is null or v <= 0 or v > 10000000 or v <> round(v, 2) then raise exception 'اكتب مبلغ التنبيه'; end if;
      update clinic_finance.intermediate_registers set alert_amount = v where register_id = i.register_id;
    end if;
    if p ? 'reviewer_ids' then
      if jsonb_typeof(p->'reviewer_ids') <> 'array' or exists (select 1 from jsonb_array_elements_text(p->'reviewer_ids') x
           where not exists (select 1 from public.admins a where a.id = x::uuid and a.active)) then raise exception 'المراجعين غير صحيحين'; end if;
      update clinic_finance.intermediate_registers set reviewer_ids = array(select distinct x::uuid from jsonb_array_elements_text(p->'reviewer_ids') x)
       where register_id = i.register_id;
    end if;
    if p ? 'wa_template' then
      if nullif(p->>'wa_template', '') is not null and not exists (select 1 from ops_private.whatsapp_templates w where w.name = p->>'wa_template'
           and w.language = coalesce(nullif(p->>'wa_template_language', ''), 'ar')) then raise exception 'القالب ده مش في قايمة القوالب المعتمدة من ميتا'; end if;
      update clinic_finance.intermediate_registers set wa_template = nullif(p->>'wa_template', ''),
             wa_template_language = case when nullif(p->>'wa_template', '') is null then null else coalesce(nullif(p->>'wa_template_language', ''), 'ar') end
       where register_id = i.register_id;
    end if;
    if p ? 'contacts' then
      for ct in select value from jsonb_array_elements(case when jsonb_typeof(p->'contacts') = 'array' then p->'contacts' else '[]'::jsonb end) loop
        if not exists (select 1 from public.admins a where a.id = (ct->>'admin_id')::uuid and a.active) then raise exception 'الموظف مش موجود'; end if;
        if nullif(regexp_replace(coalesce(ct->>'wa_id', ''), '[^0-9]', '', 'g'), '') is null then
          delete from clinic_finance.intermediate_contacts where admin_id = (ct->>'admin_id')::uuid;
        else
          if regexp_replace(ct->>'wa_id', '[^0-9]', '', 'g') !~ '^20[0-9]{10}$' then raise exception 'رقم الواتساب لازم يبدأ بـ 20 ومعاه 10 أرقام (زي 2010xxxxxxxx)'; end if;
          insert into clinic_finance.intermediate_contacts(admin_id, wa_id, updated_by) values ((ct->>'admin_id')::uuid, regexp_replace(ct->>'wa_id', '[^0-9]', '', 'g'), me)
          on conflict (admin_id) do update set wa_id = excluded.wa_id, updated_by = me, updated_at = now();
        end if;
      end loop;
    end if;
    update clinic_finance.intermediate_registers set updated_by = me, updated_at = now() where register_id = i.register_id returning * into i;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'intermediate_settings', i.register_id,
      jsonb_build_object('before', old, 'after', to_jsonb(i) || jsonb_build_object('contacts', (select coalesce(jsonb_agg(to_jsonb(c2)), '[]'::jsonb) from clinic_finance.intermediate_contacts c2))));
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------------------------ schedule
-- 09:17 Cairo (server cron runs in UTC; Egypt winter = UTC+2): Tuesday float summary, Wednesday review.
select cron.schedule('ssmpd-intermediate-float-tuesday', '17 7 * * 2', $$select clinic_finance.intermediate_remind('float_tuesday')$$);
select cron.schedule('ssmpd-intermediate-review-wednesday', '17 7 * * 3', $$select clinic_finance.intermediate_remind('review_wednesday')$$);
-- ===== checks (real roles; everything below is rolled back) =====
create temp table it_result(step text, ok boolean, detail text) on commit drop;
do $$
declare mar uuid := '55b4f324-bb44-4890-9a4c-e5b4fcb1f750'; mar_u uuid; fm uuid; fm_u uuid; gm uuid; gm_u uuid; own uuid; own_u uuid; acc uuid; acc_u uuid;
  reg uuid; sh uuid; x jsonb; c0 numeric; c1 numeric; rid uuid; pid uuid; sid uuid; did uuid; dk text; pty text; amt numeric; ta uuid; other uuid; n int; how text := '';
  procedure_ok boolean;
begin
  -- people: Mariam (the register's accountant cashier), the financial manager (Mahmoud), the general manager, the owner (super admin),
  -- and a TEMPORARY plain accountant inserted inside this transaction (there is no other plain accountant on live)
  select user_id into mar_u from public.admins where id = mar and active;
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  select id, user_id into gm, gm_u from public.admins where active and role = 'general_manager' and user_id is not null order by created_at limit 1;
  select id, user_id into own, own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active;
  if mar_u is null or fm_u is null or gm_u is null or own_u is null then raise exception 'one of Mariam / FM / GM / owner accounts is missing'; end if;
  acc_u := gen_random_uuid();
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (acc_u, 'authenticated', 'authenticated', 'it-acc-dryrun-' || left(acc_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (acc_u, 'it-acc-dryrun-' || left(acc_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true) returning id into acc;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (acc, 'accounting', true, true, true, false)
    on conflict (admin_id, module_key) do update set can_view = true, can_create = true, can_update = true;

  select register_id into reg from clinic_finance.intermediate_registers;
  select count(*) into n from clinic_finance.intermediate_registers;
  insert into it_result values ('01 Mariam register is the only intermediate one, reviewer = FM',
    n = 1 and exists (select 1 from clinic_finance.registers r where r.id = reg and r.assigned_to = mar and r.account_code = '0102010201' and r.treasury_kind <> 'main')
      and exists (select 1 from clinic_finance.intermediate_registers where register_id = reg and fm = any (reviewer_ids)), 'register ' || reg);

  -- Mariam's own open shift on it (live: opened 2026-12-06); if none, one is opened for her inside the txn
  select id into sh from clinic_finance.shifts where register_id = reg and cashier_id = mar and status = 'open' and ended_at is null order by opened_at desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  if sh is null then sh := public.clinic_finance_open_shift(reg, gen_random_uuid()); how := 'shift opened inside the txn; '; else how := 'her live open shift; '; end if;
  -- fixture cash (rolled back): 20,000 «received» on her shift, the same entry shape as an accepted peer handover
  perform clinic_finance.post('treasury_peer_in', gen_random_uuid(), 'تجربة rollback — استلام من زميل', sh, '1111', '1119', 20000);
  -- low alert threshold inside the txn, so the alert path is exercised by small amounts
  update clinic_finance.intermediate_registers set alert_amount = 50 where register_id = reg;
  insert into it_result values ('00 setup', true, how || 'shift ' || sh || ', cash ' || clinic_finance.shift_cash(sh) || ', temp accountant ' || acc);

  -- 02 electricity request by Mariam on her shift (general expense, cash)
  c0 := clinic_finance.shift_cash(sh);
  begin
    rid := public.clinic_finance_request(jsonb_build_object('kind', 'general_expense', 'category', 'electricity', 'method', 'cash', 'shift_id', sh,
             'amount', 300, 'reason', 'تجربة rollback — شحن كارت العداد', 'evidence', 'وصل تجربة'), gen_random_uuid());
    insert into it_result values ('02 Mariam requests electricity 300 from her shift', exists (select 1 from clinic_finance.requests where id = rid and status = 'pending' and shift_id = sh), rid::text);
  exception when others then insert into it_result values ('02 Mariam requests electricity 300 from her shift', false, sqlerrm); end;
  -- 03 any other payout kind from her shift is refused at the request
  begin
    perform public.clinic_finance_request(jsonb_build_object('kind', 'general_expense', 'category', 'rent', 'method', 'cash', 'shift_id', sh,
             'amount', 100, 'reason', 'تجربة rollback — إيجار', 'evidence', 'عقد تجربة'), gen_random_uuid());
    insert into it_result values ('03 rent from her shift refused', false, 'NOT refused');
  exception when others then insert into it_result values ('03 rent from her shift refused', sqlerrm like '%للاستلام فقط%', sqlerrm); end;
  -- 04 she cannot approve her own request
  begin
    perform public.clinic_finance_review_request(rid, true, 'تجربة اعتماد');
    insert into it_result values ('04 Mariam cannot approve her own', false, 'NOT refused');
  exception when others then insert into it_result values ('04 Mariam cannot approve her own', true, sqlerrm); end;
  -- 05 a plain accountant cannot approve
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    perform public.clinic_finance_review_request(rid, true, 'تجربة اعتماد');
    insert into it_result values ('05 plain accountant cannot approve', false, 'NOT refused');
  exception when others then insert into it_result values ('05 plain accountant cannot approve', true, sqlerrm); end;
  -- 06 the financial manager approves → paid from Mariam's shift
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    perform public.clinic_finance_review_request(rid, true, 'تجربة اعتماد كهربا');
    c1 := clinic_finance.shift_cash(sh);
    insert into it_result values ('06 FM approves electricity → paid from her shift', c1 = c0 - 300 and (select status from clinic_finance.requests where id = rid) = 'approved'
      and exists (select 1 from clinic_finance.entries where source = 'general_expense' and source_id = rid and shift_id = sh), 'cash ' || c0 || ' → ' || c1);
  exception when others then insert into it_result values ('06 FM approves electricity → paid from her shift', false, sqlerrm); end;
  -- 07 alert (no block): the 300 request was above the 50 threshold → approvers notified, not Mariam
  insert into it_result values ('07 over-threshold alert to approvers only',
    exists (select 1 from public.staff_notifications where kind = 'treasury_alert' and recipient_admin_id = fm)
    and not exists (select 1 from public.staff_notifications where kind = 'treasury_alert' and recipient_admin_id = mar)
    and exists (select 1 from clinic_finance.intermediate_reminders where kind = 'alert' and source_id = rid),
    (select count(*) from public.staff_notifications where kind = 'treasury_alert')::text || ' notifications');

  -- 08 doctor payout 100 cash by Mariam on her shift (the patched accounting payout code) → 09 FM approves
  select k into dk from (select distinct doctor_key k from clinic_finance.doctor_accruals) z
   where clinic_finance.doctor_balance(k) - coalesce((select sum(gross) from clinic_finance.doctor_payouts q where q.doctor_key = z.k and q.status = 'pending'), 0) >= 100
   order by k limit 1;
  if dk is null then
    insert into it_result values ('08 Mariam doctor payout from her shift', true, 'SKIPPED — no doctor with 100 payable on live');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
    begin
      pid := clinic_finance.doctor_command_before_departments('payout', jsonb_build_object('doctor_key', dk, 'gross', 100, 'withheld', 0, 'method', 'cash',
               'shift_id', sh, 'reference', 'تجربة rollback'), gen_random_uuid());
      insert into it_result values ('08 Mariam doctor payout from her shift', exists (select 1 from clinic_finance.doctor_payouts where id = pid and shift_id = sh and status = 'pending'), dk);
    exception when others then insert into it_result values ('08 Mariam doctor payout from her shift', false, sqlerrm); end;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    c0 := clinic_finance.shift_cash(sh);
    begin
      perform public.clinic_finance_doctor_command('payout_review', jsonb_build_object('id', pid, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid());
      c1 := clinic_finance.shift_cash(sh);
      insert into it_result values ('09 FM approves the doctor payout → paid from her shift', c1 = c0 - 100 and (select status from clinic_finance.doctor_payouts where id = pid) = 'approved', 'cash ' || c0 || ' → ' || c1);
    exception when others then insert into it_result values ('09 FM approves the doctor payout → paid from her shift', false, sqlerrm); end;
  end if;

  -- 10 platform settlement from her shift (capped by the approved «مراجعة الفترة» balance) → 11 GM approves
  select b.party, least(greatest(b.balance - b.pending, 0), 50) into pty, amt from clinic_finance.platform_balances() b where b.balance - b.pending >= 1 order by b.party limit 1;
  if pty is null then
    insert into it_result values ('10 Mariam platform settlement from her shift', true, 'SKIPPED — no platform with an approved balance on live');
  else
    amt := floor(amt);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
    begin
      x := public.clinic_finance_month_end('settle_request', jsonb_build_object('party', pty, 'amount', amt, 'method', 'cash', 'reference', 'تجربة rollback',
             'shift_id', sh, 'token', gen_random_uuid()));
      sid := (x->>'id')::uuid;
      insert into it_result values ('10 Mariam platform settlement from her shift', (x->>'shift_id')::uuid = sh, pty || ' ' || amt);
    exception when others then insert into it_result values ('10 Mariam platform settlement from her shift', false, sqlerrm); end;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm_u::text, true);
    c0 := clinic_finance.shift_cash(sh);
    begin
      perform public.clinic_finance_month_end('settle_review', jsonb_build_object('id', sid, 'ok', true));
      c1 := clinic_finance.shift_cash(sh);
      insert into it_result values ('11 GM approves the settlement → paid from her shift', c1 = c0 - amt, 'cash ' || c0 || ' → ' || c1);
    exception when others then insert into it_result values ('11 GM approves the settlement → paid from her shift', false, sqlerrm); end;
  end if;
  -- 12 someone else cannot point a settlement at Mariam's shift
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    perform public.clinic_finance_month_end('settle_request', jsonb_build_object('party', coalesce(pty, 'akshef'), 'amount', 1, 'method', 'cash', 'reference', 'تجربة rollback',
             'shift_id', sh, 'token', gen_random_uuid()));
    insert into it_result values ('12 other accountant cannot use her shift', false, 'NOT refused');
  exception when others then insert into it_result values ('12 other accountant cannot use her shift', sqlerrm like '%خزينتك الوسيطة%' or sqlerrm like '%أكبر من المستحق%', sqlerrm); end;
  -- 13 any other credit from her shift is still refused, even by the FM
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    perform clinic_finance.post('supplier_payment', gen_random_uuid(), 'تجربة rollback', sh, '2111', '1111', 10);
    insert into it_result values ('13 supplier payment from her shift refused', false, 'NOT refused');
  exception when others then insert into it_result values ('13 supplier payment from her shift refused', true, sqlerrm); end;
  -- 14 the exemption does not reach any other collection shift
  select s.id into other from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
   where s.status = 'open' and not s.is_main and r.treasury_kind <> 'main' and s.register_id <> reg limit 1;
  insert into it_result values ('14 exemption only on the intermediate register', other is null or not clinic_finance.intermediate_open_shift(other), coalesce(other::text, 'no other open shift'));

  -- 15 bank cash deposit by Mariam (company bank account; a temporary one is added by the owner inside the txn if none is active)
  select id into ta from clinic_finance.transfer_accounts where active and kind = 'company' and ledger_code = '1112' order by created_at limit 1;
  if ta is null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_u::text, true);
    ta := (public.clinic_finance_instapay('account_save', jsonb_build_object('kind', 'company', 'name', 'تجربة بنك (rollback)', 'number', '000012345678', 'ledger_code', '1112'), null)->>'id')::uuid;
  end if;
  insert into storage.objects(bucket_id, name) values ('payment-proofs', 'deposit/' || mar || '/it-dryrun-slip.jpg');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  c0 := clinic_finance.shift_cash(sh);
  begin
    x := public.clinic_finance_instapay('create', jsonb_build_object('shift_id', sh, 'account_id', ta, 'amount', 1000, 'reference', 'IT-DRYRUN-' || left(gen_random_uuid()::text, 8),
           'proof_path', 'deposit/' || mar || '/it-dryrun-slip.jpg', 'method', 'bank_cash'), gen_random_uuid());
    did := (x->>'id')::uuid; c1 := clinic_finance.shift_cash(sh);
    insert into it_result values ('15 Mariam bank cash deposit leaves her drawer', c1 = c0 - 1000 and x->>'method' = 'bank_cash'
      and exists (select 1 from clinic_finance.entries e join clinic_finance.instapay_deposits d on d.entry_id = e.id where d.id = did and e.description like 'إيداع نقدي في البنك%'),
      'cash ' || c0 || ' → ' || c1);
  exception when others then insert into it_result values ('15 Mariam bank cash deposit leaves her drawer', false, sqlerrm); end;
  -- 16 Mariam cannot confirm her own deposit
  begin
    perform public.clinic_finance_instapay('confirm', jsonb_build_object('id', did), null);
    insert into it_result values ('16 Mariam cannot confirm her own deposit', false, 'NOT refused');
  exception when others then insert into it_result values ('16 Mariam cannot confirm her own deposit', sqlerrm like '%إنت اللي عامله%', sqlerrm); end;
  -- 17 a plain accountant cannot confirm it (and the screen hides the button for him)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    x := public.clinic_finance_instapay('pending', '{}'::jsonb, null);
    perform public.clinic_finance_instapay('confirm', jsonb_build_object('id', did), null);
    insert into it_result values ('17 plain accountant cannot confirm', false, 'NOT refused');
  exception when others then insert into it_result values ('17 plain accountant cannot confirm', sqlerrm like '%الخزينة الوسيطة%'
    and exists (select 1 from jsonb_array_elements(x->'items') e where (e->>'id')::uuid = did and e->>'can_confirm' = 'false'), sqlerrm); end;
  -- 18 the FM confirms
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_instapay('confirm', jsonb_build_object('id', did), null);
    insert into it_result values ('18 FM confirms the deposit', x->>'status' = 'confirmed', x->>'status');
  exception when others then insert into it_result values ('18 FM confirms the deposit', false, sqlerrm); end;

  -- 19 reminders (no WhatsApp numbers are set, so nothing is queued; each recipient shows NO_NUMBER) + idempotent per day
  begin
    x := clinic_finance.intermediate_remind('review_wednesday');
    perform clinic_finance.intermediate_remind('float_tuesday');
    insert into it_result values ('19 Wednesday + Tuesday reminders to FM and Mariam',
      jsonb_array_length(x) = 1 and jsonb_array_length(clinic_finance.intermediate_remind('review_wednesday')) = 0
      and exists (select 1 from public.staff_notifications where kind = 'treasury_reminder' and recipient_admin_id = fm)
      and exists (select 1 from public.staff_notifications where kind = 'treasury_reminder' and recipient_admin_id = mar)
      and (select count(*) from clinic_finance.intermediate_reminders where kind in ('review_wednesday', 'float_tuesday')) = 2,
      (select string_agg(left(message, 120), ' | ') from clinic_finance.intermediate_reminders where kind <> 'alert'));
  exception when others then insert into it_result values ('19 Wednesday + Tuesday reminders to FM and Mariam', false, sqlerrm); end;

  -- 20 the screen: Mariam (cashier), FM (approver), plain accountant refused; settings only for the owner
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_intermediate('status', '{}'::jsonb, null);
    insert into it_result values ('20 Mariam sees her treasury', (x->'me'->>'cashier')::boolean and (x->'shift'->>'id')::uuid = sh and x->'settings' = 'null'::jsonb
      and jsonb_array_length(x->'payouts') >= 1 and jsonb_array_length(x->'deposits') >= 1 and jsonb_array_length(x->'reminders') >= 1,
      left((x->'week')::text, 200));
  exception when others then insert into it_result values ('20 Mariam sees her treasury', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc_u::text, true);
  begin
    perform public.clinic_finance_intermediate('status', '{}'::jsonb, null);
    insert into it_result values ('21 plain accountant refused', false, 'NOT refused');
  exception when others then insert into it_result values ('21 plain accountant refused', true, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_intermediate('report', '{}'::jsonb, null);
    perform public.clinic_finance_intermediate('settings', jsonb_build_object('alert_amount', 20000), null);
    insert into it_result values ('22 FM report OK, settings refused', false, 'settings NOT refused');
  exception when others then insert into it_result values ('22 FM report OK, settings refused', jsonb_array_length(x->'rows') >= 3 and sqlerrm like '%للمالك%', sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_u::text, true);
  begin
    perform public.clinic_finance_intermediate('settings', jsonb_build_object('alert_amount', 10000), null);
    insert into it_result values ('23 owner saves the alert amount', (select alert_amount from clinic_finance.intermediate_registers where register_id = reg) = 10000, 'ok');
  exception when others then insert into it_result values ('23 owner saves the alert amount', false, sqlerrm); end;
  insert into it_result values ('24 Tuesday / Wednesday schedule', (select count(*) from cron.job where jobname in ('ssmpd-intermediate-float-tuesday', 'ssmpd-intermediate-review-wednesday')) = 2, 'cron');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from it_result order by step;
do $$ begin if exists (select 1 from it_result where not ok) then raise exception 'intermediate treasury live check failed'; end if; end $$;
rollback;

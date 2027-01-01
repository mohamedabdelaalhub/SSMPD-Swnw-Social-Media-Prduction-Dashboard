-- 20270103303000_supplier_paid_outside — «سداد من خارج الخزينة»: a supplier paid by a partner with money that never entered our safe
-- (item 5 of the owner's plan of 2026-12-27; the financial manager approved the picture on 2026-12-28: «الشكل مناسب، و3311 و3312»; the owner's go of 2027-01-01).
-- Who paid, when, and a photo are required; somebody else approves. No safe, drawer, shift or bank moves: Dr 2111 suppliers / Cr the partner's current account, the one «حساب الشريك» holds.
-- The invoices it settles are linked in the same call. Before it is asked for, and again in front of whoever approves, the file looks for the same money recorded another way.
-- Two switches in clinic_finance.supplier_outside_settings: enabled = false (nobody sees it), payers = partner only. An employee's pocket (2135) and a platform's money (2112) are built
-- and stay closed until the financial manager says how an employee is paid back and how a platform's balance goes down.
-- Needs 20270103302000. Nothing is posted by this file.
-- Rollback: supabase/rollbacks/20270103303000_supplier_paid_outside.rollback.sql — live dry-run: tests/supplier-paid-outside-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supplier_outside_payments') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regprocedure('clinic_finance.supplier_debts(uuid)') is null then raise exception 'طبّق أولًا 20270103302000'; end if;
  if to_regclass('clinic_finance.partners') is null or to_regclass('clinic_finance.month_end_parties') is null or not exists (select 1 from clinic_finance.accounts where code = '2135') then raise exception 'حسابات الشركاء أو المنصات أو العاملين ناقصة'; end if;
end $$;
create table clinic_finance.supplier_outside_payments(
  action_id uuid primary key references clinic_finance.supplier_actions(id),
  payer text not null check (payer in ('partner', 'employee', 'platform')),
  partner_id uuid references clinic_finance.partners(id),
  employee_id uuid references public.admins(id),
  party text references clinic_finance.month_end_parties(key),
  payer_name text not null check (length(btrim(payer_name)) >= 1),
  account text not null references clinic_finance.accounts(code),   -- who the centre owes instead of the supplier
  paid_on date not null,
  proof text not null unique,
  twins jsonb not null default '[]'::jsonb,   -- what looked like the same money when it was asked for, and the maker said it is another payment
  created_at timestamptz not null default now(),
  check (num_nonnulls(partner_id, employee_id, party) = 1 and (payer = 'partner') = (partner_id is not null) and (payer = 'employee') = (employee_id is not null)));
alter table clinic_finance.supplier_outside_payments enable row level security;
revoke all on clinic_finance.supplier_outside_payments from public, anon, authenticated;
create table clinic_finance.supplier_outside_settings(id boolean primary key default true check (id), enabled boolean not null default false,
  payers text[] not null default '{partner}' check (cardinality(payers) > 0 and payers <@ array['partner', 'employee', 'platform']));
insert into clinic_finance.supplier_outside_settings default values;
alter table clinic_finance.supplier_outside_settings enable row level security;
revoke all on clinic_finance.supplier_outside_settings from public, anon, authenticated;
create table clinic_finance.supplier_outside_saved_defs(ord serial, name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_outside_saved_defs enable row level security;
revoke all on clinic_finance.supplier_outside_saved_defs from public, anon, authenticated;
insert into clinic_finance.supplier_outside_saved_defs(name, def) select 'method check', pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'clinic_finance.supplier_actions'::regclass and c.conname = 'supplier_actions_method_check';
alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check check (method in ('cash', 'bank', 'instapay', 'cheque', 'outside'));

-- the account that takes the debt over, asked for at the approval. The person who paid never approves the payment
create function clinic_finance.supplier_outside_account(p_id uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_finance.supplier_outside_payments%rowtype;
begin
  select * into o from clinic_finance.supplier_outside_payments z where z.action_id = p_id;
  if not found then raise exception 'لم يُحدَّد من دفع هذا السداد'; end if;
  if o.employee_id = public.my_admin_id() then raise exception 'لا يمكن لمن دفع المبلغ أن يعتمد السداد' using errcode = '42501'; end if;
  if o.partner_id is not null and not exists (select 1 from clinic_finance.partners z where z.id = o.partner_id and z.active and z.account = o.account) then raise exception 'تغيّر حساب الشريك: ارفض الطلب وقدّم طلبًا جديدًا'; end if;
  return o.account;
end $$;
revoke all on function clinic_finance.supplier_outside_account(uuid) from public, anon, authenticated;

-- the same money recorded another way, so nothing is counted twice: a payment of the same amount to this supplier, a drawer request for it, the partner's cash that came into the safe,
-- an entry that already gave the partner this amount, or the partner's card purchase in «مصروفات ومطالبات» that is not posted yet. Ten days around the day of payment
create function clinic_finance.supplier_outside_twins(p_supplier uuid, p_account text, p_partner uuid, p_amount numeric, p_day date, p_self uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; c jsonb := '[]'::jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('what', z.what, 'day', z.day, 'ref', left(coalesce(z.ref, ''), 120)) order by z.day desc), '[]'::jsonb) into v from (
    select case a.status when 'pending' then 'طلب سداد للمورد نفسه بالمبلغ نفسه' else 'سداد للمورد نفسه بالمبلغ نفسه' end what, coalesce(o.paid_on, (a.created_at at time zone 'Africa/Cairo')::date) as day, a.reference ref
      from clinic_finance.supplier_actions a left join clinic_finance.supplier_outside_payments o on o.action_id = a.id
     where a.supplier_id = p_supplier and a.kind = 'supplier_payment' and a.status in ('pending', 'approved') and a.amount = p_amount and a.id is distinct from p_self
       and (coalesce(o.paid_on, (a.created_at at time zone 'Africa/Cairo')::date) between p_day - 10 and p_day + 10 or (a.created_at at time zone 'Africa/Cairo')::date between p_day - 10 and p_day + 10)
    union all
    select 'طلب صرف من الدرج للمورد نفسه بالمبلغ نفسه', (q.requested_at at time zone 'Africa/Cairo')::date, q.reason from clinic_finance.drawer_requests q
     where q.supplier_id = p_supplier and q.status in ('pending', 'first_ok', 'approved') and q.amount = p_amount
    union all
    select 'توريد من الشريك إلى الخزينة بالمبلغ نفسه', (v2.created_at at time zone 'Africa/Cairo')::date, v2.reason from clinic_finance.partner_moves v2
     where p_partner is not null and v2.partner_id = p_partner and v2.kind = 'deposit' and v2.status in ('pending', 'approved') and v2.amount = p_amount and (v2.created_at at time zone 'Africa/Cairo')::date between p_day - 10 and p_day + 10
    union all
    select 'قيد سابق أضاف المبلغ نفسه إلى حساب الشريك', (e.created_at at time zone 'Africa/Cairo')::date, e.description from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
     where p_partner is not null and l.account = p_account and l.credit = p_amount and (e.created_at at time zone 'Africa/Cairo')::date >= p_day - 10 and e.source not in ('partner_move', 'supplier_payment')) z;
  if p_partner is not null and to_regprocedure('clinic_finance.ec_movements()') is not null then
    execute $q$select coalesce(jsonb_agg(jsonb_build_object('what', 'مشتريات بكارت الشريك في «مصروفات ومطالبات» بالمبلغ نفسه', 'day', x.day, 'ref', left(coalesce(x.vendor, ''), 120)) order by x.day desc), '[]'::jsonb)
      from clinic_finance.ec_movements() x where x.class = 'partner_card' and x.kind = 'charge' and x.credit_account = $1 and x.amount = $2 and not x.posted and x.day between $3 - 10 and $3 + 10$q$ into c using p_account, p_amount, p_day;
  end if;
  return v || c;
end $$;
revoke all on function clinic_finance.supplier_outside_twins(uuid, text, uuid, numeric, date, uuid) from public, anon, authenticated;

-- «سداد من خارج الخزينة»: the supplier was paid with money that never left our safe, drawers or bank
--   context: is it on, who can be named as the payer, and for one supplier who paid what. detail: one request, for whoever approves. request: who, when, how much, the photo.
--   The approval is the one of every supplier payment (the same command, somebody else)
create function public.clinic_finance_supplier_outside(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; amt numeric; tot numeric; d date; tok uuid; who text; nm text; acct text; pid uuid; eid uuid; pk text; prf text; ref text; inv jsonb; r jsonb; ra clinic_finance.supplier_actions%rowtype; st clinic_finance.supplier_outside_settings%rowtype; tw jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  p := coalesce(p, '{}'::jsonb);
  if not clinic_finance.sees_default_branch() then raise exception 'الموردون تابعون للفرع الرئيسي' using errcode = '42501'; end if;
  select * into st from clinic_finance.supplier_outside_settings;
  if p_action = 'context' then
    me := clinic_finance.require_access('view');
    begin sup := (p->>'supplier_id')::uuid; exception when others then sup := null; end;
    return jsonb_build_object('enabled', st.enabled, 'payers', to_jsonb(st.payers), 'can_create', st.enabled and clinic_finance.supplier_page_writer(),
      'paid_by', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'status', a.status, 'name', o.payer_name, 'day', o.paid_on,
                    'debts', (select coalesce(jsonb_agg(coalesce(k.receipt_id, k.opening_id, k.choice_id)), '[]'::jsonb) from clinic_finance.supplier_payment_invoices k where k.action_id = a.id)) order by o.paid_on desc), '[]'::jsonb)
                    from clinic_finance.supplier_outside_payments o join clinic_finance.supplier_actions a on a.id = o.action_id where sup is not null and a.supplier_id = sup and a.status in ('pending', 'approved')),
      'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.name), '[]'::jsonb) from clinic_finance.partners z where z.active and 'partner' = any(st.payers)),
      'employees', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.name), '[]'::jsonb) from public.admins z where z.active and btrim(coalesce(z.name, '')) <> '' and 'employee' = any(st.payers)),
      'platforms', (select coalesce(jsonb_agg(jsonb_build_object('id', z.key, 'name', z.name) order by z.sort), '[]'::jsonb) from clinic_finance.month_end_parties z where 'platform' = any(st.payers) and z.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret')));
  elsif p_action = 'detail' then
    me := clinic_finance.require_access('view');
    begin select a.* into ra from clinic_finance.supplier_actions a where a.id = (p->>'id')::uuid and a.method = 'outside'; exception when others then ra.id := null; end;
    if ra.id is null then raise exception 'السداد غير موجود'; end if;
    return (select jsonb_build_object('id', ra.id, 'status', ra.status, 'amount', ra.amount, 'supplier', (select z.name from public.inventory_suppliers z where z.id = ra.supplier_id), 'payer', o.payer, 'payer_name', o.payer_name,
        'paid_on', o.paid_on, 'by', (select z.name from public.admins z where z.id = ra.created_by), 'mine', ra.created_by = me, 'can_review', coalesce(clinic_finance.allowed('review'), false) and ra.status = 'pending' and ra.created_by <> me and o.employee_id is distinct from me,
        'proof', o.proof, 'note', ra.payload->>'note', 'debts', (select coalesce(jsonb_agg(jsonb_build_object('label', d.label, 'kind', d.kind, 'day', d.day, 'amount', k.amount) order by d.day), '[]'::jsonb)
          from clinic_finance.supplier_payment_invoices k join clinic_finance.supplier_debts(ra.supplier_id) d on d.id = coalesce(k.receipt_id, k.opening_id, k.choice_id) where k.action_id = ra.id),
        'twins', clinic_finance.supplier_outside_twins(ra.supplier_id, o.account, o.partner_id, ra.amount, o.paid_on, ra.id)) from clinic_finance.supplier_outside_payments o where o.action_id = ra.id);
  elsif p_action <> 'request' then raise exception 'إجراء غير معروف'; end if;

  me := clinic_finance.require_access('create');
  begin tok := (p->>'token')::uuid; sup := (p->>'supplier_id')::uuid; exception when others then tok := null; end;
  if tok is null then raise exception 'طلب غير صالح'; end if;
  select * into ra from clinic_finance.supplier_actions where created_by = me and token = tok;
  if found then return jsonb_build_object('id', ra.id, 'amount', ra.amount, 'repeat', true); end if;
  if not st.enabled then raise exception 'تسجيل السداد من خارج الخزينة غير مفعّل بعد'; end if;
  if not exists (select 1 from public.inventory_suppliers where id = sup and active) then raise exception 'اختر المورد'; end if;
  begin amt := (p->>'amount')::numeric; exception when others then amt := null; end;
  if amt is null or amt <= 0 or amt::text in ('NaN', 'Infinity', '-Infinity') or amt <> round(amt, 2) then raise exception 'اكتب المبلغ'; end if;
  begin d := (p->>'paid_on')::date; exception when others then d := null; end;
  if d is null or d > today then raise exception 'اكتب تاريخ الدفع، على ألا يكون بعد تاريخ اليوم'; end if;
  who := p->>'payer';
  if who is null or not who = any(st.payers) then raise exception 'يُسجَّل حاليًا ما دفعه الشركاء فقط'; end if;
  begin
    if who = 'partner' then pid := (p->>'payer_id')::uuid; elsif who = 'employee' then eid := (p->>'payer_id')::uuid; elsif who = 'platform' then pk := p->>'payer_id'; end if;
  exception when others then null; end;
  if who = 'partner' then select z.name, z.account into nm, acct from clinic_finance.partners z where z.id = pid and z.active;
  elsif who = 'employee' then select z.name, '2135' into nm, acct from public.admins z where z.id = eid and z.active;
  elsif who = 'platform' then select z.name, '2112' into nm, acct from clinic_finance.month_end_parties z where z.key = pk and z.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret'); end if;
  if nm is null then raise exception 'اختر من دفع المبلغ'; end if;
  if who = 'platform' and not exists (select 1 from clinic_finance.accounts z where z.code = '2112') then raise exception 'حساب المنصات غير موجود'; end if;
  prf := btrim(coalesce(p->>'proof', ''));
  if prf = '' then raise exception 'أرفق صورة الفاتورة أو إيصال الدفع'; end if;
  if prf !~ ('^suppliers/' || sup || '/' || me || '/[A-Za-z0-9._-]{8,80}$') or not exists (select 1 from storage.objects o where o.bucket_id = 'payment-proofs' and o.name = prf) then raise exception 'لم يتم رفع الصورة: أعد رفعها'; end if;
  if exists (select 1 from clinic_finance.supplier_outside_payments z where z.proof = prf) then raise exception 'هذه الصورة مستخدمة في سداد آخر'; end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
  -- nothing is written yet: the maker sees what looks like the same money, and says it is another payment
  tw := clinic_finance.supplier_outside_twins(sup, acct, pid, amt, d);
  if jsonb_array_length(tw) > 0 and coalesce(p->>'sure', '') <> 'true' then return jsonb_build_object('twins', tw); end if;
  -- the invoices somebody chose, or the oldest first: the link is written with the request, in this same call
  if jsonb_typeof(p->'invoices') = 'array' and jsonb_array_length(p->'invoices') > 0 then
    inv := p->'invoices';
    if (select sum((e->>'amount')::numeric) from jsonb_array_elements(inv) e) is distinct from amt then raise exception 'يجب أن يساوي مجموع الفواتير المبلغ المدفوع'; end if;
  else
    select coalesce(sum(l.open), 0) into tot from clinic_finance.supplier_open_lines(sup) l;
    if amt > tot then raise exception 'المبلغ (% جنيه) أكبر من إجمالي المستحق للمورد (% جنيه)', to_char(amt, 'FM999999990.00'), to_char(tot, 'FM999999990.00'); end if;
    select jsonb_agg(jsonb_build_object('id', a.id, 'amount', a.take) order by a.ord) into inv from clinic_finance.supplier_allocate(sup, amt) a;
  end if;
  ref := btrim(coalesce(p->>'reference', '')); if length(ref) < 2 then ref := 'خارج الخزينة ' || to_char(d, 'YYYY-MM-DD') || ' — ' || upper(left(tok::text, 8)); end if;
  perform set_config('clinic_finance.supplier_outside', 'on', true);
  r := clinic_finance.supplier_pay_before_wht('request', jsonb_build_object('supplier_id', sup, 'method', 'outside', 'reference', ref, 'token', tok, 'invoices', inv,
         'note', left('سداد من خارج الخزينة — دفعه ' || nm || ' يوم ' || to_char(d, 'DD/MM/YYYY') || coalesce(' — ' || nullif(btrim(coalesce(p->>'note', '')), ''), ''), 500)));
  perform set_config('clinic_finance.supplier_outside', '', true);
  insert into clinic_finance.supplier_outside_payments(action_id, payer, partner_id, employee_id, party, payer_name, account, paid_on, proof, twins) values ((r->>'id')::uuid, who, pid, eid, pk, nm, acct, d, prf, tw);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_outside_request', (r->>'id')::uuid, jsonb_build_object('payer', who, 'account', acct, 'paid_on', d, 'amount', amt, 'twins', tw));
  return r || jsonb_build_object('invoices', inv);
end $$;
revoke all on function public.clinic_finance_supplier_outside(text, jsonb) from public, anon, authenticated;
grant execute on function public.clinic_finance_supplier_outside(text, jsonb) to authenticated;

do $do$
declare f record; r record; d text; n int;
begin
  create temp table supplier_outside_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into supplier_outside_patch(fn, n, a, b) values
    -- «outside» gets in only through the function above
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$if m not in ('cash', 'bank', 'instapay', 'cheque') then$a$, $b$if m not in ('cash', 'bank', 'instapay', 'cheque') and not (m = 'outside' and coalesce(current_setting('clinic_finance.supplier_outside', true), '') = 'on') then$b$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 1, $a$and not (k='supplier_payment' and p_payload->>'method'='cheque')$a$, $b$and not (k='supplier_payment' and p_payload->>'method'='cheque') and not (k='supplier_payment' and p_payload->>'method'='outside' and coalesce(current_setting('clinic_finance.supplier_outside',true),'')='on')$b$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 1, $a$when r.method='cheque' then '2113' else '1112' end$a$, $b$when r.method='cheque' then '2113' when r.method='outside' then clinic_finance.supplier_outside_account(r.id) else '1112' end$b$),
    -- whoever approves opens the photo: until now only the uploader and the files of the supplier's page were readable
    ('public.supplier_file_allowed(text,boolean)', 1, $a$or exists (select 1 from clinic_finance.supplier_files f where f.path = p_name and f.removed_at is null);$a$, $b$or exists (select 1 from clinic_finance.supplier_files f where f.path = p_name and f.removed_at is null)
    or exists (select 1 from clinic_finance.supplier_outside_payments z where z.proof = p_name);$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$when 'cheque' then 'شيك' else a.method end$a$, $b$when 'cheque' then 'شيك' when 'outside' then 'خارج الخزينة' else a.method end$b$);
  for f in select p.fn from supplier_outside_patch p group by p.fn order by min(p.ord) loop
    d := pg_get_functiondef(to_regprocedure(f.fn)); insert into clinic_finance.supplier_outside_saved_defs(name, def) values (f.fn, d);
    for r in select * from supplier_outside_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % وُجدت % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.supplier_outside_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(f.fn)) where s.name = f.fn;
  end loop;
  drop table supplier_outside_patch;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

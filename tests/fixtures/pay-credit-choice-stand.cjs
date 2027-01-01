// The supplier side as it is just before 20261224470000, from the REAL migrations over the shared supplier fixture: invoices, asset choice, opening balance,
// withholding, the review window, the drawer request and its invoices. Used by tests/pay-credit-choice-sql.cjs and tests/pay-credit-choice-dom.cjs. Sample data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { SCHEMA, DATA, U, FIN, COMMAND } = require('./supplier-invoices.cjs');
const R = f => fs.readFileSync(path.join(__dirname, '../..', f), 'utf8'), MG = 'supabase/migrations/';
const cut = (src, start, end) => { const i = src.lastIndexOf(start); assert.ok(i >= 0, start); return src.slice(i, src.indexOf(end, i) + end.length) + '\n'; };
const DRW = R(MG + '20261126100000_drawer_payout_requests.sql'), LESS = R(MG + '20261127140000_review_before_money.sql');
const DRAWER = [cut(DRW, 'create table clinic_finance.drawer_requests', '\n);'), cut(DRW, 'create function clinic_finance.drawer_payout_ok', '\n$$;'), cut(DRW, 'create function clinic_finance.drawer_row(', '\n$$;'),
  cut(DRW, 'create function public.clinic_finance_drawer_request', 'end $$;'), cut(LESS, 'create table clinic_finance.drawer_pay_less', '\n);'), cut(LESS, 'create function clinic_finance.drawer_row_merge', 'end $$;'),
  'alter function public.clinic_finance_drawer_request(text, jsonb) rename to drawer_request_before_pay_less; alter function public.drawer_request_before_pay_less(text, jsonb) set schema clinic_finance;',
  cut(LESS, 'create function public.clinic_finance_drawer_request', 'end $$;')].join('\n');
// what the shared fixture leaves out: sign-in by the browser token, drawers, photos
const MORE = `create schema auth; create schema storage; create role service_role; set check_function_bodies = off;
  create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table storage.objects(id uuid default gen_random_uuid(), bucket_id text, name text);
  alter table public.admins add column user_id uuid unique, add column email text;
  create table public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id));
  create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = p) $$;
  alter function clinic_finance.allowed(text) security definer; alter function clinic_finance.require_access(text) security definer; alter function public.inventory_location_can(uuid, text) security definer;
  alter table public.inventory_locations add column kind text; insert into public.inventory_locations(name, kind) values ('مركزي', 'central');
  alter table public.inventory_items add column created_by uuid;
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(), name text, petty_limit numeric, created_by uuid, created_at timestamptz default now(), treasury_kind text, account_code text, assigned_to uuid, parent_register_id uuid, branch_id uuid);
  alter table clinic_finance.shifts add column register_id uuid, add column cashier_id uuid, add column token uuid, add column opened_at timestamptz default now(), add column ended_at timestamptz, add column status text default 'open', add column opening_book numeric, add column is_main boolean default false;
  create table clinic_finance.account_config(code text, is_system boolean, is_postable boolean);
  insert into clinic_finance.accounts values ('4110', 'إيراد', 'income'), ('2141', 'ضرائب مستقطعة', 'liability') on conflict do nothing;
  create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.shift_id = p and l.account = '1111' $$;
  create function clinic_finance.employee_advance(text) returns numeric language sql as $$ select 0::numeric $$;
  create function public.receive_() returns trigger language plpgsql as $$ begin insert into clinic_finance.supplier_events(supplier_id, movement_id, amount, description)
    select s.id, new.id, round(new.quantity_delta * new.unit_cost, 2), 'توريد' from public.inventory_requests r join public.inventory_suppliers s on s.name = r.supplier_name where r.id = new.reference_id and new.movement_type = 'receipt'; return new; end $$;
  create trigger receive_ after insert on public.inventory_movements for each row execute function public.receive_();
  insert into clinic_finance.registers(name, treasury_kind, branch_id) values ('الرئيسية', 'main', gen_random_uuid());
  -- 20261216830000 (the opening balance) only by its shape: the command moves behind a wrapper
  alter function public.clinic_finance_supplier_command(text, jsonb, uuid) rename to supplier_command_pre_opening; alter function public.supplier_command_pre_opening(text, jsonb, uuid) set schema clinic_finance;
  create function public.clinic_finance_supplier_command(p_action text, p_payload jsonb, p_token uuid) returns uuid language sql security definer as $$ select clinic_finance.supplier_command_pre_opening(p_action, p_payload, p_token) $$;
  create function clinic_finance.treasury_balance(uuid) returns numeric language sql as $$ select 0::numeric $$; create function clinic_finance.branch_visible(uuid) returns boolean language sql as $$ select true $$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql as $$ declare r jsonb := '{}'; me uuid := public.my_admin_id(); begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  return r; end $$;
  create or replace function clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid language plpgsql security definer as $$ declare v uuid; begin
    if p_credit = '1111' and clinic_finance.cash_limit(p_shift) < p_amount then raise exception 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا'; end if;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_source_id, p_description, p_shift, public.my_admin_id()) returning id into v;
    insert into clinic_finance.lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;
  grant usage on schema auth to authenticated;`;
const EXTRA = `create table clinic_finance.shifts(id uuid primary key default gen_random_uuid());
  insert into clinic_finance.accounts values('1211','تكلفة الأصول الثابتة','asset'),('5123','استهلاك مستلزمات','expense') on conflict do nothing;
  create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text not null,subject text not null,reference text not null unique,amount numeric(14,2) not null,payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending',reviewed_by uuid,reviewed_at timestamptz,review_note text);
  ${R('tests/fixtures/post-inventory-usage-live.sql')};
  create trigger clinic_finance_inventory_usage after insert on public.inventory_movements for each row execute function clinic_finance.post_inventory_usage();`;
const mig = n => R(MG + n + '.sql');
const CHAIN = [SCHEMA, DATA, FIN, COMMAND, mig('20261216410000_supplier_invoices_view'), mig('20261216420000_supplier_pay_by_invoice_cheques'), mig('20261216430000_supplier_return_by_invoice'), EXTRA, mig('20261217010000_asset_or_expense'), MORE,
  mig('20261217020000_supplier_pay_opening'), mig('20261220050000_supplier_pay_amount_wht'), DRAWER, mig('20261224150000_supplier_pay_review_window'), mig('20261224380000_supplier_pay_earlier_requests'), mig('20261224390000_drawer_supplier_invoice')];
const stand = async db => { for (const [i, s] of CHAIN.entries()) try { await db.exec(s); } catch (e) { e.message = 'step ' + i + ': ' + e.message; throw e; } return db; };
// what «صفحة المورد» (20261224400000) asks for on top
const PAGE = `create function public.is_supervisor() returns boolean language sql stable as $$ select false $$; create function clinic_finance.sees_default_branch() returns boolean language sql stable as $$ select true $$;
  create function public.inventory_can_manage() returns boolean language sql stable as $$ select true $$; create function public.inventory_save_supplier(uuid, text, text, text, boolean) returns uuid language sql as $$ select null::uuid $$;
  alter table public.inventory_suppliers add column if not exists phone text not null default '', add column if not exists notes text not null default '';
  create table storage.buckets(id text primary key, name text, public boolean); insert into storage.buckets values ('payment-proofs', 'payment-proofs', false); alter table storage.objects enable row level security;`;
module.exports = { stand, U, PAGE };

// the parts of the reception, the partners and the platforms the files read: shapes only
exports.MORE = `create schema if not exists clinic_reception; create table if not exists clinic_reception.workspaces(id uuid primary key, mode text); create table if not exists clinic_reception.suppliers(id uuid primary key, workspace_id uuid, inventory_supplier_id uuid);
  create table if not exists clinic_reception.journal(id uuid primary key, workspace_id uuid, dimensions jsonb, created_at timestamptz default now(), description text); create table if not exists clinic_reception.journal_lines(entry_id uuid, account text, debit numeric, credit numeric);
  alter table clinic_finance.entries add column if not exists created_at timestamptz default now();
  -- a real day before this run: an open drawer with 50 in it, which nothing here may change
  insert into clinic_finance.registers(name, treasury_kind, account_code) values ('خزينة تجربة', 'main', '1111'); insert into clinic_finance.shifts(register_id, opened_at, opening_book) select id, now() - interval '2 hours', 0 from clinic_finance.registers where name = 'خزينة تجربة';
  with e as (insert into clinic_finance.entries(source, source_id, description, created_at) values ('t', gen_random_uuid(), 'يوم سابق', now() - interval '1 day') returning id) insert into clinic_finance.lines select id, x.a, x.d, x.c from e, (values ('1111', 50, 0), ('4110', 0, 50)) x(a, d, c);
  create table if not exists clinic_finance.partners(id uuid primary key default gen_random_uuid(), name text, account text unique, active boolean default true);
  create table if not exists clinic_finance.partner_moves(id uuid primary key default gen_random_uuid(), partner_id uuid, kind text, amount numeric, method text, reason text, created_by uuid, token uuid, created_at timestamptz default now(), status text default 'pending');
  create table clinic_finance.month_end_parties(key text primary key, name text, account text, sort int); insert into clinic_finance.month_end_parties values ('vezeeta', 'منصة', '5233', 1);
  insert into clinic_finance.accounts values ('2135', 'مستحقات العاملين', 'liability') on conflict do nothing;`;

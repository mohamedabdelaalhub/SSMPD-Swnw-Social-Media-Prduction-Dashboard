-- Zamzam step 1 (vision v4 §2, §16 item 1; owner-approved 2026-12-04): the BRANCH dimension for finance, invoices, treasuries
-- and reports. One company (one CR, one tax card), separate branches. The branches ARE the existing public.inventory_branches (the same
-- list as «بيانات الشركة والفروع» / inventory / org documents / reports center, which already link clinic_reception.workspaces.branch_id):
-- «الفرع الرئيسي - حدائق الأهرام» (00000000-…0002, default — all existing data) + «زمزم» and «إدارة المجموعة» (group overhead) added
-- as rows there. Other existing branches (e.g. Kazan mall) stay exactly as they are, with no finance setup (owner 2026-12-04).
-- CR / tax card come from public.org_company, licence numbers from public.org_documents (doc_type 'license'), managed in the existing
-- super_admin tab — nothing duplicated. Owner 2026-12-04: «كل فرع ليه خزنته الرئيسية وبعد كده هنعمل خزينة
-- رئيسية للمجموعة وخزينة رئيسية للشركة الام» → one main treasury PER BRANCH (group office / parent company are branch rows too).
--
-- Zero behaviour change for today's single-branch users:
--   * branch_id (→ inventory_branches) is added with a constant default (= Hadayek) → existing rows read as Sono in place (metadata-only, no rewrite), then the
--     default is dropped and BEFORE INSERT triggers stamp new rows: shift → register, entry → shift's register, line → entry, payment →
--     shift's register / invoice. The client never sends a branch; NO existing RPC signature changes.
--   * an admin with no admin_branches row belongs to Sono; super_admin / general_manager see every branch.
--   * Sono numbering keeps the existing clinic_reception.doc_counters rows (INV/RC continue unbroken); other branches get their own
--     prefixed counters through public.branch_doc_no(branch, kind) (wired into reception when Zamzam outpatient goes live).
--   * treasury_one_main becomes one main treasury per branch (identical for Sono).
-- New: inter-branch current account 1180 (request + independent approval, the entry carries lines in both branches so the company
-- nets to zero), per-branch P&L / tax breakdown report, branch selector RPCs, invoice-header facts from the org tables.
-- Rollback: supabase/rollbacks/20261204230000_branches_foundation.rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_finance.entries') is null or to_regclass('clinic_finance.registers') is null or to_regprocedure('clinic_finance.require_access(text)') is null
    then raise exception 'مكونات الحسابات غير موجودة'; end if;
  if to_regclass('public.branch_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.inventory_branches') is null or not exists (select 1 from public.inventory_branches where id = '00000000-0000-4000-8000-000000000002')
    then raise exception 'فرع حدائق الأهرام (inventory_branches 0002) غير موجود'; end if;
end $$;

-- ───────────────────────── branches = public.inventory_branches + finance settings ─────────────────────────
insert into public.inventory_branches(id, name) values
  ('b0000000-0000-4000-8000-000000000002', 'زمزم'),
  ('b0000000-0000-4000-8000-000000000003', 'إدارة المجموعة')
on conflict do nothing;

create table public.branch_settings (
  branch_id uuid primary key references public.inventory_branches(id) on delete restrict,
  kind text not null default 'branch' check (kind in ('branch','group_office','holding')),
  license_label text not null default 'رقم الترخيص',
  doc_prefix text check (doc_prefix ~ '^[A-Z]{1,4}$'),
  is_default boolean not null default false,
  sort integer not null default 50
);
create unique index branch_settings_one_default on public.branch_settings(is_default) where is_default;
create unique index branch_settings_doc_prefix on public.branch_settings(doc_prefix) where doc_prefix is not null;
alter table public.branch_settings enable row level security;
revoke all on public.branch_settings from public, anon, authenticated;
insert into public.branch_settings(branch_id, kind, license_label, doc_prefix, is_default, sort) values
  ('00000000-0000-4000-8000-000000000002','branch','رقم ترخيص العيادات',null,true,1),
  ('b0000000-0000-4000-8000-000000000002','branch','رقم ترخيص المستشفى','ZM',false,2),
  ('b0000000-0000-4000-8000-000000000003','group_office','رقم الترخيص','GR',false,3);
-- Other existing branches (e.g. Kazan mall, owner 2026-12-04 «سيبك من كازان دلوقتي») get NO finance setup: no settings row, so they are
-- not in the finance branch list, selector, treasuries, numbering or reports. Adding one later = one branch_settings row.

-- private, read through SECURITY DEFINER functions only
create view clinic_finance.branch_list as
  select b.id, b.name as name_ar, b.active, coalesce(s.kind,'branch') as kind, coalesce(s.license_label,'رقم الترخيص') as license_label,
         s.doc_prefix, coalesce(s.is_default,false) as is_default, coalesce(s.sort,50) as sort
  from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
revoke all on clinic_finance.branch_list from public, anon, authenticated;

create table public.admin_branches (admin_id uuid not null references public.admins(id), branch_id uuid not null references public.inventory_branches(id), primary key (admin_id, branch_id));
create table public.admin_active_branch (admin_id uuid primary key references public.admins(id), branch_id uuid references public.inventory_branches(id), updated_at timestamptz not null default now());
alter table public.admin_branches enable row level security;
alter table public.admin_active_branch enable row level security;
revoke all on public.admin_branches, public.admin_active_branch from public, anon, authenticated;

create table public.branch_doc_counters (branch_id uuid not null references public.inventory_branches(id), kind text not null, year int not null, last bigint not null default 0, primary key (branch_id, kind, year));
alter table public.branch_doc_counters enable row level security;
revoke all on public.branch_doc_counters from public, anon, authenticated;

-- ───────────────────────── helpers ─────────────────────────
create function public.default_branch_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select branch_id from public.branch_settings where is_default $$;

create function public.sees_all_branches() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager')) $$;

create function public.my_branch_ids() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null then '{}'::uuid[]
    when public.sees_all_branches() then (select coalesce(array_agg(id order by sort), '{}') from clinic_finance.branch_list where active)
    else coalesce((select array_agg(ab.branch_id order by b.sort) from public.admin_branches ab join clinic_finance.branch_list b on b.id = ab.branch_id and b.active
                   where ab.admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;

create function public.can_see_branch(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_branch = any(public.my_branch_ids()) $$;

-- The branch the caller is looking at (null = all of mine). Staff with one branch always get that branch.
create function public.active_branch_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;

-- The branch a new document with no register/shift belongs to.
create function public.write_branch_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(public.active_branch_id(),
                  case when public.default_branch_id() = any(public.my_branch_ids()) then public.default_branch_id() end,
                  (public.my_branch_ids())[1], public.default_branch_id()) $$;

revoke all on function public.default_branch_id(), public.sees_all_branches(), public.my_branch_ids(), public.can_see_branch(uuid),
  public.active_branch_id(), public.write_branch_id() from public, anon;
grant execute on function public.default_branch_id(), public.sees_all_branches(), public.my_branch_ids(), public.can_see_branch(uuid),
  public.active_branch_id(), public.write_branch_id() to authenticated;

-- Per-branch document numbers. The default branch delegates to the existing counters so Sono numbering continues unbroken.
create function public.branch_doc_no(p_branch uuid, p_kind text) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare b record; v text; y int := extract(year from (now() at time zone 'Africa/Cairo'))::int; n bigint;
begin
  select * into b from clinic_finance.branch_list where id = coalesce(p_branch, public.default_branch_id());
  if not found then raise exception 'الفرع غير موجود'; end if;
  if b.is_default and to_regprocedure('clinic_reception.next_doc_no(text)') is not null then
    execute 'select clinic_reception.next_doc_no($1)' into strict v using p_kind; return v; end if;
  if b.doc_prefix is null then raise exception 'الفرع ده لسه ملوش ترقيم فواتير'; end if;
  insert into public.branch_doc_counters(branch_id, kind, year, last) values (b.id, p_kind, y, 1)
    on conflict (branch_id, kind, year) do update set last = public.branch_doc_counters.last + 1 returning last into n;
  return b.doc_prefix || '-' || p_kind || '-' || y || '-' || lpad(n::text, 6, '0');
end $$;
revoke all on function public.branch_doc_no(uuid, text) from public, anon, authenticated;

-- ───────────────────────── branch_id columns (existing rows → Sono in place) ─────────────────────────
do $$ declare t text; begin
  foreach t in array array['clinic_finance.registers','clinic_finance.shifts','clinic_finance.entries','clinic_finance.lines','clinic_finance.invoices',
                           'clinic_finance.payments','clinic_finance.requests','clinic_finance.treasury_transfers'] loop
    if to_regclass(t) is not null then
      execute format('alter table %s add column branch_id uuid not null default %L references public.inventory_branches(id)', t, '00000000-0000-4000-8000-000000000002');
      execute format('alter table %s alter column branch_id drop default', t);
    end if;
  end loop;
end $$;
create index if not exists fin_entries_branch_date on clinic_finance.entries(branch_id, business_date);
create index if not exists fin_lines_branch_account on clinic_finance.lines(branch_id, account);

-- ───────────────────────── stamping triggers (client never chooses the branch of money) ─────────────────────────
create function clinic_finance.stamp_branch() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare b uuid; s uuid; r uuid;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id and coalesce(current_setting('ssmpd.branch_move', true), '') <> 'on' then
      raise exception 'فرع الحركة ثابت ولا يتغير'; end if;
    return new; end if;
  case tg_table_name
    when 'registers' then
      if to_jsonb(new)->>'parent_register_id' is not null then select branch_id into b from clinic_finance.registers where id = (to_jsonb(new)->>'parent_register_id')::uuid; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'shifts' then
      select branch_id into strict b from clinic_finance.registers where id = new.register_id; new.branch_id := b;
    when 'entries' then
      if new.shift_id is not null then select r.branch_id into b from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = new.shift_id; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'lines' then
      if new.branch_id is null then select branch_id into strict b from clinic_finance.entries where id = new.entry_id; new.branch_id := b; end if;
    when 'invoices' then
      new.branch_id := coalesce(new.branch_id, public.write_branch_id());
    when 'payments' then
      select branch_id into strict r from clinic_finance.invoices where id = new.invoice_id;
      if new.shift_id is not null then select x.branch_id into b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.shift_id;
        if b is distinct from r then raise exception 'الفاتورة تخص فرع تاني؛ التحصيل لازم يكون من خزنة نفس الفرع'; end if; end if;
      new.branch_id := r;
    when 'requests' then
      if new.shift_id is not null then select x.branch_id into b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.shift_id; end if;
      if b is null and new.invoice_id is not null then select branch_id into b from clinic_finance.invoices where id = new.invoice_id; end if;
      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());
    when 'treasury_transfers' then
      select x.branch_id into strict b from clinic_finance.shifts s join clinic_finance.registers x on x.id = s.register_id where s.id = new.from_shift;
      select branch_id into strict r from clinic_finance.registers where id = new.to_register;
      if b <> r then raise exception 'التحويل بين خزن فرعين مختلفين يتم من «الحساب الجاري بين الفروع»'; end if;
      new.branch_id := b;
    else new.branch_id := coalesce(new.branch_id, public.write_branch_id());
  end case;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  return new;
end $$;
revoke all on function clinic_finance.stamp_branch() from public, anon, authenticated;

do $$ declare t text; begin
  foreach t in array array['clinic_finance.registers','clinic_finance.shifts','clinic_finance.entries','clinic_finance.lines','clinic_finance.invoices',
                           'clinic_finance.payments','clinic_finance.requests','clinic_finance.treasury_transfers'] loop
    if to_regclass(t) is not null then
      execute format('create trigger aa_stamp_branch before insert or update of branch_id on %s for each row execute function clinic_finance.stamp_branch()', t);
    end if;
  end loop;
end $$;

-- One main treasury per branch (owner 2026-12-04). For Sono this is the same rule as before.
do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'treasury_kind') then
    drop index if exists clinic_finance.treasury_one_main;
    create unique index treasury_one_main on clinic_finance.registers(branch_id) where treasury_kind = 'main';
  end if;
end $$;

-- ───────────────────────── inter-branch current account ─────────────────────────
insert into clinic_finance.accounts(code, name, kind) values ('1180', 'الحساب الجاري بين الفروع', 'asset') on conflict do nothing;
do $$ begin
  if to_regclass('clinic_finance.account_config') is not null then
    insert into clinic_finance.account_config(code, is_system) values ('1180', true) on conflict (code) do nothing; end if;
end $$;

create table clinic_finance.interbranch_moves (
  id uuid primary key default gen_random_uuid(),
  from_branch uuid not null references public.inventory_branches(id),
  to_branch uuid not null references public.inventory_branches(id),
  amount numeric(14,2) not null check (amount > 0),
  from_account text not null references clinic_finance.accounts(code),
  to_account text not null references clinic_finance.accounts(code),
  reason text not null check (length(trim(reason)) between 3 and 1000),
  evidence text not null check (length(trim(evidence)) between 2 and 300),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  requested_by uuid not null, requested_at timestamptz not null default now(),
  reviewed_by uuid, reviewed_at timestamptz, review_note text not null default '',
  entry_id uuid references clinic_finance.entries(id),
  token uuid not null unique,
  check (from_branch <> to_branch),
  check (from_account not in ('1111','1180') and to_account not in ('1111','1180'))
);
alter table clinic_finance.interbranch_moves enable row level security;
revoke all on clinic_finance.interbranch_moves from public, anon, authenticated;

create function public.clinic_finance_interbranch(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; m clinic_finance.interbranch_moves%rowtype; v_entry uuid; v_amount numeric; v_from uuid; v_to uuid; a text;
begin
  if p_action = 'request' then
    me := clinic_finance.require_access('create');
    select * into m from clinic_finance.interbranch_moves where token = p_token;
    if found then return to_jsonb(m); end if;
    v_from := (p_payload->>'from_branch')::uuid; v_to := (p_payload->>'to_branch')::uuid; v_amount := (p_payload->>'amount')::numeric;
    if not public.can_see_branch(v_from) or not public.can_see_branch(v_to) then raise exception 'ليس لديك صلاحية على الفرعين' using errcode = '42501'; end if;
    if v_amount is null or v_amount <= 0 or v_amount <> round(v_amount, 2) then raise exception 'المبلغ غير صالح'; end if;
    foreach a in array array[p_payload->>'from_account', p_payload->>'to_account'] loop
      if not exists (select 1 from clinic_finance.accounts where code = a) then raise exception 'الحساب % غير موجود', a; end if;
    end loop;
    insert into clinic_finance.interbranch_moves(from_branch, to_branch, amount, from_account, to_account, reason, evidence, requested_by, token)
      values (v_from, v_to, v_amount, p_payload->>'from_account', p_payload->>'to_account', coalesce(p_payload->>'reason',''), coalesce(p_payload->>'evidence',''), me, p_token)
      returning * into m;
    return to_jsonb(m);
  elsif p_action in ('approve','reject') then
    me := clinic_finance.require_access('review');
    select * into m from clinic_finance.interbranch_moves where id = (p_payload->>'id')::uuid for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if m.status <> 'pending' then return to_jsonb(m); end if;
    if m.requested_by = me then raise exception 'لا يمكنك اعتماد طلبك بنفسك' using errcode = '42501'; end if;
    if not public.can_see_branch(m.from_branch) or not public.can_see_branch(m.to_branch) then raise exception 'ليس لديك صلاحية على الفرعين' using errcode = '42501'; end if;
    if p_action = 'approve' then
      perform clinic_finance.lock_day();
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, branch_id)
        values ('interbranch', m.id, 'حساب جاري بين الفروع: ' || m.reason, null, me, m.from_branch) returning id into v_entry;
      -- from_branch gives value: Dr 1180 (receivable from to_branch) / Cr from_account; to_branch receives it: Dr to_account / Cr 1180.
      insert into clinic_finance.lines(entry_id, account, debit, credit, branch_id) values
        (v_entry, '1180', m.amount, 0, m.from_branch), (v_entry, m.from_account, 0, m.amount, m.from_branch),
        (v_entry, m.to_account, m.amount, 0, m.to_branch), (v_entry, '1180', 0, m.amount, m.to_branch);
      update clinic_finance.interbranch_moves set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = coalesce(p_payload->>'note',''), entry_id = v_entry
        where id = m.id returning * into m;
    else
      if length(trim(coalesce(p_payload->>'note',''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.interbranch_moves set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = p_payload->>'note' where id = m.id returning * into m;
    end if;
    return to_jsonb(m);
  elsif p_action = 'list' then
    perform clinic_finance.require_access('view');
    return jsonb_build_object(
      'moves', coalesce((select jsonb_agg(to_jsonb(x) order by x.requested_at desc) from (select * from clinic_finance.interbranch_moves
         where from_branch = any(public.my_branch_ids()) or to_branch = any(public.my_branch_ids()) order by requested_at desc limit 200) x), '[]'),
      'balances', coalesce((select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id), '[]'));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_interbranch(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_interbranch(text, jsonb, uuid) to authenticated;

-- ───────────────────────── selector / admin RPCs ─────────────────────────
create function public.branches_context() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_company jsonb := '{}'; v_lic jsonb := '{}';
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if to_regclass('public.org_company') is not null then
    execute 'select jsonb_build_object(''legal_name_ar'', legal_name_ar, ''commercial_register'', cr_number, ''tax_number'', tax_card_number) from public.org_company where id = 1' into v_company;
  end if;
  if to_regclass('public.org_documents') is not null then
    execute 'select coalesce(jsonb_object_agg(branch_id, doc_number), ''{}'') from (select distinct on (branch_id) branch_id, doc_number from public.org_documents
             where doc_type = ''license'' and branch_id is not null and doc_number <> '''' order by branch_id, created_at desc) x' into v_lic;
  end if;
  return jsonb_build_object(
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name_ar', name_ar, 'kind', kind, 'license_label', license_label,
        'license_no', coalesce(v_lic->>id::text, ''), 'doc_prefix', doc_prefix, 'is_default', is_default) order by sort, name_ar), '[]')
      from clinic_finance.branch_list where id = any(public.my_branch_ids())),
    'active_branch_id', public.active_branch_id(),
    'can_switch', cardinality(public.my_branch_ids()) > 1,
    'sees_all', public.sees_all_branches(),
    'can_report', clinic_finance.allowed('view'),
    'company', coalesce(v_company, '{}') || jsonb_build_object('group_name_ar', 'مجموعة سونو الطبية', 'group_name_en', 'Swnw healthcare group'));
end $$;
revoke all on function public.branches_context() from public, anon;
grant execute on function public.branches_context() to authenticated;

create function public.set_active_branch(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is not null and not public.can_see_branch(p_branch) then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  insert into public.admin_active_branch(admin_id, branch_id) values (me, p_branch)
    on conflict (admin_id) do update set branch_id = excluded.branch_id, updated_at = now();
  return public.branches_context();
end $$;
revoke all on function public.set_active_branch(uuid) from public, anon;
grant execute on function public.set_active_branch(uuid) to authenticated;

-- super_admin / general_manager: assign staff to branches, move an UNUSED treasury to another branch. (CR / tax / licences: the existing
-- «بيانات الشركة والفروع» tab → org_company / org_documents.)
create function public.branches_admin(p_action text, p_payload jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_admin uuid; v_branch uuid; v_ids uuid[];
begin
  if not public.sees_all_branches() then raise exception 'ليس لديك صلاحية' using errcode = '42501'; end if;
  if p_action = 'set_admin_branches' then
    v_admin := (p_payload->>'admin_id')::uuid;
    select coalesce(array_agg(x::uuid), '{}') into v_ids from jsonb_array_elements_text(coalesce(p_payload->'branch_ids','[]')) x;
    if cardinality(v_ids) = 0 then raise exception 'اختار فرع واحد على الأقل'; end if;
    if exists (select 1 from unnest(v_ids) i where not exists (select 1 from clinic_finance.branch_list b where b.id = i and b.active)) then raise exception 'فرع غير موجود'; end if;
    delete from public.admin_branches where admin_id = v_admin;
    insert into public.admin_branches(admin_id, branch_id) select v_admin, i from unnest(v_ids) i;
    delete from public.admin_active_branch where admin_id = v_admin and not (branch_id = any(v_ids));
  elsif p_action = 'move_register' then
    v_branch := (p_payload->>'branch_id')::uuid;
    if not exists (select 1 from clinic_finance.branch_list where id = v_branch and active) then raise exception 'فرع غير موجود'; end if;
    if exists (select 1 from clinic_finance.shifts where register_id = (p_payload->>'register_id')::uuid) then
      raise exception 'الخزنة اتفتح عليها ورديات؛ مينفعش تتنقل لفرع تاني'; end if;
    perform set_config('ssmpd.branch_move', 'on', true);
    update clinic_finance.registers set branch_id = v_branch where id = (p_payload->>'register_id')::uuid;
    perform set_config('ssmpd.branch_move', '', true);
  else raise exception 'إجراء غير معروف'; end if;
  return public.branches_context();
end $$;
revoke all on function public.branches_admin(text, jsonb) from public, anon;
grant execute on function public.branches_admin(text, jsonb) to authenticated;

-- ───────────────────────── per-branch report (P&L, tax breakdown, treasuries, inter-branch) ─────────────────────────
create function public.clinic_finance_branch_report(p_from date, p_to date, p_branch uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_ids uuid[];
begin
  perform clinic_finance.require_access('view');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 1100 then raise exception 'الفترة غير صالحة'; end if;
  if p_branch is not null and not public.can_see_branch(p_branch) then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  v_ids := case when p_branch is null then public.my_branch_ids() else array[p_branch] end;
  return jsonb_build_object(
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name_ar', b.name_ar, 'kind', b.kind,
        'income', coalesce(t.income, 0), 'expense', coalesce(t.expense, 0), 'profit', coalesce(t.income, 0) - coalesce(t.expense, 0),
        'interbranch_balance', coalesce(t.ib, 0)) order by b.sort, b.name_ar), '[]')
      from clinic_finance.branch_list b left join (
        select l.branch_id,
          sum(case when a.kind = 'income' then l.credit - l.debit else 0 end) income,
          sum(case when a.kind = 'expense' then l.debit - l.credit else 0 end) expense,
          sum(case when l.account = '1180' then l.debit - l.credit else 0 end) ib
        from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.accounts a on a.code = l.account
        where e.business_date between p_from and p_to group by l.branch_id) t on t.branch_id = b.id
      where b.id = any(v_ids)),
    'accounts', (select coalesce(jsonb_agg(x order by x.branch_id, x.code), '[]') from (
        select l.branch_id, a.code, a.name, a.kind, sum(case when a.kind in ('asset','expense') then l.debit - l.credit else l.credit - l.debit end) amount
        from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.accounts a on a.code = l.account
        where e.business_date between p_from and p_to and l.branch_id = any(v_ids) and a.kind in ('income','expense')
        group by l.branch_id, a.code, a.name, a.kind) x),
    'treasuries', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'branch_id', r.branch_id,
        'treasury_kind', to_jsonb(r)->>'treasury_kind') order by r.branch_id, r.name), '[]')
      from clinic_finance.registers r where r.branch_id = any(v_ids)),
    'company', case when p_branch is null and public.sees_all_branches() then (
        select jsonb_build_object('income', coalesce(sum(case when a.kind = 'income' then l.credit - l.debit end), 0),
          'expense', coalesce(sum(case when a.kind = 'expense' then l.debit - l.credit end), 0),
          'interbranch_total', coalesce(sum(case when l.account = '1180' then l.debit - l.credit end), 0))
        from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.accounts a on a.code = l.account
        where e.business_date between p_from and p_to) end);
end $$;
revoke all on function public.clinic_finance_branch_report(date, date, uuid) from public, anon;
grant execute on function public.clinic_finance_branch_report(date, date, uuid) to authenticated;

commit;

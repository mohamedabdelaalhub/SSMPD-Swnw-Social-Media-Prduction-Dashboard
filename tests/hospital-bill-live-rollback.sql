-- The final bill and the leave permit of a hospital
-- A dry run of 20270102110000_hospital_bill_base.sql and 20270102120000_hospital_bill_leaving.sql on the live server. Invented accounts (@invalid.test), an invented patient and invented prices only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint bill_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_bill%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_bill' and t.tgname <> 'hospital_bill_guard'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regnamespace('hospital_bill') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('case_file.from_operations(case_file.accounts)') is null or to_regclass('hospital.patient_permits') is null then raise exception 'طبّق ملفات الأمن وملف الحالة والعمليات الأول'; end if;
end $$;

create schema hospital_bill;
revoke all on schema hospital_bill from public, anon, authenticated;

-- not tied to a support service, as the two duties of the case file, so the setup screen of the support services does not show them
insert into hospital.duties(code, name, services, sort) values
  ('leave_doctor', 'الطبيب: أمر الخروج', '{hospital_bill}', 9701), ('leave_nursing', 'التمريض: إغلاق الخروج', '{hospital_bill}', 9702), ('leave_pharmacy', 'الصيدلية: إغلاق الخروج والمرتجعات', '{hospital_bill}', 9703),
  ('leave_stores', 'المخزن: إغلاق الخروج والمرتجعات', '{hospital_bill}', 9704), ('hospital_reception', 'الاستقبال: طلب دفعة تحت الحساب', '{hospital_bill}', 9705), ('patient_accounts_head', 'رئيس حسابات المرضى', '{hospital_bill}', 9706);

-- ───────────────────────── tables ─────────────────────────
create table hospital_bill.branches (
  branch_id uuid primary key references case_file.branches(branch_id),
  bill_on boolean not null default false,                                      -- THE switch
  on_since timestamptz,                                                        -- kept by a trigger: a permit issued before it is checked at the gate as it was
  service_percent numeric(5,2) not null default 12.5 check (service_percent between 0 and 100),   -- of the bill without medicines, blood and doctors' fees
  stamp_amount numeric(12,2) not null default 20 check (stamp_amount >= 0),    -- once for each bill
  service_bearer text check (service_bearer in ('patient', 'payer')), stamp_bearer text check (stamp_bearer in ('patient', 'payer')),   -- null = nobody decided yet
  damaged_return text check (damaged_return in ('deduct', 'keep')),            -- a returned item that is damaged: off the bill or on it. null = nobody decided yet
  orders_waiting text not null default 'warn' check (orders_waiting in ('warn', 'stop')),   -- tests and images asked for and not carried out: named before the issue, or they stop it
  commercial_no text not null default '' check (length(commercial_no) <= 60), tax_no text not null default '' check (length(tax_no) <= 60), license_no text not null default '' check (length(license_no) <= 60),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now()
);
create table hospital_bill.setting_history (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital_bill.branches(branch_id), what text not null, before jsonb, after jsonb,
  by_id uuid not null references public.admins(id), at timestamptz not null default now()
);
create index setting_history_recent on hospital_bill.setting_history(branch_id, id desc);
alter table hospital_bill.branches enable row level security;
alter table hospital_bill.setting_history enable row level security;
revoke all on hospital_bill.branches, hospital_bill.setting_history from public, anon, authenticated;

create function hospital_bill.switch_time() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin if new.bill_on and (tg_op = 'INSERT' or not old.bill_on) then new.on_since := now(); end if; return new; end $$;
create trigger switch_time before insert or update of bill_on on hospital_bill.branches for each row execute function hospital_bill.switch_time();

-- ───────────────────────── who ─────────────────────────
create function hospital_bill.is_on(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from hospital_bill.branches b join case_file.branches c on c.branch_id = b.branch_id and c.case_on join inpatient.settings i on i.branch_id = b.branch_id and i.inpatient_on where b.branch_id = p_branch and b.bill_on) $$;
create function hospital_bill.head_filled(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from hospital.assignments a join public.admins m on m.id = a.admin_id and m.active where a.branch_id = p_branch and a.duty = 'patient_accounts_head' and a.ended_at is null) $$;
-- may the caller approve? The head of patient accounts; while nobody holds that duty, a financial manager who sees the branch
create function hospital_bill.approves(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital.has_duty(p_branch, array['patient_accounts_head']) or (public.has_role('financial_manager') and public.can_see_branch(p_branch) and not hospital_bill.head_filled(p_branch)) $$;
create function hospital_bill.duty_codes() returns text[] language sql immutable set search_path = pg_catalog as $$
  select array['leave_doctor', 'leave_nursing', 'leave_pharmacy', 'leave_stores', 'hospital_reception', 'patient_accounts_head', 'patient_accounts', 'hospital_cash'] $$;
-- THE door. p_duties null = any of them (reading); otherwise one of these. Answers with the caller's id.
create function hospital_bill.access(p_branch uuid, p_duties text[] default null) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d text[] := coalesce(p_duties, hospital_bill.duty_codes());
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if p_branch is null or not public.can_see_branch(p_branch) or not hospital_bill.is_on(p_branch) then raise exception 'الفاتورة وإذن الخروج غير متاحين في هذا الفرع' using errcode = '42501'; end if;
  if not hospital.has_duty(p_branch, d) and not ('patient_accounts_head' = any(d) and hospital_bill.approves(p_branch)) then raise exception 'ليس لديك صلاحية على هذا الإجراء' using errcode = '42501'; end if;
  -- the financial manager opens no patient's record anywhere (patient_branch_ids), and this does not change it: standing in, he passes only to approve, and board() gives him the requests without a patient's name
  if not public.patient_branch_ok(p_branch) and not ('patient_accounts_head' = any(d) and hospital_bill.approves(p_branch) and not public.has_role('super_admin') and public.has_role('financial_manager')) then raise exception 'اختر المستشفى من «الفرع» أعلى الشاشة' using errcode = '42501'; end if;
  return me;
end $$;
create function hospital_bill.setup_access(p_branch uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is not null and not public.has_role('super_admin') then raise exception 'الإعداد للسوبر أدمن فقط' using errcode = '42501'; end if;
  return hospital_bill.access(p_branch);
end $$;
create function hospital_bill.remember(p_branch uuid, p_me uuid, p_what text, p_before jsonb, p_after jsonb) returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital_bill.setting_history(branch_id, what, before, after, by_id) values (p_branch, p_what, p_before, p_after, p_me) $$;

-- ───────────────────────── the screens' own functions ─────────────────────────
create function hospital_bill.settings_json(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('service_percent', service_percent, 'stamp_amount', stamp_amount, 'service_bearer', service_bearer, 'stamp_bearer', stamp_bearer, 'damaged_return', damaged_return, 'orders_waiting', orders_waiting,
    'commercial_no', commercial_no, 'tax_no', tax_no, 'license_no', license_no) from hospital_bill.branches where branch_id = p_branch $$;
create function hospital_bill.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', c.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('doctor', hospital.has_duty(p_branch, array['leave_doctor']), 'nursing', hospital.has_duty(p_branch, array['leave_nursing']), 'pharmacy', hospital.has_duty(p_branch, array['leave_pharmacy']),
      'stores', hospital.has_duty(p_branch, array['leave_stores']), 'accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']),
      'ask', hospital.has_duty(p_branch, array['patient_accounts', 'hospital_reception']), 'approve', hospital_bill.approves(p_branch), 'setup', public.has_role('super_admin')),
    'head_filled', hospital_bill.head_filled(p_branch), 'settings', hospital_bill.settings_json(p_branch))
    from hospital_bill.branches b join case_file.branches c on c.branch_id = b.branch_id join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;
-- the branches where the caller may open these screens now. The dashboard asks this; an empty list = nothing is shown
create function public.hospital_bill_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar) order by l.sort, l.name_ar), '[]') from hospital_bill.branches b join clinic_finance.branch_list l on l.id = b.branch_id
    where hospital_bill.is_on(b.branch_id) and public.can_see_branch(b.branch_id) and (hospital.has_duty(b.branch_id, hospital_bill.duty_codes()) or hospital_bill.approves(b.branch_id)));
end $$;

create function hospital_bill.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital_bill.head(p_branch) || jsonb_build_object(
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort) from hospital.duties d where 'hospital_bill' = any(d.services)),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', hospital.who(x.by_id), 'what', x.what, 'before', x.before, 'after', x.after) order by x.id desc), '[]') from (select * from hospital_bill.setting_history where branch_id = p_branch order by id desc limit 60) x)) $$;
create function public.hospital_bill_setup(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital_bill.setup_access(p_branch); return hospital_bill.setup_board(p_branch); end $$;
create function public.hospital_bill_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := hospital_bill.setup_access(p_branch); a hospital.assignments; t text; k text; was jsonb; now_ jsonb; v_s numeric; v_m numeric;
begin
  perform 1 from hospital_bill.branches where branch_id = p_branch for update;
  if p_action = 'bill' then                                                  -- an empty choice = not decided
    v_s := hospital.num(p->>'service_percent', 0, 100, 'اكتب نسبة الخدمة الإدارية من 0 إلى 100'); v_m := hospital.num(p->>'stamp_amount', 0, 999999, 'اكتب مبلغ الدمغة بالأرقام');
    if v_s <> round(v_s, 2) or v_m <> round(v_m, 2) then raise exception 'رقمان عشريان على الأكثر'; end if;
    foreach k in array array['service_bearer', 'stamp_bearer'] loop if coalesce(p->>k, '') <> '' then perform hospital.pick(p->>k, array['patient', 'payer'], 'اختر من يتحملها'); end if; end loop;
    if coalesce(p->>'damaged_return', '') <> '' then perform hospital.pick(p->>'damaged_return', array['deduct', 'keep'], 'اختر حساب المرتجع التالف'); end if;
    perform hospital.pick(p->>'orders_waiting', array['warn', 'stop'], 'اختر ما يحدث للتحاليل والأشعة التي لم تُنفَّذ');
    was := hospital_bill.settings_json(p_branch);
    update hospital_bill.branches set service_percent = v_s, stamp_amount = v_m, service_bearer = nullif(p->>'service_bearer', ''), stamp_bearer = nullif(p->>'stamp_bearer', ''), damaged_return = nullif(p->>'damaged_return', ''), orders_waiting = p->>'orders_waiting', updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := hospital_bill.settings_json(p_branch); if now_ is distinct from was then perform hospital_bill.remember(p_branch, me, 'settings', was, now_); end if;
  elsif p_action = 'paper' then
    foreach k in array array['commercial_no', 'tax_no', 'license_no'] loop if length(btrim(coalesce(p->>k, ''))) > 60 then raise exception 'الرقم أطول من المسموح'; end if; end loop;
    was := hospital_bill.settings_json(p_branch);
    update hospital_bill.branches set commercial_no = btrim(coalesce(p->>'commercial_no', '')), tax_no = btrim(coalesce(p->>'tax_no', '')), license_no = btrim(coalesce(p->>'license_no', '')), updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := hospital_bill.settings_json(p_branch); if now_ is distinct from was then perform hospital_bill.remember(p_branch, me, 'settings', was, now_); end if;
  elsif p_action = 'assign' then
    select name into k from hospital.duties where code = p->>'duty' and 'hospital_bill' = any(services); if not found then raise exception 'اختر المهمة'; end if;
    select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform hospital_bill.remember(p_branch, me, 'assign', null, jsonb_build_object('duty', k, 'person', t));
  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty in (select code from hospital.duties where 'hospital_bill' = any(services)) and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform hospital_bill.remember(p_branch, me, 'unassign', jsonb_build_object('duty', (select name from hospital.duties where code = a.duty), 'person', hospital.who(a.admin_id)), null);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital_bill.setup_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital_bill from public, anon, authenticated;
-- grant-decision: hospital_bill.switch_time
-- grant-decision: hospital_bill.is_on
-- grant-decision: hospital_bill.head_filled
-- grant-decision: hospital_bill.approves
-- grant-decision: hospital_bill.duty_codes
-- grant-decision: hospital_bill.access
-- grant-decision: hospital_bill.setup_access
-- grant-decision: hospital_bill.remember
-- grant-decision: hospital_bill.settings_json
-- grant-decision: hospital_bill.head
-- grant-decision: hospital_bill.setup_board
revoke all on function public.hospital_bill_home(), public.hospital_bill_setup(uuid), public.hospital_bill_setup_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_bill_home(), public.hospital_bill_setup(uuid), public.hospital_bill_setup_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.hospital_bill_home
-- grant-decision: public.hospital_bill_setup
-- grant-decision: public.hospital_bill_setup_act

-- the first hospital: its row, switched OFF
insert into hospital_bill.branches(branch_id, bill_on) values ('b0000000-0000-4000-8000-000000000002', false);

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('hospital_bill.bills') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital_bill.access(uuid, text[])') is null then raise exception 'طبّق 20270102110000 الأول'; end if;
end $$;

-- ───────────────────────── tables ─────────────────────────
create table hospital_bill.orders (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital_bill.branches(branch_id), stay_id uuid not null, reason text not null check (reason in ('improved', 'transfer', 'against')),
  doctor text not null check (length(btrim(doctor)) between 2 and 120), follow_up date, report boolean not null, prescription boolean not null, advice boolean not null,
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), cancelled_by uuid references public.admins(id), cancelled_at timestamptz, cancel_reason text check (length(btrim(cancel_reason)) between 3 and 500),
  unique (id, branch_id), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), check (num_nonnulls(cancelled_by, cancelled_at, cancel_reason) in (0, 3))
);
create unique index orders_one on hospital_bill.orders(stay_id) where cancelled_at is null;
create table hospital_bill.closings (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, part text not null check (part in ('nursing', 'pharmacy', 'stores')), handed_by text not null default '' check (length(handed_by) <= 120),
  note text not null default '' check (length(note) <= 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  undone_by uuid references public.admins(id), undone_at timestamptz, undo_reason text check (length(btrim(undo_reason)) between 3 and 500),
  unique (id, branch_id), foreign key (order_id, branch_id) references hospital_bill.orders(id, branch_id), check (num_nonnulls(undone_by, undone_at, undo_reason) in (0, 3))
);
create unique index closings_one on hospital_bill.closings(order_id, part) where undone_at is null;
-- what was given out, used and returned. line_id = the line of the account it comes off; null = something that is not on the account (a record only)
create table hospital_bill.returns (
  id bigint generated always as identity primary key, branch_id uuid not null, closing_id uuid not null, line_id bigint references case_file.lines(id), name text not null check (length(btrim(name)) between 1 and 200),
  given numeric(12,3) not null check (given > 0), used numeric(12,3) not null check (used >= 0 and used <= given), state text check (state in ('sound', 'damaged')),
  foreign key (closing_id, branch_id) references hospital_bill.closings(id, branch_id), check ((used = given) = (state is null)), unique (closing_id, line_id)
);
create table hospital_bill.blood (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital_bill.branches(branch_id), line_id bigint not null references case_file.lines(id), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_by is null) = (ended_at is null))
);
create unique index blood_one on hospital_bill.blood(line_id) where ended_at is null;
-- the class the payer covers: the last row counts
create table hospital_bill.covers (
  id bigint generated always as identity primary key, branch_id uuid not null, account_id uuid not null, class_id integer not null, by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  foreign key (account_id, branch_id) references case_file.accounts(id, branch_id), foreign key (class_id, branch_id) references case_file.classes(id, branch_id)
);
-- an item the payer refused and that was used: patient accounts decide and write how
create table hospital_bill.settled (
  branch_id uuid not null, account_id uuid not null, ref text not null, reason text not null check (length(btrim(reason)) between 3 and 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  primary key (account_id, ref), foreign key (account_id, branch_id) references case_file.accounts(id, branch_id)
);
create table hospital_bill.bills (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital_bill.branches(branch_id), stay_id uuid not null unique, account_id uuid not null unique, order_id uuid not null unique, no text not null,
  about jsonb not null,                                                        -- the patient, the stay and the payer as they were when it was issued
  total numeric(12,2) not null, payer numeric(12,2) not null, patient numeric(12,2) not null, is_test boolean not null, by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  unique (branch_id, no), unique (id, branch_id), foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), foreign key (account_id, branch_id) references case_file.accounts(id, branch_id),
  foreign key (order_id, branch_id) references hospital_bill.orders(id, branch_id), check (payer + patient = total)
);
create table hospital_bill.bill_lines (
  id bigint generated always as identity primary key, branch_id uuid not null, bill_id uuid not null, line_id bigint references case_file.lines(id), grp text not null, name text not null, detail text not null default '', note text not null default '',
  qty numeric(12,3) not null, unit_price numeric(12,2), amount numeric(12,2) not null, payer numeric(12,2) not null, patient numeric(12,2) not null, seen numeric(12,2), line_at timestamptz,   -- seen = the amount of the account's line then
  unique (id, bill_id), foreign key (bill_id, branch_id) references hospital_bill.bills(id, branch_id), check (payer + patient = amount)
);
create index bill_lines_bill on hospital_bill.bill_lines(bill_id);
create table hospital_bill.files (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital_bill.branches(branch_id), mime text not null check (mime in ('image/jpeg', 'image/png', 'image/webp')), bytes bytea not null check (octet_length(bytes) between 100 and 1500000),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (id, branch_id)
);
create table hospital_bill.notes (
  id bigint generated always as identity primary key, branch_id uuid not null, bill_id uuid not null, no text not null, bill_line_id bigint, line_id bigint references case_file.lines(id), seen numeric(12,2),
  grp text not null, name text not null check (length(btrim(name)) between 2 and 200), was numeric(12,2) not null, amount numeric(12,2) not null check (amount >= 0), payer numeric(12,2) not null, patient numeric(12,2) not null,   -- payer, patient = the DIFFERENCE on each
  reason text not null check (length(btrim(reason)) between 3 and 500), file_id uuid, by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  ok boolean, decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text check (length(decide_note) <= 500),
  unique (branch_id, no), foreign key (bill_id, branch_id) references hospital_bill.bills(id, branch_id), foreign key (bill_line_id, bill_id) references hospital_bill.bill_lines(id, bill_id), foreign key (file_id, branch_id) references hospital_bill.files(id, branch_id),
  check (payer + patient = amount - was), check (num_nonnulls(ok, decided_by, decided_at) in (0, 3)), check (decided_by <> by_id)
);
create index notes_bill on hospital_bill.notes(bill_id);
create unique index notes_one_open on hospital_bill.notes(bill_line_id) where ok is null;
create unique index notes_one_open_new on hospital_bill.notes(line_id) where ok is null and bill_line_id is null;
-- where a payment of the case file was taken. A record: no safe is touched
create table hospital_bill.taken (
  payment_id uuid primary key references case_file.payments(id), branch_id uuid not null references hospital_bill.branches(branch_id), safe text not null check (safe in ('main', 'branch')),
  by_id uuid not null references public.admins(id), at timestamptz not null default now()
);
create table hospital_bill.refunds (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, bill_id uuid not null, amount numeric(12,2) not null check (amount > 0), reason text not null check (length(btrim(reason)) between 3 and 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  ok boolean, decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text check (length(decide_note) <= 500), receipt_no text check (length(btrim(receipt_no)) between 1 and 60), paid_by uuid references public.admins(id), paid_at timestamptz,
  foreign key (bill_id, branch_id) references hospital_bill.bills(id, branch_id), check (num_nonnulls(ok, decided_by, decided_at) in (0, 3)), check (decided_by <> by_id), check (num_nonnulls(receipt_no, paid_by, paid_at) in (0, 3)), check (paid_at is null or ok)
);
create unique index refunds_one_open on hospital_bill.refunds(bill_id) where ok is null or (ok and paid_at is null);
create unique index refunds_receipt on hospital_bill.refunds(branch_id, receipt_no);
-- the papers the patient took and his signed acknowledgement; permit_id = the permit that was issued on them
create table hospital_bill.papers (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, bill_id uuid not null, items jsonb not null, taker text not null check (taker in ('patient', 'companion')), taker_name text not null check (length(btrim(taker_name)) between 2 and 200),
  sig text, file_id uuid, by_id uuid not null references public.admins(id), at timestamptz not null default now(), permit_id uuid unique references hospital.patient_permits(id),
  check (sig is not null or file_id is not null), foreign key (bill_id, branch_id) references hospital_bill.bills(id, branch_id), foreign key (file_id, branch_id) references hospital_bill.files(id, branch_id)
);
create table hospital_bill.audit (
  id bigint generated always as identity primary key, branch_id uuid not null, stay_id uuid not null, at timestamptz not null default now(), actor_id uuid not null references public.admins(id), action text not null, what jsonb not null default '{}', reason text not null default '',
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id)
);
create index audit_stay on hospital_bill.audit(stay_id, id desc);
alter table hospital_bill.orders enable row level security;
alter table hospital_bill.closings enable row level security;
alter table hospital_bill.returns enable row level security;
alter table hospital_bill.blood enable row level security;
alter table hospital_bill.covers enable row level security;
alter table hospital_bill.settled enable row level security;
alter table hospital_bill.bills enable row level security;
alter table hospital_bill.bill_lines enable row level security;
alter table hospital_bill.files enable row level security;
alter table hospital_bill.notes enable row level security;
alter table hospital_bill.taken enable row level security;
alter table hospital_bill.refunds enable row level security;
alter table hospital_bill.papers enable row level security;
alter table hospital_bill.audit enable row level security;
revoke all on hospital_bill.orders, hospital_bill.closings, hospital_bill.returns, hospital_bill.blood, hospital_bill.covers, hospital_bill.settled, hospital_bill.bills, hospital_bill.bill_lines, hospital_bill.files, hospital_bill.notes, hospital_bill.taken, hospital_bill.refunds, hospital_bill.papers, hospital_bill.audit from public, anon, authenticated;

-- nothing is deleted, and nothing that was written changes, whoever writes. An answer (a decision, a cancellation, the number of a receipt) is written once in the columns that wait for it
create function hospital_bill.keep() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare o jsonb; n jsonb;
begin
  if tg_op = 'DELETE' then raise exception 'لا يُحذف شيء من الفاتورة وخطوات الخروج'; end if;
  o := to_jsonb(old); n := to_jsonb(new);
  if exists (select 1 from jsonb_each(o) x where n->x.key is distinct from x.value and (x.value <> 'null'::jsonb or not coalesce(x.key = any(tg_argv), false))) then raise exception 'لا يتغير ما سُجِّل. بعد الإصدار يكون التصحيح بإشعار معتمد'; end if;
  return new;
end $$;
create trigger keep before update or delete on hospital_bill.orders for each row execute function hospital_bill.keep('cancelled_by', 'cancelled_at', 'cancel_reason');
create trigger keep before update or delete on hospital_bill.closings for each row execute function hospital_bill.keep('undone_by', 'undone_at', 'undo_reason');
create trigger keep before update or delete on hospital_bill.returns for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.blood for each row execute function hospital_bill.keep('ended_by', 'ended_at');
create trigger keep before update or delete on hospital_bill.covers for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.settled for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.bills for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.bill_lines for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.files for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.notes for each row execute function hospital_bill.keep('ok', 'decided_by', 'decided_at', 'decide_note');
create trigger keep before update or delete on hospital_bill.taken for each row execute function hospital_bill.keep();
create trigger keep before update or delete on hospital_bill.refunds for each row execute function hospital_bill.keep('ok', 'decided_by', 'decided_at', 'decide_note', 'receipt_no', 'paid_by', 'paid_at');
create trigger keep before update or delete on hospital_bill.papers for each row execute function hospital_bill.keep('permit_id');
create trigger keep before update or delete on hospital_bill.audit for each row execute function hospital_bill.keep();

create function hospital_bill.log(p_branch uuid, p_stay uuid, p_me uuid, p_action text, p_what jsonb default '{}', p_reason text default '') returns void language sql security definer set search_path = pg_catalog, public as $$
  insert into hospital_bill.audit(branch_id, stay_id, actor_id, action, what, reason) values (p_branch, p_stay, p_me, p_action, p_what, coalesce(p_reason, '')) $$;
create function hospital_bill.money(v numeric) returns text language sql immutable set search_path = pg_catalog as $$ select to_char(v, case when v = trunc(v) then 'FM999,999,990' else 'FM999,999,990.00' end) || ' ج.م' $$;
create function hospital_bill.file_add(p_branch uuid, p_data jsonb, p_me uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare b bytea; v uuid; m text := p_data->>'mime';
begin
  if jsonb_typeof(p_data) is distinct from 'object' or coalesce(p_data->>'b64', '') = '' then raise exception 'أرفق الصورة'; end if;
  if length(p_data->>'b64') > 2100000 then raise exception 'الصورة أكبر من المسموح'; end if;
  begin b := decode(p_data->>'b64', 'base64'); exception when others then raise exception 'الصورة غير صالحة'; end;
  if coalesce(case when m = 'image/jpeg' then substr(b, 1, 3) = '\xffd8ff'::bytea when m = 'image/png' then substr(b, 1, 4) = '\x89504e47'::bytea when m = 'image/webp' then substr(b, 9, 4) = '\x57454250'::bytea end, false) is not true or octet_length(b) < 100 then raise exception 'الصورة غير صالحة'; end if;
  if octet_length(b) > 1500000 then raise exception 'الصورة أكبر من المسموح'; end if;
  insert into hospital_bill.files(branch_id, mime, bytes, by_id) values (p_branch, m, b, p_me) returning id into v; return v;
end $$;

-- ───────────────────────── what the account holds, as the bill reads it ─────────────────────────
-- THE ONE PLACE that reads the lines of the account. One row for each line with its approved corrections; a line taken back by its source is not here.
--   seen = what the account says now · amount = after the returns · payer, patient = the two parts, null while the payer's percentage is not written
--   problem: price (no price) · damaged (a damaged return nobody decided about) · cover (the class the payer covers has no price)
create function hospital_bill.items(a case_file.accounts) returns table (line_id bigint, source text, grp text, name text, detail text, note text, given numeric, qty numeric, unit_price numeric, at timestamptz, seen numeric, amount numeric, payer numeric, patient numeric, problem text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with l as materialized (select x.* from jsonb_to_recordset(case_file.one(a)->'lines') as x(id bigint, grp text, source text, name text, detail text, qty numeric, unit_price numeric, amount numeric, class text, bearer text, state text, reversed boolean, reverses bigint, corrects bigint, at timestamptz)),
  fix as (select corrects id, sum(amount) v from l where corrects is not null and state = 'on' group by corrects),
  inside as materialized (select o.name from case_file.from_operations(a) o where o.ref like 'op:%:recovery'),                 -- recovery: inside opening the operating room
  -- how a day case is priced: by its own price, or as a share of the stay. The column came with 20270102100000; without it, its own price, as it was
  y as (select s.payer = 'cash' cash, case when s.kind = 'day_case' and coalesce((select to_jsonb(k)->>'day_case' from case_file.branches k where k.branch_id = s.branch_id), 'own') = 'own' then 'day_case' else 'stay' end kind, b.damaged_return, (select c.class_id from hospital_bill.covers c where c.account_id = a.id order by c.id desc limit 1) cover from inpatient.stays s join hospital_bill.branches b on b.branch_id = s.branch_id where s.id = a.stay_id),
  one as (select l.*, fix.v is not null fixed, l.amount is null and fix.v is null and l.source = 'operation' and l.name in (select i.name from inside i) free, case when l.amount is null and fix.v is null then null else coalesce(l.amount, 0) + coalesce(fix.v, 0) end net
      from l left join fix on fix.id = l.id where l.state = 'on' and not l.reversed and l.reverses is null and l.corrects is null),
  two as (select one.*, case when b.id is not null then 'blood' else one.grp end g, coalesce(r.given - r.used, 0) back, r.state back_state, coalesce(r.given > r.used and (r.state = 'sound' or one.grp = 'drugs' or y.damaged_return = 'deduct'), false) off,   -- medicine counts when it is given to the patient
        r.given > r.used and r.state = 'damaged' and one.grp <> 'drugs' and y.damaged_return is null and one.net > 0 undecided
      from one cross join y left join hospital_bill.blood b on b.line_id = one.id and b.ended_at is null
      left join lateral (select q.given, q.used, q.state from hospital_bill.returns q join hospital_bill.closings k on k.id = q.closing_id and k.undone_at is null join hospital_bill.orders o on o.id = k.order_id and o.cancelled_at is null where q.line_id = one.id order by q.id desc limit 1) r on true),
  three as (select two.*, case when free then 0 when net is null then null when off then round(net * greatest(two.qty - back, 0) / two.qty, 2) else net end amt from two),
  -- a day in a class above the one the payer covers: what it costs more is the patient's
  four as (select three.*, d.own, d.cov, y.cash, y.cover from three cross join y
      left join lateral (select case_file.price_at(c.id, y.kind, three.at) own, case_file.price_at(y.cover, y.kind, three.at) cov from case_file.classes c
        where c.branch_id = a.branch_id and c.name = three.class and three.source = 'day' and not y.cash and y.cover is not null and c.id <> y.cover) d on true),
  five as (select four.*, case when own is null or own <= 0 or cov >= own then amt else round(amt * cov / own, 2) end covered, own > 0 and cov is null cover_open from four)
  select id, source, g, name, coalesce(detail, ''), concat_ws(' · ', case when fixed then 'بعد التصحيح' end, case when free then 'ضمن فتح غرفة العمليات' end, case when back > 0 then 'المرتجع ' || trim_scale(back) || case when off then '' else ' تالف، لم يُخصم' end end, case when covered < amt then 'فرق الدرجة على المريض ' || hospital_bill.money(amt - covered) end),
      qty, case when off then greatest(qty - back, 0) else qty end, unit_price, at, case when free then 0 else net end, amt, p.v, amt - p.v, case when amt is null then 'price' when undecided then 'damaged' when cover_open then 'cover' end
    from five cross join lateral (select case when cash or g in ('companion', 'room') or bearer = 'patient' then 0 when bearer = 'payer' then covered else round(covered * a.payer_share / 100, 2) end v) p order by at, id $$;

create function hospital_bill.ops_open(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x), '[]') from (
    select jsonb_build_object('name', o.name, 'why', 'العملية لم تُغلق') x from hospital.operations o where o.branch_id = a.branch_id and o.stay_id = a.stay_id and o.cancelled_at is null and o.in_at is not null and o.closed_at is null
    union all select jsonb_build_object('name', r.item, 'why', r.waits, 'ref', case when r.waits = 'رفضت الجهة' then r.source end) from hospital.operations o cross join lateral hospital.operation_account(o.branch_id, o.id) r
      where o.branch_id = a.branch_id and o.stay_id = a.stay_id and o.closed_at is not null and r.waits is not null and not exists (select 1 from hospital_bill.settled s where s.account_id = a.id and s.ref = r.source)) q $$;

create function hospital_bill.groups(p_lines jsonb) returns jsonb language sql immutable set search_path = pg_catalog as $$
  select coalesce(jsonb_agg(jsonb_build_object('grp', g, 'total', t, 'payer', e, 'patient', p) order by n), '[]') from (select x->>'grp' g, sum((x->>'amount')::numeric) t, case when bool_and(x->>'payer' is not null or x->>'amount' is null) then sum((x->>'payer')::numeric) end e,
      case when bool_and(x->>'patient' is not null or x->>'amount' is null) then sum((x->>'patient')::numeric) end p, coalesce(array_position(array['stay', 'medical', 'supplies', 'drugs', 'blood', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other', 'service', 'stamp'], x->>'grp'), 12) n
    from jsonb_array_elements(p_lines) x group by 1, n) q $$;
-- is the payer's approval, as the case file holds it, enough for this amount?
create function hospital_bill.approval(a case_file.accounts, p_payer numeric) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when a.limit_amount is null and a.limit_days is null then jsonb_build_object('k', 'approval', 'ok', false, 't', 'موافقة الجهة غير مسجلة', 's', 'تُكتب في ملف الحالة قبل إصدار الفاتورة')
    else jsonb_build_object('k', 'approval', 'ok', p_payer <= coalesce(a.limit_amount, p_payer) and d.n <= coalesce(a.limit_days, d.n), 't', case when p_payer <= coalesce(a.limit_amount, p_payer) and d.n <= coalesce(a.limit_days, d.n) then 'موافقة الجهة تغطي الحساب' else 'موافقة الجهة لا تغطي الحساب' end,
      's', concat_ws('، ', case when a.limit_amount is not null then hospital_bill.money(p_payer) || ' من ' || hospital_bill.money(a.limit_amount) end, case when a.limit_days is not null then 'الأيام ' || d.n || ' من ' || a.limit_days end)) end
    from (select (case_file.sums(a)->>'days')::int n) d $$;
-- the bill as it would be now, with every condition of its issue: {lines, groups, total, payer, patient, base, checks: [{k, ok, t, s}]}
create function hospital_bill.draft(a case_file.accounts) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare y inpatient.stays; b hospital_bill.branches; o hospital_bill.orders; l jsonb; c jsonb := '[]'; base numeric; v numeric; t numeric; e numeric; q numeric; cash boolean; k text; w text; j jsonb; s jsonb; z timestamptz; n integer;
begin
  select * into strict y from inpatient.stays where id = a.stay_id; select * into strict b from hospital_bill.branches where branch_id = a.branch_id; cash := y.payer = 'cash';
  select * into o from hospital_bill.orders where stay_id = y.id and cancelled_at is null;
  select coalesce(jsonb_agg(to_jsonb(i)), '[]'), coalesce(sum(i.amount) filter (where i.grp not in ('drugs', 'blood', 'doctors')), 0) into l, base from hospital_bill.items(a) i;
  v := round(base * b.service_percent / 100, 2);
  if v > 0 then w := case when cash then 'patient' else b.service_bearer end;
    l := l || jsonb_build_object('grp', 'service', 'name', 'الخدمة الإدارية ' || trim_scale(b.service_percent) || '%', 'detail', 'من ' || hospital_bill.money(base) || ' بدون الأدوية والدم وأتعاب الأطباء', 'note', '', 'qty', 1, 'unit_price', v, 'amount', v, 'payer', case w when 'payer' then v when 'patient' then 0 end, 'patient', case w when 'payer' then 0 when 'patient' then v end); end if;
  if b.stamp_amount > 0 then w := case when cash then 'patient' else b.stamp_bearer end;
    l := l || jsonb_build_object('grp', 'stamp', 'name', 'الدمغة', 'detail', 'مبلغ ثابت على الفاتورة', 'note', '', 'qty', 1, 'unit_price', b.stamp_amount, 'amount', b.stamp_amount, 'payer', case w when 'payer' then b.stamp_amount when 'patient' then 0 end, 'patient', case w when 'payer' then 0 when 'patient' then b.stamp_amount end); end if;
  select coalesce(sum((x->>'amount')::numeric), 0), sum((x->>'payer')::numeric), sum((x->>'patient')::numeric) into t, e, q from jsonb_array_elements(l) x;
  if exists (select 1 from jsonb_array_elements(l) x where x->>'amount' is not null and x->>'payer' is null) then e := null; q := null; end if;

  c := c || jsonb_build_object('k', 'order', 'ok', o.id is not null, 't', 'أمر الخروج من الطبيب', 's', to_jsonb(o.at));
  foreach k in array array['nursing', 'pharmacy', 'stores'] loop
    select g.at into z from hospital_bill.closings g where g.order_id = o.id and g.part = k and g.undone_at is null; if not found then z := null; end if;
    c := c || jsonb_build_object('k', k, 'ok', z is not null, 't', case k when 'nursing' then 'التمريض أغلق الطلبات' when 'pharmacy' then 'الصيدلية أكدت المرتجعات' else 'المخزن أكد المرتجعات' end, 's', to_jsonb(z));
  end loop;
  s := case_file.sums(a);
  c := c || jsonb_build_object('k', 'waiting', 'ok', (s->>'waiting')::int = 0, 't', 'لا توجد بنود تنتظر الاعتماد', 's', case when (s->>'waiting')::int > 0 then 'العدد ' || (s->>'waiting') end);
  select string_agg(x->>'name', '، ') into w from jsonb_array_elements(l) x where x->>'problem' = 'price';
  c := c || jsonb_build_object('k', 'price', 'ok', w is null, 't', case when w is null then 'كل البنود لها سعر' else 'بنود بلا سعر' end, 's', w);
  j := hospital_bill.ops_open(a);
  if j <> '[]' then c := c || jsonb_build_object('k', 'operations', 'ok', false, 't', 'عملية لم يكتمل حسابها', 's', (select string_agg((x->>'name') || ': ' || (x->>'why'), '، ') from jsonb_array_elements(j) x), 'open', j); end if;
  if exists (select 1 from jsonb_array_elements(l) x where x->>'problem' = 'damaged') then c := c || jsonb_build_object('k', 'damaged', 'ok', false, 't', 'مرتجع تالف لم يُحدد حسابه', 's', 'يحدده السوبر أدمن في إعدادات الفاتورة: يُخصم من الفاتورة أو يبقى عليها'); end if;
  -- asked for and not carried out yet: it is not in the bill. Named here; the setting says whether it also stops the issue. (The account lists these since 20270102100000; before it, an order is a line already)
  select string_agg(x->>'name', '، ') into w from jsonb_array_elements(coalesce(case_file.one(a)->'orders_waiting', '[]')) x;
  if w is not null then c := c || jsonb_build_object('k', 'orders', 'ok', b.orders_waiting = 'warn', 'warn', true, 't', 'تحاليل أو أشعة لم تُنفَّذ بعد، وليست في الفاتورة', 's', w); end if;
  if not cash then
    c := c || jsonb_build_object('k', 'share', 'ok', a.payer_share is not null, 't', 'نسبة الجهة محددة', 's', case when a.payer_share is null then 'تُكتب في ملف الحالة' else trim_scale(a.payer_share) || '%' end);
    if exists (select 1 from jsonb_array_elements(l) x where x->>'source' = 'day' and (x->>'amount')::numeric > 0) then
      select d.name into w from hospital_bill.covers v2 join case_file.classes d on d.id = v2.class_id where v2.account_id = a.id order by v2.id desc limit 1; if not found then w := null; end if;
      c := c || jsonb_build_object('k', 'cover', 'ok', w is not null and not exists (select 1 from jsonb_array_elements(l) x where x->>'problem' = 'cover'), 't', 'درجة الغرفة التي تغطيها الجهة', 's', case when w is null then 'لم تُحدد. فرق الدرجة على المريض' when exists (select 1 from jsonb_array_elements(l) x where x->>'problem' = 'cover') then w || ' بلا سعر' else w end);
    end if;
    if (v > 0 and b.service_bearer is null) or (b.stamp_amount > 0 and b.stamp_bearer is null) then c := c || jsonb_build_object('k', 'bearer', 'ok', false, 't', 'لم يُحدد من يتحمل ' || concat_ws(' و', case when v > 0 and b.service_bearer is null then 'الخدمة الإدارية' end, case when b.stamp_amount > 0 and b.stamp_bearer is null then 'الدمغة' end), 's', 'يحدده السوبر أدمن في إعدادات الفاتورة: المريض أو الجهة'); end if;
    if e > 0 then c := c || hospital_bill.approval(a, e); end if;
  end if;
  return jsonb_build_object('lines', l, 'groups', hospital_bill.groups(l), 'total', t, 'payer', e, 'patient', q, 'base', base, 'checks', c, 'ready', not exists (select 1 from jsonb_array_elements(c) x where not (x->>'ok')::boolean));
end $$;

-- ───────────────────────── after the issue ─────────────────────────
-- the bill with its approved notes, against what was paid: left > 0 = the patient owes · left < 0 = he paid more
create function hospital_bill.now_sums(b hospital_bill.bills) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('total', b.total + n.e + n.p, 'payer', b.payer + n.e, 'patient', b.patient + n.p, 'paid', q.paid, 'returned', r.v, 'left', b.patient + n.p - q.paid + r.v, 'waiting', n.w, 'refund', r.w)
    from (select coalesce(sum(payer) filter (where ok), 0) e, coalesce(sum(patient) filter (where ok), 0) p, count(*) filter (where ok is null) w from hospital_bill.notes where bill_id = b.id) n,
      (select coalesce(sum(amount) filter (where paid_at is not null), 0) v, coalesce(sum(amount) filter (where paid_at is null and ok is distinct from false), 0) w from hospital_bill.refunds where bill_id = b.id) r,
      (select (case_file.sums(a)->>'paid')::numeric paid from case_file.accounts a where a.id = b.account_id) q $$;
-- what the account says now and the bill does not: a line that came after the issue, or one whose amount changed. A note that answers it writes what it saw
create function hospital_bill.late(b hospital_bill.bills) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with known as (select distinct on (line_id) line_id, seen from (select line_id, seen, 0::bigint n from hospital_bill.bill_lines where bill_id = b.id and line_id is not null union all select line_id, seen, id from hospital_bill.notes where bill_id = b.id and ok and line_id is not null) q order by line_id, n desc),
    cur as materialized (select i.* from case_file.accounts a cross join lateral hospital_bill.items(a) i where a.id = b.account_id)
  select coalesce(jsonb_agg(jsonb_build_object('line', coalesce(c.line_id, k.line_id), 'bill_line', l.id, 'name', coalesce(c.name, l.name), 'grp', coalesce(c.grp, l.grp), 'seen', k.seen, 'now', case when c.line_id is null then 0 else c.seen end, 'at', c.at) order by coalesce(c.line_id, k.line_id)), '[]')
    from known k full join cur c on c.line_id = k.line_id left join hospital_bill.bill_lines l on l.bill_id = b.id and l.line_id = k.line_id
   where case when k.line_id is null then c.seen is distinct from 0 else (case when c.line_id is null then 0 else c.seen end) is distinct from k.seen end $$;
create function hospital_bill.last_permit(p_stay uuid) returns hospital.patient_permits language sql stable security definer set search_path = pg_catalog, public as $$
  select q from hospital.patient_permits q where q.stay_id = p_stay and q.kind = 'exit' order by q.state = 'refused', q.issued_at desc limit 1 $$;
-- every condition of the permit but the papers, which are signed with it
create function hospital_bill.permit_checks(p_stay uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o hospital_bill.orders; b hospital_bill.bills; a case_file.accounts; s jsonb; j jsonb; c jsonb; r record;
begin
  select * into o from hospital_bill.orders where stay_id = p_stay and cancelled_at is null; select * into b from hospital_bill.bills where stay_id = p_stay;
  c := jsonb_build_array(jsonb_build_object('k', 'order', 'ok', o.id is not null, 't', 'أمر الخروج من الطبيب', 's', to_jsonb(o.at)), jsonb_build_object('k', 'bill', 'ok', b.id is not null, 't', 'الفاتورة النهائية', 's', to_jsonb(b.at)));
  if b.id is null then return c; end if;
  s := hospital_bill.now_sums(b); select z.receipt_no, z.received_at into r from case_file.payments z where z.account_id = b.account_id and z.state = 'paid' order by z.received_at desc limit 1;
  c := c || jsonb_build_object('k', 'left', 'ok', (s->>'left')::numeric <= 0, 't', case when (s->>'left')::numeric > 0 then 'المتبقي على المريض ' || hospital_bill.money((s->>'left')::numeric) else 'المتبقي على المريض: لا شيء' end, 's', case when (s->>'left')::numeric > 0 then 'لم يُسدَّد بعد' when r.receipt_no is not null then 'إيصال ' || r.receipt_no end);
  if (s->>'waiting')::int > 0 then c := c || jsonb_build_object('k', 'notes', 'ok', false, 't', 'إشعار تصحيح ينتظر الاعتماد', 's', 'العدد ' || (s->>'waiting')); end if;
  j := hospital_bill.late(b);
  if j <> '[]' then c := c || jsonb_build_object('k', 'late', 'ok', false, 't', 'بنود وصلت بعد الإصدار', 's', (select string_agg(x->>'name', '، ') from jsonb_array_elements(j) x)); end if;
  if (s->>'payer')::numeric > 0 then select * into a from case_file.accounts where id = b.account_id; j := hospital_bill.approval(a, (s->>'payer')::numeric); c := c || (j || jsonb_build_object('t', case when (j->>'ok')::boolean then 'نصيب الجهة: موافقة مسجلة' else j->>'t' end)); end if;
  if not exists (select 1 from hospital.branches h join hospital.branch_services v on v.branch_id = h.branch_id and v.service = 'security' and v.is_on where h.branch_id = b.branch_id and h.support_on) then c := c || jsonb_build_object('k', 'gate', 'ok', false, 't', 'خدمة الأمن لا تعمل في المستشفى', 's', 'الأمن هو من يطابق الإذن عند البوابة'); end if;
  return c;
end $$;
-- the one permit table of the hospital obeys this way out. While the switch is off it changes nothing
create function hospital_bill.permit_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare w text; b hospital_bill.bills; s jsonb;
begin
  if new.kind <> 'exit' or not hospital_bill.is_on(new.branch_id) then return new; end if;
  if tg_op = 'INSERT' then
    if not hospital.has_duty(new.branch_id, array['patient_accounts']) then raise exception 'إذن الخروج تصدره حسابات المرضى بعد إغلاق الفاتورة' using errcode = '42501'; end if;
    select x->>'t' into w from jsonb_array_elements(hospital_bill.permit_checks(new.stay_id)) x where not (x->>'ok')::boolean limit 1;
    if w is not null then raise exception 'لا يصدر إذن الخروج. ناقص: %', w; end if;
    if not exists (select 1 from hospital_bill.papers q join hospital_bill.bills z on z.id = q.bill_id where z.stay_id = new.stay_id and q.permit_id is null and q.at > now() - interval '5 minutes') then raise exception 'لا يصدر إذن الخروج. ناقص: إقرار الخروج الموقّع'; end if;
  elsif new.state = 'used' and old.state = 'issued' and old.issued_at >= (select on_since from hospital_bill.branches where branch_id = new.branch_id) then
    select * into b from hospital_bill.bills where stay_id = new.stay_id; if b.id is null then raise exception 'لا توجد فاتورة لهذا المريض. يرجع إلى حسابات المرضى'; end if;
    s := hospital_bill.now_sums(b); if (s->>'left')::numeric > 0 or (s->>'waiting')::int > 0 then raise exception 'الحساب لم يعد مسددًا. يرجع المريض إلى حسابات المرضى'; end if;
  end if;
  return new;
end $$;
create trigger hospital_bill_guard before insert or update of state on hospital.patient_permits for each row execute function hospital_bill.permit_guard();

-- ───────────────────────── reading ─────────────────────────
create function hospital_bill.steps(p_stay uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o hospital_bill.orders; b hospital_bill.bills; q hospital.patient_permits; p jsonb; s jsonb;
begin
  select * into o from hospital_bill.orders where stay_id = p_stay and cancelled_at is null; select * into b from hospital_bill.bills where stay_id = p_stay; q := hospital_bill.last_permit(p_stay);
  select coalesce(jsonb_object_agg(g.part, jsonb_build_object('at', g.at, 'by', hospital.who(g.by_id), 'handed_by', g.handed_by, 'note', g.note, 'items', (select coalesce(jsonb_agg(jsonb_build_object('name', r.name, 'given', r.given, 'used', r.used, 'state', r.state) order by r.id), '[]') from hospital_bill.returns r where r.closing_id = g.id))), '{}')
    into p from hospital_bill.closings g where g.order_id = o.id and g.undone_at is null;
  if b.id is not null then s := hospital_bill.now_sums(b); end if;
  return jsonb_build_object('order', case when o.id is not null then jsonb_build_object('id', o.id, 'reason', o.reason, 'doctor', o.doctor, 'follow_up', o.follow_up, 'report', o.report, 'prescription', o.prescription, 'advice', o.advice, 'by', hospital.who(o.by_id), 'at', o.at) end, 'parts', p,
    'billed', case when b.id is not null then jsonb_build_object('no', b.no, 'at', b.at, 'by', hospital.who(b.by_id)) end, 'settled', coalesce((s->>'left')::numeric <= 0, false),
    'settled_at', (select max(z.received_at) from case_file.payments z where z.account_id = b.account_id and z.state = 'paid'),
    'permit', case when q.id is not null then jsonb_build_object('no', q.no, 'at', q.issued_at, 'by', hospital.who(q.issued_by), 'state', q.state, 'gate_at', q.checked_at, 'gate_by', hospital.who(q.checked_by)) end);
end $$;
create function hospital_bill.stay_row(y inpatient.stays) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('stay', y.id, 'patient', p.full_name, 'file_no', p.patient_code, 'place', g.place, 'bed', g.bed, 'doctor', y.doctor, 'kind', y.kind, 'started_at', y.started_at, 'expected_end', y.expected_end, 'ended_at', y.ended_at, 'payer_kind', y.payer, 'payer_name', case when y.source = 'entity' then y.source_name else '' end)
    from public.patients p left join lateral (select u.name || ' · ' || d.name place, d.name bed from inpatient.stay_beds b join inpatient.beds d on d.id = b.bed_id join inpatient.units u on u.id = d.unit_id where b.stay_id = y.id order by b.started_at desc, b.id desc limit 1) g on true where p.id = y.patient_id and p.branch_id = y.branch_id $$;
create function hospital_bill.note_json(n hospital_bill.notes) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', n.id, 'no', n.no, 'bill_line', n.bill_line_id, 'line', n.line_id, 'grp', n.grp, 'name', n.name, 'was', n.was, 'amount', n.amount, 'payer', n.payer, 'patient', n.patient, 'reason', n.reason, 'file', n.file_id, 'by', hospital.who(n.by_id), 'at', n.at,
    'mine', n.by_id = public.my_admin_id(), 'ok', n.ok, 'decided_by', hospital.who(n.decided_by), 'decided_at', n.decided_at, 'decide_note', n.decide_note) $$;
create function hospital_bill.refund_json(r hospital_bill.refunds) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', r.id, 'amount', r.amount, 'reason', r.reason, 'by', hospital.who(r.by_id), 'at', r.at, 'mine', r.by_id = public.my_admin_id(), 'ok', r.ok, 'decided_by', hospital.who(r.decided_by), 'decided_at', r.decided_at, 'decide_note', r.decide_note, 'receipt', r.receipt_no, 'paid_by', hospital.who(r.paid_by), 'paid_at', r.paid_at) $$;
-- the lists. An amount is here only for who collects it or approves it
create function hospital_bill.board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b jsonb := hospital_bill.head(p_branch); v_open boolean := public.patient_branch_ok(p_branch);   -- not v_open = the financial manager standing in: the requests only, without a patient
begin
  b := b || jsonb_build_object('blind', not v_open, 'cases', '[]'::jsonb, 'inside', '[]'::jsonb, 'left', '[]'::jsonb);
  if v_open then b := b || jsonb_build_object(
    'cases', (select coalesce(jsonb_agg(hospital_bill.stay_row(y) || hospital_bill.steps(y.id) order by o.at nulls last, y.expected_end), '[]') from inpatient.stays y left join hospital_bill.orders o on o.stay_id = y.id and o.cancelled_at is null
      where y.branch_id = p_branch and y.ended_at is null and (o.id is not null or hospital.day(y.expected_end) <= hospital.day(now()))),
    'inside', (select coalesce(jsonb_agg(hospital_bill.stay_row(y) order by y.started_at), '[]') from inpatient.stays y where y.branch_id = p_branch and y.ended_at is null and hospital.day(y.expected_end) > hospital.day(now()) and not exists (select 1 from hospital_bill.orders o where o.stay_id = y.id and o.cancelled_at is null)),
    'left', (select coalesce(jsonb_agg(hospital_bill.stay_row(y) || hospital_bill.steps(y.id) order by y.ended_at desc), '[]') from inpatient.stays y where y.branch_id = p_branch and y.ended_at > now() - interval '7 days' and exists (select 1 from hospital_bill.bills z where z.stay_id = y.id))); end if;
  if v_open and ((b #>> '{can,cash}')::boolean or (b #>> '{can,ask}')::boolean) then
    b := b || jsonb_build_object('payments', (select coalesce(jsonb_agg(case_file.pay_row(z) || hospital_bill.stay_row(y) || jsonb_build_object('safe', k.safe) order by z.state = 'waiting' desc, coalesce(z.received_at, z.asked_at) desc), '[]')
        from case_file.payments z join case_file.accounts a on a.id = z.account_id join inpatient.stays y on y.id = a.stay_id left join hospital_bill.taken k on k.payment_id = z.id where z.branch_id = p_branch and (z.state = 'waiting' or coalesce(z.received_at, z.cancelled_at) > now() - interval '7 days')));
  end if;
  if (b #>> '{can,cash}')::boolean or (b #>> '{can,approve}')::boolean or (b #>> '{can,accounts}')::boolean then
    b := b || jsonb_build_object('refunds', (select coalesce(jsonb_agg(hospital_bill.refund_json(r) || jsonb_build_object('stay', z.stay_id, 'patient', case when v_open then z.about->>'patient' end, 'bill', z.no) order by r.at), '[]') from hospital_bill.refunds r join hospital_bill.bills z on z.id = r.bill_id where r.branch_id = p_branch and r.ok is distinct from false and r.paid_at is null));
  end if;
  if (b #>> '{can,approve}')::boolean or (b #>> '{can,accounts}')::boolean then
    b := b || jsonb_build_object('notes', (select coalesce(jsonb_agg(hospital_bill.note_json(n) || jsonb_build_object('stay', z.stay_id, 'patient_name', case when v_open then z.about->>'patient' end, 'bill', z.no) order by n.id), '[]') from hospital_bill.notes n join hospital_bill.bills z on z.id = n.bill_id where n.branch_id = p_branch and n.ok is null));
  end if;
  return b;
end $$;
-- one patient. Money only for patient accounts and who approves; pharmacy and stores see what was given out of their own group, without prices
create function hospital_bill.one(p_branch uuid, p_stay uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare y inpatient.stays; a case_file.accounts; b hospital_bill.bills; r jsonb; c jsonb := hospital_bill.head(p_branch)->'can'; f jsonb; q hospital_bill.papers;
begin
  if not public.patient_branch_ok(p_branch) then raise exception 'لا تُفتح بيانات المريض من هذا الحساب' using errcode = '42501'; end if;
  select * into y from inpatient.stays where id = p_stay and branch_id = p_branch; if not found then raise exception 'المريض غير موجود' using errcode = '42501'; end if;
  select * into a from case_file.accounts where stay_id = y.id; if not found then raise exception 'لا يوجد حساب لهذه الإقامة'; end if;
  r := hospital_bill.stay_row(y) || hospital_bill.steps(y.id) || jsonb_build_object('is_test', a.is_test);
  if (c->>'pharmacy')::boolean then r := r || jsonb_build_object('pharmacy', (select coalesce(jsonb_agg(jsonb_build_object('line', i.line_id, 'name', i.name, 'given', i.given) order by i.line_id), '[]') from hospital_bill.items(a) i where i.source <> 'operation' and i.given > 0 and i.grp in ('drugs', 'blood'))); end if;
  if (c->>'stores')::boolean then r := r || jsonb_build_object('stores', (select coalesce(jsonb_agg(jsonb_build_object('line', i.line_id, 'name', i.name, 'given', i.given) order by i.line_id), '[]') from hospital_bill.items(a) i where i.source <> 'operation' and i.given > 0 and i.grp in ('supplies', 'room'))); end if;
  if not ((c->>'accounts')::boolean or (c->>'approve')::boolean) then return r; end if;

  select * into b from hospital_bill.bills where stay_id = y.id; f := case_file.one(a);
  select * into q from hospital_bill.papers where bill_id = b.id order by at desc limit 1;
  r := r || jsonb_build_object('money', true, 'share', a.payer_share, 'paid', f #> '{sums,paid}', 'payments', (select coalesce(jsonb_agg(z || jsonb_build_object('safe', (select k.safe from hospital_bill.taken k where k.payment_id = (z->>'id')::uuid)) order by z->>'asked_at'), '[]') from jsonb_array_elements(f->'payments') z where z->>'state' <> 'cancelled'),
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'name', k.name) order by k.id), '[]') from case_file.classes k where k.branch_id = p_branch and k.active), 'cover', (select v.class_id from hospital_bill.covers v where v.account_id = a.id order by v.id desc limit 1),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'what', u.what, 'reason', u.reason) order by u.id desc), '[]') from (select * from hospital_bill.audit where stay_id = y.id order by id desc limit 60) u),
    'checks', hospital_bill.permit_checks(y.id));
  if b.id is null then return r || jsonb_build_object('draft', hospital_bill.draft(a)); end if;
  return r || jsonb_build_object('bill', jsonb_build_object('no', b.no, 'at', b.at, 'by', hospital.who(b.by_id), 'about', b.about, 'total', b.total, 'payer', b.payer, 'patient', b.patient, 'lines', l.j, 'groups', hospital_bill.groups(l.j)), 'sums', hospital_bill.now_sums(b), 'late', hospital_bill.late(b),
      'notes', (select coalesce(jsonb_agg(hospital_bill.note_json(n) order by n.id), '[]') from hospital_bill.notes n where n.bill_id = b.id), 'refunds', (select coalesce(jsonb_agg(hospital_bill.refund_json(z) order by z.at), '[]') from hospital_bill.refunds z where z.bill_id = b.id),
      'papers', case when q.id is not null then jsonb_build_object('items', q.items, 'taker', q.taker, 'name', q.taker_name, 'sig', q.sig, 'file', q.file_id, 'at', q.at, 'by', hospital.who(q.by_id)) end)
    from (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'line', x.line_id, 'grp', x.grp, 'name', x.name, 'detail', x.detail, 'note', x.note, 'qty', x.qty, 'unit_price', x.unit_price, 'amount', x.amount, 'payer', x.payer, 'patient', x.patient, 'at', x.line_at) order by x.id), '[]') j from hospital_bill.bill_lines x where x.bill_id = b.id) l;
end $$;
create function public.hospital_bill(p_branch uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform hospital_bill.access(p_branch); perform case_file.sync_branch(p_branch); return hospital_bill.board(p_branch); end $$;
create function public.hospital_bill_one(p_branch uuid, p_stay uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  perform hospital_bill.access(p_branch); select id into v from case_file.accounts where stay_id = p_stay and branch_id = p_branch;
  if not found then perform case_file.sync_branch(p_branch); select id into v from case_file.accounts where stay_id = p_stay and branch_id = p_branch; end if; if v is null then raise exception 'المريض غير موجود' using errcode = '42501'; end if;
  perform case_file.sync(v); return hospital_bill.one(p_branch, p_stay);
end $$;
create function public.hospital_bill_file(p_branch uuid, p_file uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f hospital_bill.files;
begin
  perform hospital_bill.access(p_branch, array['patient_accounts', 'patient_accounts_head']);
  if not public.patient_branch_ok(p_branch) then raise exception 'لا تُفتح بيانات المريض من هذا الحساب' using errcode = '42501'; end if;
  select * into f from hospital_bill.files where id = p_file and branch_id = p_branch; if not found then raise exception 'الصورة غير موجودة' using errcode = '42501'; end if;
  return jsonb_build_object('mime', f.mime, 'b64', translate(encode(f.bytes, 'base64'), E'\n', ''));
end $$;

-- ───────────────────────── writing ─────────────────────────
create function public.hospital_bill_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; y inpatient.stays; a case_file.accounts; o hospital_bill.orders; b hospital_bill.bills; g hospital_bill.closings; l hospital_bill.bill_lines; n hospital_bill.notes; r hospital_bill.refunds; z case_file.payments; i record; d jsonb; s jsonb; t text; k text; v numeric; q numeric; e numeric; h numeric; u numeric; f uuid; w uuid; dt date;
begin
  me := hospital_bill.access(p_branch, case when p_action in ('order', 'order_cancel') then array['leave_doctor']
    when p_action in ('close', 'reopen') then array['leave_' || hospital.pick(p->>'part', array['nursing', 'pharmacy', 'stores'], 'اختر القسم')]
    when p_action = 'ask' then array['patient_accounts', 'hospital_reception'] when p_action in ('collect', 'refund_pay') then array['hospital_cash'] when p_action in ('note_decide', 'refund_decide') then array['patient_accounts_head'] else array['patient_accounts'] end);
  select * into y from inpatient.stays where id::text = p->>'stay' and branch_id = p_branch for update; if not found then raise exception 'المريض غير موجود'; end if;
  perform case_file.sync_branch(p_branch); select * into a from case_file.accounts where stay_id = y.id for update; if not found then raise exception 'لا يوجد حساب لهذه الإقامة'; end if; perform case_file.sync(a.id);
  select * into o from hospital_bill.orders where stay_id = y.id and cancelled_at is null for update; select * into b from hospital_bill.bills where stay_id = y.id;
  -- the steps before the bill, and the bill itself once
  if p_action in ('order', 'order_cancel', 'close', 'reopen', 'blood', 'cover', 'settle', 'issue') then
    if b.id is not null then raise exception '%', case when p_action = 'issue' then 'صدرت الفاتورة من قبل برقم ' || b.no else 'صدرت الفاتورة. أي تغيير بعدها بإشعار تصحيح' end; end if;
    if y.ended_at is not null then raise exception 'خرج المريض'; end if;
    if o.id is null and p_action in ('order_cancel', 'close', 'reopen', 'issue') then raise exception 'لم يصدر أمر الخروج بعد'; end if;
  elsif b.id is null and p_action in ('note', 'note_decide', 'refund', 'refund_decide', 'refund_pay', 'permit') then raise exception 'لم تصدر الفاتورة بعد'; end if;

  if p_action = 'order' then
    if o.id is not null then raise exception 'صدر أمر الخروج من قبل'; end if;
    perform hospital.pick(p->>'reason', array['improved', 'transfer', 'against'], 'اختر سبب الخروج'); t := hospital.need(p->>'doctor', 2, 120, 'اكتب الطبيب المعالج');
    if coalesce(p->>'follow_up', '') <> '' then begin dt := (p->>'follow_up')::date; exception when others then raise exception 'موعد المتابعة غير صحيح'; end; if dt < hospital.day(now()) then raise exception 'موعد المتابعة لا يكون قبل اليوم'; end if; end if;
    insert into hospital_bill.orders(branch_id, stay_id, reason, doctor, follow_up, report, prescription, advice, by_id) values (p_branch, y.id, p->>'reason', t, dt, coalesce((p->>'report')::boolean, false), coalesce((p->>'prescription')::boolean, false), coalesce((p->>'advice')::boolean, false), me);
    perform hospital_bill.log(p_branch, y.id, me, 'order', jsonb_build_object('reason', p->>'reason'));
  elsif p_action = 'order_cancel' then
    t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب إلغاء أمر الخروج'); update hospital_bill.orders set cancelled_by = me, cancelled_at = now(), cancel_reason = t where id = o.id; perform hospital_bill.log(p_branch, y.id, me, 'order_cancel', '{}', t);

  elsif p_action = 'close' then                                              -- nursing, pharmacy and stores: at the same time, in any order
    if exists (select 1 from hospital_bill.closings where order_id = o.id and part = p->>'part' and undone_at is null) then raise exception 'أُغلق هذا القسم من قبل'; end if;
    d := coalesce(p->'items', '[]'); if jsonb_typeof(d) <> 'array' or jsonb_array_length(d) > 200 or jsonb_typeof(p->'none') is distinct from 'boolean' then raise exception 'اختر: يوجد مرتجع أم لا'; end if;
    if (p->>'none')::boolean <> (d = '[]') then raise exception '%', case when d = '[]' then 'اكتب الأصناف المرتجعة' else 'اختر: يوجد مرتجع أم لا' end; end if;
    insert into hospital_bill.closings(branch_id, order_id, part, handed_by, note, by_id) values (p_branch, o.id, p->>'part', case when d = '[]' then '' else hospital.need(p->>'handed_by', 2, 120, 'اكتب اسم من سلّم المرتجع') end, left(btrim(coalesce(p->>'note', '')), 500), me) returning * into g;
    for s in select * from jsonb_array_elements(d) loop
      if coalesce(s->>'line', '') <> '' then
        select x.* into i from hospital_bill.items(a) x where x.line_id::text = s->>'line' and x.source <> 'operation' and ((g.part = 'pharmacy' and x.grp in ('drugs', 'blood')) or (g.part = 'stores' and x.grp in ('supplies', 'room'))); if not found then raise exception 'الصنف غير موجود في حساب المريض'; end if;
        t := i.name; v := i.given; w := null;
      else t := hospital.need(s->>'name', 2, 200, 'اكتب اسم الصنف'); v := hospital.num(s->>'given', 0.001, 99999, 'اكتب العدد المصروف'); end if;
      q := hospital.num(s->>'used', 0, 99999, 'اكتب المستخدم من: ' || t); if q >= v then raise exception 'المستخدم أقل من المصروف في المرتجع: %', t; end if;
      insert into hospital_bill.returns(branch_id, closing_id, line_id, name, given, used, state) values (p_branch, g.id, nullif(s->>'line', '')::bigint, t, v, q, hospital.pick(s->>'state', array['sound', 'damaged'], 'اختر حالة المرتجع: ' || t));
    end loop;
    perform hospital_bill.log(p_branch, y.id, me, 'close', jsonb_build_object('part', g.part, 'returns', jsonb_array_length(d)));
  elsif p_action = 'reopen' then
    t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب إعادة الفتح'); update hospital_bill.closings set undone_by = me, undone_at = now(), undo_reason = t where order_id = o.id and part = p->>'part' and undone_at is null;
    if not found then raise exception 'هذا القسم لم يُغلق'; end if; perform hospital_bill.log(p_branch, y.id, me, 'reopen', jsonb_build_object('part', p->>'part'), t);

  elsif p_action = 'blood' then
    if jsonb_typeof(p->'on') is distinct from 'boolean' then raise exception 'اختر'; end if; select x.name into t from hospital_bill.items(a) x where x.line_id::text = p->>'line'; if not found then raise exception 'البند غير موجود'; end if;
    if (p->>'on')::boolean then insert into hospital_bill.blood(branch_id, line_id, by_id) values (p_branch, (p->>'line')::bigint, me) on conflict do nothing; else update hospital_bill.blood set ended_by = me, ended_at = now() where line_id::text = p->>'line' and ended_at is null; end if;
    perform hospital_bill.log(p_branch, y.id, me, 'blood', jsonb_build_object('name', t, 'on', p->'on'));
  elsif p_action = 'cover' then
    if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة'; end if; select c.name into t from case_file.classes c where c.id::text = p->>'class_id' and c.branch_id = p_branch; if not found then raise exception 'اختر الدرجة'; end if;
    insert into hospital_bill.covers(branch_id, account_id, class_id, by_id) values (p_branch, a.id, (p->>'class_id')::int, me); perform hospital_bill.log(p_branch, y.id, me, 'cover', jsonb_build_object('name', t));
  elsif p_action = 'settle' then
    select x->>'name' into t from jsonb_array_elements(hospital_bill.ops_open(a)) x where x->>'ref' = p->>'ref'; if not found then raise exception 'الصنف غير موجود'; end if;
    insert into hospital_bill.settled(branch_id, account_id, ref, reason, by_id) values (p_branch, a.id, p->>'ref', hospital.need(p->>'reason', 3, 500, 'اكتب القرار: من يتحمله وكيف أُضيف'), me); perform hospital_bill.log(p_branch, y.id, me, 'settle', jsonb_build_object('name', t), p->>'reason');

  elsif p_action = 'issue' then
    d := hospital_bill.draft(a);
    select string_agg((x->>'t') || coalesce(case when x->>'k' not in ('order', 'nursing', 'pharmacy', 'stores') then ': ' || (x->>'s') end, ''), ' · ') into t from jsonb_array_elements(d->'checks') x where not (x->>'ok')::boolean;
    if t is not null then raise exception 'لا تصدر الفاتورة. ناقص: %', t; end if;
    if p ? 'total' and (p->>'total')::numeric <> (d->>'total')::numeric then raise exception 'تغيّر الحساب إلى %. راجع الفاتورة ثم أصدرها', hospital_bill.money((d->>'total')::numeric); end if;
    begin
      insert into hospital_bill.bills(branch_id, stay_id, account_id, order_id, no, about, total, payer, patient, is_test, by_id)
        values (p_branch, y.id, a.id, o.id, hospital.next_no(p_branch, 'final_bill', 'ف-'), hospital_bill.stay_row(y) || jsonb_build_object('reason', o.reason, 'doctor', o.doctor, 'share', a.payer_share, 'limit_amount', a.limit_amount, 'limit_days', a.limit_days, 'ordered_at', o.at), (d->>'total')::numeric, (d->>'payer')::numeric, (d->>'patient')::numeric, a.is_test, me) returning * into b;
    exception when unique_violation then raise exception 'صدرت الفاتورة من قبل'; end;
    insert into hospital_bill.bill_lines(branch_id, bill_id, line_id, grp, name, detail, note, qty, unit_price, amount, payer, patient, seen, line_at)
      select p_branch, b.id, x.line_id, x.grp, x.name, coalesce(x.detail, ''), coalesce(x.note, ''), x.qty, x.unit_price, x.amount, x.payer, x.patient, x.seen, x.at from jsonb_to_recordset(d->'lines') as x(line_id bigint, grp text, name text, detail text, note text, qty numeric, unit_price numeric, amount numeric, payer numeric, patient numeric, seen numeric, at timestamptz);
    if (select (sum(c.amount), sum(c.payer), sum(c.patient)) is distinct from (b.total, b.payer, b.patient) from hospital_bill.bill_lines c where c.bill_id = b.id) then raise exception 'مجموع البنود لا يساوي الفاتورة'; end if;
    perform hospital_bill.log(p_branch, y.id, me, 'issue', jsonb_build_object('no', b.no, 'amount', b.total));
    v := (hospital_bill.now_sums(b)->>'left')::numeric;                       -- what is left goes to the cash at once, unless a request waits there already
    if v > 0 and not exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then
      insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, 'patient', 'المتبقي من الفاتورة ' || b.no, me); perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', 'patient'), 'المتبقي من الفاتورة ' || b.no);
    end if;

  elsif p_action = 'ask' then                                                -- on account or what is left: reception or patient accounts ask, the cash takes
    v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المطلوب'), 2); perform hospital.pick(p->>'told', case when y.payer = 'cash' then array['patient', 'companion'] else array['patient', 'companion', 'entity'] end, 'اختر من أُبلغ');
    if b.id is not null and v > (hospital_bill.now_sums(b)->>'left')::numeric then raise exception 'المبلغ أكبر من المتبقي على المريض'; end if;
    if exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then raise exception 'يوجد طلب دفعة ينتظر الخزنة'; end if;
    insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, p->>'told', left(btrim(coalesce(p->>'note', '')), 500), me); perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', p->>'told'), p->>'note');
  elsif p_action = 'collect' then
    select * into z from case_file.payments where id::text = p->>'payment' and account_id = a.id for update; if not found then raise exception 'الدفعة غير موجودة'; end if;
    perform hospital.pick(p->>'safe', array['main', 'branch'], 'اختر الخزنة'); if p->>'safe' = 'branch' and (p->>'main_closed')::boolean is not true then raise exception 'خزنة الفرع تُستخدم عندما لا توجد وردية مفتوحة على الخزينة الرئيسية. أكّد ذلك'; end if;
    v := round(hospital.num(p->>'received', 0.01, 99999999, 'اكتب المبلغ المستلم'), 2); if b.id is not null and v > (hospital_bill.now_sums(b)->>'left')::numeric then raise exception 'المبلغ أكبر من المتبقي على المريض'; end if;
    perform public.case_file_act(p_branch, 'receive', (p - 'stay' - 'safe' - 'main_closed') || jsonb_build_object('account', a.id, 'payment', z.id));
    insert into hospital_bill.taken(payment_id, branch_id, safe, by_id) values (z.id, p_branch, p->>'safe', me); perform hospital_bill.log(p_branch, y.id, me, 'collect', jsonb_build_object('amount', v, 'receipt', p->>'receipt', 'safe', p->>'safe'));

  elsif p_action = 'note' then                                               -- the right amount is typed; what changes is the difference, in the same proportion as the line
    v := round(hospital.num(p->>'amount', 0, 99999999, 'اكتب المبلغ الصحيح'), 2); t := hospital.need(p->>'reason', 3, 500, 'اكتب السبب'); select x into s from jsonb_array_elements(hospital_bill.late(b)) x where x->>'line' = p->>'line';
    if coalesce(p->>'bill_line', s->>'bill_line', '') <> '' then
      select * into l from hospital_bill.bill_lines where bill_id = b.id and id::text = coalesce(p->>'bill_line', s->>'bill_line'); if not found then raise exception 'البند غير موجود'; end if;
      if exists (select 1 from hospital_bill.notes x where x.bill_line_id = l.id and x.ok is null) then raise exception 'يوجد إشعار ينتظر الاعتماد على هذا البند'; end if;
      select l.amount + coalesce(sum(x.payer + x.patient), 0), l.payer + coalesce(sum(x.payer), 0) into q, e from hospital_bill.notes x where x.bill_line_id = l.id and x.ok; if s is null and v = q then raise exception 'لم يتغيّر شيء'; end if;
      h := case when l.amount <> 0 then round(v * l.payer / l.amount, 2) when y.payer = 'cash' or l.grp in ('companion', 'room') then 0 else round(v * a.payer_share / 100, 2) end;
      u := case when s is not null then (s->>'now')::numeric else coalesce((select x.seen from hospital_bill.notes x where x.bill_id = b.id and x.line_id = l.line_id and x.ok order by x.id desc limit 1), l.seen) end;
    else                                                                     -- something that is not in the bill: what reached the account after the issue
      if s is null then raise exception 'اختر البند'; end if; if exists (select 1 from hospital_bill.notes x where x.bill_id = b.id and x.line_id::text = p->>'line' and x.ok is null) then raise exception 'يوجد إشعار ينتظر الاعتماد على هذا البند'; end if;
      k := case when y.payer = 'cash' or s->>'grp' in ('companion', 'room') then 'patient' else hospital.pick(p->>'bearer', array['coverage', 'patient', 'payer'], 'اختر من يتحمله') end;
      h := case k when 'patient' then 0 when 'payer' then v else round(v * a.payer_share / 100, 2) end; u := (s->>'now')::numeric;
      select coalesce(sum(x.payer + x.patient), 0), coalesce(sum(x.payer), 0) into q, e from hospital_bill.notes x where x.bill_id = b.id and x.line_id::text = p->>'line' and x.ok;   -- a second note on the same line counts from the first
    end if;
    if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); end if;
    insert into hospital_bill.notes(branch_id, bill_id, no, bill_line_id, line_id, seen, grp, name, was, amount, payer, patient, reason, by_id, file_id)
      values (p_branch, b.id, hospital.next_no(p_branch, 'bill_note', 'ت-'), l.id, coalesce(l.line_id, (s->>'line')::bigint), u, coalesce(l.grp, s->>'grp'), coalesce(l.name, s->>'name'), q, v, h - e, (v - q) - (h - e), t, me, f) returning * into n;
    perform hospital_bill.log(p_branch, y.id, me, 'note', jsonb_build_object('no', n.no, 'name', n.name, 'was', n.was, 'amount', n.amount), t);
  elsif p_action = 'note_decide' then
    select * into n from hospital_bill.notes where id::text = p->>'id' and bill_id = b.id for update; if not found or n.ok is not null then raise exception 'الإشعار لا ينتظر الاعتماد'; end if;
    if n.by_id = me then raise exception 'يعتمد الإشعار شخص آخر غير من طلبه' using errcode = '42501'; end if; if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
    if not (p->>'ok')::boolean then perform hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update hospital_bill.notes set ok = (p->>'ok')::boolean, decided_by = me, decided_at = now(), decide_note = left(btrim(coalesce(p->>'note', '')), 500) where id = n.id;
    if (p->>'ok')::boolean and n.payer > 0 then s := hospital_bill.approval(a, (hospital_bill.now_sums(b)->>'payer')::numeric); if not (s->>'ok')::boolean then raise exception '%: %', s->>'t', s->>'s'; end if; end if;
    perform hospital_bill.log(p_branch, y.id, me, case when (p->>'ok')::boolean then 'note_ok' else 'note_no' end, jsonb_build_object('no', n.no, 'name', n.name, 'was', n.was, 'amount', n.amount), p->>'note');

  elsif p_action = 'refund' then                                             -- a deposit above the bill: asked here, approved by another person, paid from the main safe
    s := hospital_bill.now_sums(b); v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ'), 2); if v > -(s->>'left')::numeric then raise exception 'المبلغ أكبر من الزيادة المدفوعة'; end if;
    if (s->>'waiting')::int > 0 then raise exception 'يوجد إشعار تصحيح ينتظر الاعتماد'; end if; if (s->>'refund')::numeric > 0 then raise exception 'يوجد طلب رد لم ينتهِ'; end if;
    insert into hospital_bill.refunds(branch_id, bill_id, amount, reason, by_id) values (p_branch, b.id, v, hospital.need(p->>'reason', 3, 500, 'اكتب السبب'), me); perform hospital_bill.log(p_branch, y.id, me, 'refund', jsonb_build_object('amount', v), p->>'reason');
  elsif p_action in ('refund_decide', 'refund_pay') then
    select * into r from hospital_bill.refunds where id::text = p->>'id' and bill_id = b.id for update; if not found then raise exception 'الطلب غير موجود'; end if;
    if p_action = 'refund_decide' then
      if r.ok is not null then raise exception 'انتهى القرار في هذا الطلب'; end if; if r.by_id = me then raise exception 'يعتمد الطلب شخص آخر غير من طلبه' using errcode = '42501'; end if; if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
      if not (p->>'ok')::boolean then perform hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if; update hospital_bill.refunds set ok = (p->>'ok')::boolean, decided_by = me, decided_at = now(), decide_note = left(btrim(coalesce(p->>'note', '')), 500) where id = r.id;
      perform hospital_bill.log(p_branch, y.id, me, case when (p->>'ok')::boolean then 'refund_ok' else 'refund_no' end, jsonb_build_object('amount', r.amount), p->>'note');
    else
      if r.ok is not true or r.paid_at is not null then raise exception 'لا يُصرف المبلغ قبل الاعتماد، ولا يُصرف مرتين'; end if; if r.amount > -(hospital_bill.now_sums(b)->>'left')::numeric then raise exception 'المبلغ أكبر من الزيادة المدفوعة الآن'; end if;
      t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم إيصال الصرف'); if exists (select 1 from hospital_bill.refunds where branch_id = p_branch and receipt_no = t) then raise exception 'رقم الإيصال مسجل من قبل'; end if;
      update hospital_bill.refunds set receipt_no = t, paid_by = me, paid_at = now() where id = r.id; perform hospital_bill.log(p_branch, y.id, me, 'refund_pay', jsonb_build_object('amount', r.amount, 'receipt', t));
    end if;

  elsif p_action = 'permit' then
    if y.ended_at is not null then raise exception 'خرج المريض'; end if; if (hospital_bill.last_permit(y.id)).state in ('issued', 'used') then raise exception 'صدر إذن الخروج من قبل'; end if;
    d := '{}'; foreach k in array array['report', 'prescription', 'advice', 'danger', 'results', 'valuables'] loop d := d || jsonb_build_object(k, hospital.pick(p->'items'->>k, array['given', 'none'], 'راجع كل المستندات: سُلّم أو لا يوجد')); end loop;
    perform hospital.pick(p->>'taker', array['patient', 'companion'], 'اختر من استلم'); t := case when p->>'taker' = 'patient' then hospital_bill.stay_row(y)->>'patient' else hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق') end;
    if coalesce(p->>'sig', '') = '' and jsonb_typeof(p->'picture') is distinct from 'object' then raise exception 'الإقرار الموقّع مطلوب: توقيع على الشاشة أو صورة'; end if;
    if jsonb_typeof(p->'picture') = 'object' then f := hospital_bill.file_add(p_branch, p->'picture', me); end if;
    insert into hospital_bill.papers(branch_id, bill_id, items, taker, taker_name, sig, file_id, by_id) values (p_branch, b.id, d, p->>'taker', t, case when coalesce(p->>'sig', '') <> '' then hospital.sig(p->>'sig') end, f, me) returning id into w;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared) values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, true) returning id, no into f, t;   -- the guard checks everything again
    update hospital_bill.papers set permit_id = f where id = w; perform hospital.log(p_branch, 'security', me, 'exit_permit', f::text, null, jsonb_build_object('stay', y.id)); perform hospital_bill.log(p_branch, y.id, me, 'permit', jsonb_build_object('no', t));
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital_bill.board(p_branch) || case when public.patient_branch_ok(p_branch) then jsonb_build_object('one', hospital_bill.one(p_branch, y.id)) else '{}' end;
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital_bill from public, anon, authenticated;
-- grant-decision: hospital_bill.keep
-- grant-decision: hospital_bill.log
-- grant-decision: hospital_bill.money
-- grant-decision: hospital_bill.file_add
-- grant-decision: hospital_bill.items
-- grant-decision: hospital_bill.ops_open
-- grant-decision: hospital_bill.groups
-- grant-decision: hospital_bill.approval
-- grant-decision: hospital_bill.draft
-- grant-decision: hospital_bill.now_sums
-- grant-decision: hospital_bill.late
-- grant-decision: hospital_bill.last_permit
-- grant-decision: hospital_bill.permit_checks
-- grant-decision: hospital_bill.permit_guard
-- grant-decision: hospital_bill.steps
-- grant-decision: hospital_bill.stay_row
-- grant-decision: hospital_bill.note_json
-- grant-decision: hospital_bill.refund_json
-- grant-decision: hospital_bill.board
-- grant-decision: hospital_bill.one
revoke all on function public.hospital_bill(uuid), public.hospital_bill_one(uuid, uuid), public.hospital_bill_file(uuid, uuid), public.hospital_bill_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_bill(uuid), public.hospital_bill_one(uuid, uuid), public.hospital_bill_file(uuid, uuid), public.hospital_bill_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.hospital_bill
-- grant-decision: public.hospital_bill_one
-- grant-decision: public.hospital_bill_file
-- grant-decision: public.hospital_bill_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the module changed but its one trigger', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_bill%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_bill' and t.tgname <> 'hospital_bill_guard'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right, a branch', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'branch_id' and a.attnotnull)
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital_bill'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and((has_function_privilege('authenticated', p.oid, 'execute') = (n.nspname = 'public')) and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital_bill' or p.proname like 'hospital\_bill%';
insert into dry(step, ok, actual) select 'every branch is switched off', not bool_or(bill_on), count(*)::text from hospital_bill.branches;
insert into dry(step, ok, actual) select 'the new duties are given to nobody', count(*) = 0, count(*)::text from hospital.assignments a join hospital.duties d on d.code = a.duty where 'hospital_bill' = any(d.services);
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 9);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hb-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hb-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 9 on conflict do nothing;   -- 9 stays a clinic account
-- the caller and the other settings of this trial, kept to this transaction
create function pg_temp.me(p int) returns void language plpgsql as $$ declare v uuid := (select u from tp where n = p); begin
  execute format('set local "request.jwt.claim.sub" = %L', coalesce(v::text, '')); execute format('set local "request.jwt.claims" = %L', case when v is null then '' else jsonb_build_object('sub', v, 'role', 'authenticated')::text end); set local "ssmpd.ro" = ''; end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default 'P0001') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002'; r jsonb; d jsonb; m text := ''; i int; p uuid; bed int; s uuid; acc uuid; c1 int; l bigint; pay uuid; pr uuid; no text; papers jsonb; lines bigint;
begin
  for i in 1..9 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.hospital_bill(%L)', z), '42501') || (select case when public.hospital_bill_home() = '[]' then '' else 'home' end); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone, and nothing to show', m = '', m);
  -- an invented patient on an invented bed for 20 hours. Nobody is signed in while he is added: a trigger gives a patient the branch of the person who adds him
  perform pg_temp.me(null);
  insert into public.patients(full_name, phone, age, branch_id) values ('مريض تجربة الفاتورة', '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, z) returning id into p;
  insert into inpatient.beds(branch_id, unit_id, name, sort) select z, id, 'سرير تجربة الفاتورة', 999 from inpatient.units where branch_id = z and code = 'emergency' returning id into bed;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (z, p, 'stay', now() - interval '20 hours', now() + interval '1 day', 'د. تجربة', 'direct', 'cash', true, true, (select a from tp where n = 1)) returning id into s;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, s, bed, now() - interval '20 hours', (select a from tp where n = 1));
  insert into case_file.classes(branch_id, name) values (z, 'درجة تجربة الفاتورة') returning id into c1;
  insert into case_file.prices(branch_id, class_id, kind, price, by_id, at) values (z, c1, 'stay', 200, (select a from tp where n = 1), now() - interval '60 hours');
  insert into case_file.placed(branch_id, bed_id, class_id, by_id) values (z, bed, c1, (select a from tp where n = 1));
  update case_file.branches set case_on = true where branch_id = z; update hospital_bill.branches set bill_on = true where branch_id = z; update hospital.branches set support_on = true where branch_id = z;
  insert into hospital.branch_services(branch_id, service, is_on, on_at, changed_by) values (z, 'security', true, now(), (select a from tp where n = 1)) on conflict (branch_id, service) do update set is_on = true;
  perform pg_temp.duty(1, 'patient_accounts'), pg_temp.duty(2, 'patient_accounts'), pg_temp.duty(2, 'patient_accounts_head'), pg_temp.duty(3, 'hospital_cash'), pg_temp.duty(4, 'leave_doctor'), pg_temp.duty(5, 'leave_nursing'), pg_temp.duty(6, 'leave_pharmacy'), pg_temp.duty(7, 'leave_stores'), pg_temp.duty(8, 'guard');
  perform pg_temp.me(1); perform public.hospital_bill(z); acc := (select id from case_file.accounts where stay_id = s);
  perform public.case_file_act(z, 'manual', jsonb_build_object('account', acc, 'name', 'دواء تجربة', 'grp', 'drugs', 'qty', '4', 'price', '25', 'bearer', 'coverage', 'reason', 'تجربة')); l := (select id from case_file.lines where account_id = acc and source = 'manual' and state = 'waiting');
  insert into dry(step, ok, actual) select 'no bill before the order', q = '', q from pg_temp.refused(format('select public.hospital_bill_act(%L, ''issue'', %L)', z, jsonb_build_object('stay', s))) q;
  perform pg_temp.me(4); perform public.hospital_bill_act(z, 'order', jsonb_build_object('stay', s, 'reason', 'improved', 'doctor', 'د. تجربة', 'report', true));
  perform pg_temp.me(7); perform public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'stores', 'none', true)); perform pg_temp.me(5); r := public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'nursing', 'none', true));
  insert into dry(step, ok, actual) values ('nursing sees the steps and no amount', r #>> '{one,parts,nursing,at}' is not null and not r->'one' ? 'draft' and not r->'one' ? 'payments', null);
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'no bill before pharmacy and a line that waits', q = '', q from pg_temp.refused(format('select public.hospital_bill_act(%L, ''issue'', %L)', z, jsonb_build_object('stay', s))) q;
  perform pg_temp.me(2); perform public.case_file_act(z, 'decide', jsonb_build_object('account', acc, 'line', l, 'ok', true));
  perform pg_temp.me(6); perform public.hospital_bill_act(z, 'close', jsonb_build_object('stay', s, 'part', 'pharmacy', 'none', false, 'handed_by', 'ممرض تجربة', 'items', jsonb_build_array(jsonb_build_object('line', l, 'used', '3', 'state', 'sound'))));
  perform pg_temp.me(1); d := public.hospital_bill_one(z, s)->'draft';
  insert into dry(step, ok, actual) values ('the draft: 12.5% without the medicine, the stamp once, the return off the line', (d->>'ready')::boolean and (d->>'base')::numeric = 200 * (select count(*) from case_file.lines where account_id = acc and source = 'day') and (d->>'total')::numeric = (d->>'base')::numeric * 1.125 + 75 + 20 and d->>'total' = d->>'patient', d->>'total');
  r := public.hospital_bill_act(z, 'issue', jsonb_build_object('stay', s, 'total', d->'total'))->'one'; no := r #>> '{bill,no}'; pay := (select id from case_file.payments where account_id = acc and state = 'waiting');
  insert into dry(step, ok, actual) values ('the bill, and what is left goes to the cash', no is not null and (select amount from case_file.payments where id = pay) = (d->>'total')::numeric, no);
  insert into dry(step, ok, actual) select 'a second bill is refused', q = '', q from pg_temp.refused(format('select public.hospital_bill_act(%L, ''issue'', %L)', z, jsonb_build_object('stay', s))) q;
  insert into dry(step, ok, actual) select 'a bill does not change', q = '', q from pg_temp.refused(format('update hospital_bill.bill_lines set name = ''x'' where branch_id = %L', z)) q;
  papers := jsonb_build_object('stay', s, 'items', '{"report":"given","prescription":"given","advice":"given","danger":"given","results":"none","valuables":"none"}'::jsonb, 'taker', 'patient', 'sig', 'M10 60L40 20L70 80L100 40L130 70');
  insert into dry(step, ok, actual) select 'no permit while he owes', q = '', q from pg_temp.refused(format('select public.hospital_bill_act(%L, ''permit'', %L)', z, papers)) q;
  perform pg_temp.me(3); perform public.hospital_bill_act(z, 'collect', jsonb_build_object('stay', s, 'payment', pay, 'received', d->>'total', 'method', 'cash', 'receipt', 'تجربة ' || left(pay::text, 8), 'safe', 'main'));
  perform pg_temp.me(1); l := (select id from hospital_bill.bill_lines where branch_id = z and bill_id = (select id from hospital_bill.bills where stay_id = s) and grp = 'drugs');
  r := public.hospital_bill_act(z, 'note', jsonb_build_object('stay', s, 'bill_line', l, 'amount', '50', 'reason', 'تجربة'))->'one';
  insert into dry(step, ok, actual) values ('a correction note waits and changes nothing yet', r #>> '{sums,total}' = r #>> '{bill,total}' and (r #>> '{sums,waiting}')::int = 1, null);
  i := (r #>> '{notes,0,id}')::int; perform pg_temp.me(2); r := public.hospital_bill_act(z, 'note_decide', jsonb_build_object('stay', s, 'id', i, 'ok', true))->'one';
  insert into dry(step, ok, actual) values ('a second person approves it: the bill stays, the balance moves', (r #>> '{sums,left}')::numeric = -25 and (r #>> '{bill,total}')::numeric = (d->>'total')::numeric, r #>> '{sums,left}');
  r := public.hospital_bill_act(z, 'permit', papers)->'one'; no := r #>> '{permit,no}'; pr := (select id from hospital.patient_permits where stay_id = s and state = 'issued');
  insert into dry(step, ok, actual) values ('the permit, in the table the gate reads', pr is not null, no);
  perform pg_temp.me(8); perform public.hospital_security_act(z, 'exit_check', jsonb_build_object('permit_id', pr, 'no', no, 'match', true));
  insert into dry(step, ok, actual) values ('the gate: the stay ended and the bed went to cleaning', (select ended_at is not null from inpatient.stays where id = s) and exists (select 1 from inpatient.cleanings where bed_id = bed and ended_at is null), null);
  perform pg_temp.me(9); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.hospital_bill(%L)', z), '42501') q;
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'the clinics have nothing', q = '', q from pg_temp.refused(format('select public.hospital_bill(%L)', sw), '42501') q;
  insert into dry(step, ok, actual) select 'the setup is the super admin''s only', q = '', q from pg_temp.refused(format('select public.hospital_bill_setup(%L)', z), '42501') q;
  perform pg_temp.me(null);
end $$;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital_bill.bills where not is_test) then raise exception 'فيه فواتير حقيقية: احفظها الأول'; end if; end $$;
drop trigger hospital_bill_guard on hospital.patient_permits;
drop function public.hospital_bill(uuid), public.hospital_bill_one(uuid, uuid), public.hospital_bill_file(uuid, uuid), public.hospital_bill_act(uuid, text, jsonb);
drop function hospital_bill.one(uuid, uuid), hospital_bill.board(uuid), hospital_bill.refund_json(hospital_bill.refunds), hospital_bill.note_json(hospital_bill.notes), hospital_bill.stay_row(inpatient.stays), hospital_bill.steps(uuid), hospital_bill.permit_guard(),
  hospital_bill.permit_checks(uuid), hospital_bill.last_permit(uuid), hospital_bill.late(hospital_bill.bills), hospital_bill.now_sums(hospital_bill.bills), hospital_bill.draft(case_file.accounts), hospital_bill.approval(case_file.accounts, numeric),
  hospital_bill.groups(jsonb), hospital_bill.ops_open(case_file.accounts), hospital_bill.items(case_file.accounts), hospital_bill.file_add(uuid, jsonb, uuid), hospital_bill.money(numeric), hospital_bill.log(uuid, uuid, uuid, text, jsonb, text);
drop table hospital_bill.audit, hospital_bill.papers, hospital_bill.refunds, hospital_bill.taken, hospital_bill.notes, hospital_bill.files, hospital_bill.bill_lines, hospital_bill.bills, hospital_bill.settled, hospital_bill.covers, hospital_bill.blood, hospital_bill.returns, hospital_bill.closings, hospital_bill.orders;
drop function hospital_bill.keep();
delete from hospital.numbers where kind in ('final_bill', 'bill_note');
notify pgrst, 'reload schema';
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('hospital_bill.bills') is not null then raise exception 'ارجع عن 20270102120000 الأول'; end if; end $$;
drop function public.hospital_bill_home(), public.hospital_bill_setup(uuid), public.hospital_bill_setup_act(uuid, text, jsonb);
drop schema hospital_bill cascade;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['hospital_bill']);
delete from hospital.duties where services = array['hospital_bill'];
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_bill%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital_bill') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital_bill' and t.tgname <> 'hospital_bill_guard'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;

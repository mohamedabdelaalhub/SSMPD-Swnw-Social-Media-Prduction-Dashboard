-- The final bill and the leave permit of a hospital, part 1 of 2: the switch, the settings of the bill, who does what (owner 2027-01-01, built as a draft). OFF.
-- ONLY NEW OBJECTS: the private schema «hospital_bill» and three public functions, plus six rows in hospital.duties. No existing table, function, policy or row changes.
--   The switch: hospital_bill.branches.bill_on. The first hospital gets a row with bill_on = FALSE, so nobody sees anything. A branch without a row has nothing at all.
--   It needs the case file of the branch (case_file.branches.case_on): while that is off, this is off too. No client function turns it on. To open it for a branch:
--     update hospital_bill.branches set bill_on = true where branch_id = '…';
--   Then only the super admin sees the screens, until he gives the duties to people of the branch. The migration gives no duty to anybody.
--   Settings of each branch, with the values that were given as the written start: the administrative service 12.5% and the stamp 20. Who bears each of them (the patient or the payer) was NOT
--     said: both start empty, and the bill of a patient with a payer is not issued until the super admin chooses. The same for a returned item that is damaged. Tests and images asked for and not
--     carried out are named before the issue and do not stop it: a setting too, because nobody said it. The three registration numbers
--     start empty and are printed as «يُضاف».
--   «رئيس حسابات المرضى» approves the correction notes and the paying back of a deposit above the bill. Nobody holds the duty: until somebody does, a financial manager who sees the branch approves.
--     When somebody holds it, the financial manager's right here ends by itself. He sees the requests (bill number, item, amounts, reason) and no patient: his account opens no patient's record, as before.
-- Rollback: supabase/rollbacks/20270102110000_hospital_bill_base.rollback.sql · PGlite: tests/hospital-bill-sql.cjs · Live dry-run (both parts): tests/hospital-bill-live-rollback.sql
begin;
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
commit;

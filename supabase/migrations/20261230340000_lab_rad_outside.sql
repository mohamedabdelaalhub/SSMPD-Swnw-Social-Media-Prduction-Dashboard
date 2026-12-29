-- Laboratory and radiology, part 6 of 6: «the lab works inside» or «lab to lab», one setting per branch, super admin only. A draft, OFF like the whole module.
-- Which branch is which was only an example in the pictures: here it starts EMPTY, and a lab test cannot be ordered until it is chosen. An order keeps the way it was made with.
-- Outside: the sample is drawn and labelled here, sent, and the outside lab's own file comes back through the existing upload of the patient's file (category «lab_result»), where
--   the existing review and portal rules go on as they are. It counts as approved here only after the lab manager (or his deputy on duty) approves it, and never the one who
--   recorded its arrival. When the file marks a critical value, its notice is recorded before the arrival is saved.
-- Prices: the branch whose price lists are in the dashboard (the default one) reads what already exists: the partner lab's cost from clinic_labs and our price from the price list;
--   nothing is stored twice. Another branch sees none of that; it writes its own agreed cost, with history, and its sale price shows when it has a price list. Amounts: super admin only.
-- Rollback: supabase/rollbacks/20261230340000_lab_rad_outside.rollback.sql · PGlite: tests/lab-rad-outside-sql.cjs · Live dry-run (all parts): tests/lab-rad-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.limits') is null then raise exception 'طبّق الجزء الخامس أولًا'; end if;
  if to_regclass('lab_rad.outside_sends') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_labs.service_cost(uuid)') is null or to_regclass('clinic_labs.price_versions') is null or to_regclass('public.pricing_services') is null then raise exception 'أسعار المعمل المتعاقد معه غير موجودة'; end if;
end $$;

alter table lab_rad.settings add column lab_mode text check (lab_mode in ('inside', 'outside')), add column outside_lab text check (length(btrim(outside_lab)) between 2 and 120);
alter table lab_rad.settings add constraint settings_outside_named check (lab_mode is distinct from 'outside' or outside_lab is not null);
create table lab_rad.test_services (                                            -- default branch only: which of our priced services this test is
  test_id integer primary key, branch_id uuid not null, service_id uuid not null references public.pricing_services(id), set_by uuid not null references public.admins(id), set_at timestamptz not null default now(),
  foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create table lab_rad.outside_costs (                                            -- the other branches: the agreed cost per test, with history
  id integer generated always as identity primary key, branch_id uuid not null, test_id integer not null, cost numeric(14, 2) not null check (cost >= 0),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_at is null) = (ended_by is null)),
  foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create unique index outside_costs_one on lab_rad.outside_costs(test_id) where ended_at is null;
create table lab_rad.outside_sends (
  sample_id uuid primary key references lab_rad.samples(id), branch_id uuid not null, order_id uuid not null, lab_name text not null, carrier text not null check (length(btrim(carrier)) between 2 and 120),
  sent_by uuid not null references public.admins(id), sent_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.outside_arrivals (
  order_id uuid primary key, branch_id uuid not null, file_id uuid not null, critical boolean not null, critical_text text not null default '' check (length(critical_text) <= 500),
  told_name text not null default '', told_role text check (told_role in ('doctor', 'emergency', 'nursing')), told_at timestamptz, method text check (method in ('phone', 'in_person', 'other')), read_back boolean,
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  check (not critical or (length(btrim(critical_text)) >= 2 and length(btrim(told_name)) between 2 and 120 and told_role is not null and told_at is not null and method is not null and read_back is not null)),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.outside_approvals (                                        -- written once, by another person than the one who recorded the arrival
  order_id uuid primary key references lab_rad.outside_arrivals(order_id), branch_id uuid not null, approved_by uuid not null references public.admins(id), approved_at timestamptz not null default now(),
  note text not null default '' check (length(note) <= 1000), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
alter table lab_rad.outside_approvals enable row level security;
alter table lab_rad.test_services enable row level security;
alter table lab_rad.outside_costs enable row level security;
alter table lab_rad.outside_sends enable row level security;
alter table lab_rad.outside_arrivals enable row level security;
revoke all on lab_rad.test_services, lab_rad.outside_costs, lab_rad.outside_sends, lab_rad.outside_arrivals, lab_rad.outside_approvals from public, anon, authenticated;
create trigger end_only before update or delete on lab_rad.outside_costs for each row execute function lab_rad.end_only();
create trigger frozen before update or delete on lab_rad.outside_sends for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.outside_approvals for each row execute function lab_rad.frozen();

create or replace function lab_rad.route(p_branch uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m text := (select lab_mode from lab_rad.settings where branch_id = p_branch);
begin if m is null then raise exception 'نوع المعمل في هذا الفرع لم يُحدَّد بعد. يحدده السوبر أدمن من الإعداد'; end if; return m; end $$;
create or replace function lab_rad.base(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'me', public.my_admin_id(), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color), 'setup_mode', s.setup_mode, 'lab_mode', s.lab_mode, 'lab_name', s.outside_lab,
    'lab_ways', jsonb_build_object('inside', s.lab_mode is distinct from 'outside' or exists (select 1 from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id where o.branch_id = p_branch and t.kind = 'lab' and o.route = 'inside' and o.status in ('collected', 'rejected', 'received', 'entered')),
      'outside', s.lab_mode = 'outside' or exists (select 1 from lab_rad.orders o where o.branch_id = p_branch and o.route = 'outside' and (o.status in ('waiting', 'collected', 'rejected', 'started') or (o.status = 'reported' and not exists (select 1 from lab_rad.outside_approvals x where x.order_id = o.id))))),
    'parts', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(s)) e(k, v) where k like '%\_on'),
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'sign', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
  from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id where s.branch_id = p_branch $$;

-- ───────────────────────── sending and receiving ─────────────────────────
create function lab_rad.outside_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object('orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('sample', lab_rad.sample_json(o.id), 'files', lab_rad.files_json(o.id),
      'sent', (select jsonb_build_object('lab', x.lab_name, 'carrier', x.carrier, 'at', x.sent_at, 'by', lab_rad.who(x.sent_by)) from lab_rad.outside_sends x join lab_rad.samples s on s.id = x.sample_id where x.order_id = o.id and s.rejected_at is null),
      'arrived', (select jsonb_build_object('at', a.added_at, 'by', lab_rad.who(a.added_by), 'critical', a.critical, 'critical_text', a.critical_text, 'told_name', a.told_name, 'told_role', a.told_role, 'told_at', a.told_at, 'read_back', a.read_back, 'mine', a.added_by = public.my_admin_id()) from lab_rad.outside_arrivals a where a.order_id = o.id),
      'approved', (select jsonb_build_object('at', y.approved_at, 'by', lab_rad.who(y.approved_by), 'note', y.note) from lab_rad.outside_approvals y where y.order_id = o.id))
      order by exists (select 1 from lab_rad.outside_approvals y where y.order_id = o.id), (o.status <> 'reported'), (o.priority <> 'emergency'), o.created_at), '[]')
    from lab_rad.orders o where o.branch_id = p_branch and o.route = 'outside' and (o.status in ('collected', 'started') or (o.status = 'reported' and not exists (select 1 from lab_rad.outside_approvals y where y.order_id = o.id and y.approved_at <= now() - interval '7 days'))))) $$;
create function public.lab_rad_outside(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.outside_view(p_branch); end $$;
create function public.lab_rad_outside_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on'); o lab_rad.orders; s lab_rad.samples; v_told timestamptz; c boolean;
begin
  p := coalesce(p, '{}');
  select * into o from lab_rad.orders where id = nullif(p->>'id', '')::uuid and branch_id = p_branch and route = 'outside' for update; if not found then raise exception 'الطلب غير موجود'; end if;
  select * into s from lab_rad.samples where order_id = o.id and rejected_at is null;
  if p_action = 'send' then
    if o.status <> 'collected' then raise exception 'العينة ليست جاهزة للإرسال'; end if;
    if length(btrim(coalesce(p->>'carrier', ''))) < 2 then raise exception 'اكتب اسم من استلم العينة لنقلها'; end if;
    insert into lab_rad.outside_sends(sample_id, branch_id, order_id, lab_name, carrier, sent_by) select s.id, p_branch, o.id, coalesce(outside_lab, 'معمل خارجي'), left(btrim(p->>'carrier'), 120), me from lab_rad.settings where branch_id = p_branch;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'sample_sent', o.id::text, null, jsonb_build_object('sample', s.code, 'name', p->>'carrier'));
  elsif p_action = 'lab_rejected' then
    if o.status <> 'started' then raise exception 'العينة لم تُرسل بعد'; end if;
    update lab_rad.orders set status = 'collected' where id = o.id; perform public.lab_rad_sample_act(p_branch, 'reject', p);
  elsif p_action = 'arrive' then
    if o.status <> 'started' then raise exception 'العينة لم تُرسل بعد'; end if;
    if jsonb_typeof(p->'critical') is distinct from 'boolean' then raise exception 'اختر إذا كان في النتيجة قيمة حرجة'; end if; c := (p->>'critical')::boolean;
    if c then
      if length(btrim(coalesce(p->>'critical_text', ''))) < 2 then raise exception 'اكتب القيمة الحرجة كما في النتيجة'; end if;
      if length(btrim(coalesce(p->>'told_name', ''))) < 2 or coalesce(p->>'told_role', '') not in ('doctor', 'emergency', 'nursing') or coalesce(p->>'method', '') not in ('phone', 'in_person', 'other') or jsonb_typeof(p->'read_back') is distinct from 'boolean' or coalesce(p->>'told_at', '') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$'
        then raise exception 'سجّل التبليغ كاملًا: الاسم والصفة والوقت والطريقة وإعادة القراءة'; end if;
      v_told := (p->>'told_at')::timestamp at time zone 'Africa/Cairo'; if v_told > now() then raise exception 'وقت التبليغ لم يأتِ بعد'; end if;
    end if;
    perform lab_rad.tie_file(p_branch, me, o.id, nullif(p->>'file_id', '')::uuid, 'lab_result');
    insert into lab_rad.outside_arrivals(order_id, branch_id, file_id, critical, critical_text, told_name, told_role, told_at, method, read_back, added_by)
      values (o.id, p_branch, (p->>'file_id')::uuid, c, case when c then left(btrim(p->>'critical_text'), 500) else '' end, case when c then left(btrim(p->>'told_name'), 120) else '' end, case when c then p->>'told_role' end, v_told, case when c then p->>'method' end, case when c then (p->>'read_back')::boolean end, me);
    update lab_rad.orders set status = 'reported' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_arrived', o.id::text, null, jsonb_build_object('critical', c, 'name', p->>'told_name'));
  elsif p_action = 'approve' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة من قبل'; end if;
    if (select added_by from lab_rad.outside_arrivals where order_id = o.id) = me then raise exception 'من سجّل وصول النتيجة لا يعتمدها'; end if;
    insert into lab_rad.outside_approvals(order_id, branch_id, approved_by, note) values (o.id, p_branch, me, left(btrim(coalesce(p->>'note', '')), 1000));
    perform lab_rad.log(p_branch, me, 'outside_approved', o.id::text, null, null, p->>'note');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.outside_view(p_branch);
end $$;

-- ───────────────────────── the setting and its prices: the super admin ─────────────────────────
create function lab_rad.mode_view(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare own boolean := (select is_default from public.branch_settings where branch_id = p_branch);
begin
  return lab_rad.base(p_branch) || jsonb_build_object('priced_here', coalesce(own, false),
    'labs', case when own then (select coalesce(jsonb_agg(distinct lab_name), '[]') from clinic_labs.price_versions) else '[]' end,
    'services', case when own then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name), '[]') from public.pricing_services where active and category in ('التحاليل', 'باقي التحاليل')) else '[]' end,
    'tests', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'code', t.code, 'service_id', case when own then x.service_id end, 'service', case when own then v.name end,
        'cost', case when own then clinic_labs.service_cost(x.service_id) else (select c.cost from lab_rad.outside_costs c where c.test_id = t.id and c.ended_at is null) end, 'sale', case when own then v.base_price end,
        'history', case when own then '[]' else (select coalesce(jsonb_agg(jsonb_build_object('cost', c.cost, 'by', lab_rad.who(c.added_by), 'at', c.added_at, 'ended_at', c.ended_at) order by c.id desc), '[]') from lab_rad.outside_costs c where c.test_id = t.id) end) order by t.sort, t.name), '[]')
      from lab_rad.tests t left join lab_rad.test_services x on x.test_id = t.id left join public.pricing_services v on v.id = x.service_id where t.branch_id = p_branch and t.kind = 'lab' and t.active));
end $$;
create function public.lab_rad_mode(p_branch uuid, p_action text default 'view', p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'setup'); s lab_rad.settings; own boolean := (select is_default from public.branch_settings where branch_id = p_branch); v numeric; t lab_rad.tests;
begin
  p := coalesce(p, '{}');
  if p_action = 'view' then null;
  elsif p_action = 'mode' then
    if coalesce(p->>'mode', '') not in ('inside', 'outside') then raise exception 'اختر نوع المعمل'; end if;
    if p->>'mode' = 'outside' and length(btrim(coalesce(p->>'lab', ''))) < 2 then raise exception 'اكتب اسم المعمل المتعاقد معه'; end if;
    select * into s from lab_rad.settings where branch_id = p_branch for update;
    update lab_rad.settings set lab_mode = p->>'mode', outside_lab = case when p->>'mode' = 'outside' then left(btrim(p->>'lab'), 120) else outside_lab end, updated_by = me, updated_at = now() where branch_id = p_branch;
    perform lab_rad.log(p_branch, me, 'lab_mode', p_branch::text, jsonb_build_object('mode', s.lab_mode, 'lab', s.outside_lab), jsonb_build_object('mode', p->>'mode', 'name', p->>'lab'));
  elsif p_action in ('cost', 'service') then
    select * into t from lab_rad.tests where id = nullif(p->>'test_id', '')::integer and branch_id = p_branch and kind = 'lab'; if not found then raise exception 'الفحص غير موجود'; end if;
    if p_action = 'service' then
      if not coalesce(own, false) or not exists (select 1 from public.pricing_services where id = nullif(p->>'service_id', '')::uuid and active) then raise exception 'اختر الخدمة من قائمة أسعار هذا الفرع'; end if;
      insert into lab_rad.test_services(test_id, branch_id, service_id, set_by) values (t.id, p_branch, (p->>'service_id')::uuid, me) on conflict (test_id) do update set service_id = excluded.service_id, set_by = excluded.set_by, set_at = now();
    else
      if coalesce(own, false) then raise exception 'سعر المعمل في هذا الفرع يأتي من «ربط أسعار المعمل»'; end if;
      v := lab_rad.num(p->>'cost', 'السعر يُكتب بالأرقام'); if v is null or v < 0 then raise exception 'اكتب السعر'; end if;
      update lab_rad.outside_costs set ended_by = me, ended_at = now() where test_id = t.id and ended_at is null;
      insert into lab_rad.outside_costs(branch_id, test_id, cost, added_by) values (p_branch, t.id, v, me);
    end if;
    perform lab_rad.log(p_branch, me, 'outside_price', t.id::text, null, jsonb_build_object('name', t.name));   -- the log is read by the staff: no amount in it
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.mode_view(p_branch);
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.route
-- grant-decision: lab_rad.base
-- grant-decision: lab_rad.outside_view
-- grant-decision: lab_rad.mode_view
revoke all on function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_outside
-- grant-decision: public.lab_rad_outside_act
-- grant-decision: public.lab_rad_mode

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;

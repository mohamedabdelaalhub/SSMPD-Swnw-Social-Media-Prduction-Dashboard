-- The laundry service of a hospital.
-- A dry run of 20261230120000_hospital_laundry.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint hospital_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('hospital.common(uuid, text)') is null then raise exception 'طبّق 20261230100000 الأول'; end if;
  if to_regclass('hospital.linen_receipts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('laundry', 'المغسلة', 90);
insert into hospital.duties(code, name, services, sort) values ('laundry_worker', 'عامل المغسلة', '{laundry}', 9001), ('laundry_supervisor', 'مشرف المغسلة: العجز والعهدة', '{laundry}', 9002);

create table hospital.linen_cycles (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), no text not null, machine_id integer not null, machine text not null,
  program text not null check (length(btrim(program)) between 1 and 60), temp numeric not null check (temp between 1 and 100), kg numeric not null check (kg > 0), infectious boolean not null,
  worker_id uuid not null references public.admins(id), started_at timestamptz not null default now(), ended_at timestamptz check (ended_at >= started_at), ended_by uuid references public.admins(id),
  unique (id, branch_id), unique (branch_id, no), foreign key (machine_id, branch_id) references hospital.places(id, branch_id), check ((ended_at is null) = (ended_by is null))
);
create unique index linen_cycles_one_per_machine on hospital.linen_cycles(machine_id) where ended_at is null;
create table hospital.linen_receipts (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), dept text not null check (dept in ('inner', 'theatre', 'emergency', 'intensive')),
  place text not null check (length(btrim(place)) between 1 and 60), class text not null check (class in ('normal', 'soiled', 'infectious')), qty integer not null check (qty > 0), kg numeric not null check (kg > 0),
  at timestamptz not null default now(), by_id uuid not null references public.admins(id), cycle_id uuid, unique (id, branch_id), foreign key (cycle_id, branch_id) references hospital.linen_cycles(id, branch_id)
);
create index linen_receipts_open on hospital.linen_receipts(branch_id, at) where cycle_id is null;
-- one delivery for one receipt: shortage = received − delivered − condemned
create table hospital.linen_deliveries (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, receipt_id uuid not null unique, dept text not null, place text not null, received integer not null, delivered integer not null check (delivered >= 0), condemned integer not null default 0 check (condemned >= 0),
  cause text check (cause in ('damaged', 'torn', 'stained')), shortage integer generated always as (received - delivered - condemned) stored, at timestamptz not null default now(), by_id uuid not null references public.admins(id),
  reviewed_at timestamptz, reviewed_by uuid references public.admins(id), found integer, review_note text not null default '',
  foreign key (receipt_id, branch_id) references hospital.linen_receipts(id, branch_id), check (delivered + condemned <= received), check ((condemned > 0) = (cause is not null)), unique (id, branch_id), check (found is null or found between 0 and received - delivered - condemned)
);
create table hospital.linen_custody (
  id bigint generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), dept text not null, kind text not null check (kind in ('count', 'condemned', 'lost', 'replaced')), qty integer not null,
  delivery_id uuid, note text not null default '', by_id uuid not null references public.admins(id), at timestamptz not null default now(), foreign key (delivery_id, branch_id) references hospital.linen_deliveries(id, branch_id)
);
create table hospital.linen_requests (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, delivery_id uuid not null unique, dept text not null, qty integer not null check (qty > 0), cause text not null, at timestamptz not null default now(),
  done_at timestamptz, done_by uuid references public.admins(id), foreign key (delivery_id, branch_id) references hospital.linen_deliveries(id, branch_id)
);
alter table hospital.linen_cycles enable row level security;
alter table hospital.linen_receipts enable row level security;
alter table hospital.linen_deliveries enable row level security;
alter table hospital.linen_custody enable row level security;
alter table hospital.linen_requests enable row level security;
revoke all on hospital.linen_cycles, hospital.linen_receipts, hospital.linen_deliveries, hospital.linen_custody, hospital.linen_requests from public, anon, authenticated;

-- pieces in a department's custody now: the last count and what came after it; null = never counted
create function hospital.linen_balance(p_branch uuid, p_dept text) returns integer language sql stable security definer set search_path = pg_catalog, public as $$
  select sum(c.qty)::integer from hospital.linen_custody c where c.branch_id = p_branch and c.dept = p_dept and c.id >= (select max(id) from hospital.linen_custody where branch_id = p_branch and dept = p_dept and kind = 'count') $$;

create function hospital.laundry_board(p_branch uuid, p_day date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (select coalesce(p_day, hospital.day(now())) d, coalesce(p_day, hospital.day(now())) = hospital.day(now()) today)
  select hospital.common(p_branch, 'laundry') || jsonb_build_object('day', t.d,
    'receipts', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'dept', r.dept, 'place', r.place, 'class', r.class, 'qty', r.qty, 'kg', r.kg, 'at', r.at, 'by', hospital.who(r.by_id), 'cycle', c.no, 'washed', c.ended_at is not null, 'delivered', v.id is not null) order by (r.cycle_id is not null), r.at), '[]')
      from hospital.linen_receipts r left join hospital.linen_cycles c on c.id = r.cycle_id left join hospital.linen_deliveries v on v.receipt_id = r.id where r.branch_id = p_branch and (hospital.day(r.at) = t.d or (t.today and v.id is null))),
    'cycles', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'no', c.no, 'machine', c.machine, 'program', c.program, 'temp', c.temp, 'kg', c.kg, 'infectious', c.infectious, 'worker', hospital.who(c.worker_id), 'started_at', c.started_at, 'ended_at', c.ended_at,
        'from', (select coalesce(jsonb_agg(jsonb_build_object('dept', r.dept, 'place', r.place) order by r.at), '[]') from hospital.linen_receipts r where r.cycle_id = c.id)) order by (c.ended_at is not null), c.started_at desc), '[]')
      from hospital.linen_cycles c where c.branch_id = p_branch and (hospital.day(c.started_at) = t.d or (t.today and c.ended_at is null))),
    'next_no', (select lpad((coalesce(max(n.last), 0) + 1)::text, 3, '0') from hospital.numbers n where n.branch_id = p_branch and n.kind = 'linen_cycle'),
    'programs', (select coalesce(jsonb_agg(distinct c.program), '[]') from hospital.linen_cycles c where c.branch_id = p_branch),
    'busy', (select coalesce(jsonb_agg(c.machine_id), '[]') from hospital.linen_cycles c where c.branch_id = p_branch and c.ended_at is null),
    'deliveries', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'dept', v.dept, 'place', v.place, 'received', v.received, 'delivered', v.delivered, 'condemned', v.condemned, 'cause', v.cause, 'shortage', v.shortage, 'at', v.at, 'by', hospital.who(v.by_id),
        'reviewed_at', v.reviewed_at, 'reviewed_by', hospital.who(v.reviewed_by), 'found', v.found, 'note', v.review_note) order by (v.shortage > 0 and v.reviewed_at is null) desc, v.at desc), '[]')
      from hospital.linen_deliveries v where v.branch_id = p_branch and (hospital.day(v.at) = t.d or hospital.day(v.reviewed_at) = t.d or (t.today and v.shortage > 0 and v.reviewed_at is null))),
    'custody', (select jsonb_agg(jsonb_build_object('dept', d, 'qty', hospital.linen_balance(p_branch, d), 'counted_at', (select max(at) from hospital.linen_custody x where x.branch_id = p_branch and x.dept = d and x.kind = 'count')) order by o) from unnest(array['inner', 'theatre', 'emergency', 'intensive']) with ordinality u(d, o)),
    'requests', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'dept', q.dept, 'qty', q.qty, 'cause', q.cause, 'at', q.at, 'done_at', q.done_at, 'done_by', hospital.who(q.done_by)) order by (q.done_at is not null), q.at), '[]') from hospital.linen_requests q where q.branch_id = p_branch and (hospital.day(q.at) = t.d or hospital.day(q.done_at) = t.d or (t.today and q.done_at is null)))) from t $$;

create function public.hospital_laundry(p_branch uuid, p_day date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'laundry'); return hospital.laundry_board(p_branch, p_day); end $$;

create function public.hospital_laundry_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; ids uuid[]; n integer; m hospital.places; r hospital.linen_receipts; v hospital.linen_deliveries; c hospital.linen_cycles; q hospital.linen_requests; inf integer; x integer; y integer; d constant text[] := array['inner', 'theatre', 'emergency', 'intensive'];
begin
  me := hospital.access(p_branch, 'laundry', case when p_action in ('review', 'count', 'request_done') then array['laundry_supervisor'] else array['laundry_worker', 'laundry_supervisor'] end);

  if p_action = 'receive' then
    insert into hospital.linen_receipts(branch_id, dept, place, class, qty, kg, by_id) values (p_branch, hospital.pick(p->>'dept', d, 'اختر القسم المرسل'), hospital.need(p->>'place', 1, 60, 'اكتب الغرفة أو السرير'), hospital.pick(p->>'class', array['normal', 'soiled', 'infectious'], 'اختر التصنيف'),
      hospital.num(p->>'qty', 1, 9999, 'اكتب العدد'), hospital.num(p->>'kg', 0.1, 9999, 'اكتب الوزن'), me);

  elsif p_action = 'wash' then
    if jsonb_typeof(p->'receipts') is distinct from 'array' or jsonb_array_length(p->'receipts') = 0 then raise exception 'اختر المصدر'; end if;
    ids := array(select distinct z::uuid from jsonb_array_elements_text(p->'receipts') z);
    select count(*), count(*) filter (where class = 'infectious') into n, inf from (select class from hospital.linen_receipts where id = any(ids) and branch_id = p_branch and cycle_id is null for update) z;
    if n <> cardinality(ids) then raise exception 'بعض المستلم بدأ غسيله من قبل'; end if;
    if inf > 0 and inf < n then raise exception 'المعدي يُغسل في دورة منفصلة'; end if;
    select * into m from hospital.places where id = nullif(p->>'machine_id', '')::int and branch_id = p_branch and kind = 'machine' and active for update;
    if not found then raise exception 'اختر الماكينة'; end if;
    if exists (select 1 from hospital.linen_cycles where machine_id = m.id and ended_at is null) then raise exception 'الماكينة تعمل الآن'; end if;
    insert into hospital.linen_cycles(branch_id, no, machine_id, machine, program, temp, kg, infectious, worker_id) values (p_branch, hospital.next_no(p_branch, 'linen_cycle', '', 3), m.id, m.name, hospital.need(p->>'program', 1, 60, 'اكتب البرنامج'),
      hospital.num(p->>'temp', 1, 100, 'اكتب الحرارة من 1 إلى 100'), hospital.num(p->>'kg', 0.1, 9999, 'اكتب الكمية'), inf > 0, me) returning * into c;
    update hospital.linen_receipts set cycle_id = c.id where id = any(ids);
    perform hospital.log(p_branch, 'laundry', me, 'wash', c.id::text);
  elsif p_action = 'wash_end' then
    update hospital.linen_cycles set ended_at = now(), ended_by = me where id = (p->>'id')::uuid and branch_id = p_branch and ended_at is null;
    if not found then raise exception 'انتهت الدورة من قبل'; end if;

  elsif p_action = 'deliver' then
    select * into r from hospital.linen_receipts where id = nullif(p->>'receipt_id', '')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'اختر المستلم من المغسلة'; end if;
    if not exists (select 1 from hospital.linen_cycles where id = r.cycle_id and ended_at is not null) then raise exception 'لم ينتهِ الغسيل بعد'; end if;
    if exists (select 1 from hospital.linen_deliveries where receipt_id = r.id) then raise exception 'تم التسليم من قبل'; end if;
    x := hospital.num(p->>'delivered', 0, 9999, 'اكتب العدد المسلَّم'); y := hospital.num(coalesce(nullif(btrim(p->>'condemned'), ''), '0'), 0, 9999, 'اكتب الهالك');
    if x + y > r.qty then raise exception 'المسلَّم والهالك أكثر من المستلم: %', r.qty; end if;
    if y > 0 then perform hospital.pick(p->>'cause', array['damaged', 'torn', 'stained'], 'اختر سبب الهالك'); end if;
    insert into hospital.linen_deliveries(branch_id, receipt_id, dept, place, received, delivered, condemned, cause, by_id) values (p_branch, r.id, r.dept, r.place, r.qty, x, y, case when y > 0 then p->>'cause' end, me) returning * into v;
    if y > 0 then
      insert into hospital.linen_custody(branch_id, dept, kind, qty, delivery_id, by_id) values (p_branch, r.dept, 'condemned', -y, v.id, me);
      insert into hospital.linen_requests(branch_id, delivery_id, dept, qty, cause) values (p_branch, v.id, r.dept, y, p->>'cause');
    end if;
    if v.shortage > 0 then perform hospital.notify(p_branch, 'laundry', 'laundry_supervisor', 'عجز في التسليم', 'العجز ' || v.shortage || ' · ' || r.place); end if;
    perform hospital.log(p_branch, 'laundry', me, 'deliver', v.id::text);
  elsif p_action = 'review' then
    select * into v from hospital.linen_deliveries where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found or v.shortage = 0 or v.reviewed_at is not null then raise exception 'تمت مراجعة العجز من قبل'; end if;
    if v.by_id = me then raise exception 'يراجع العجز شخص غير من سجَّل التسليم' using errcode = '42501'; end if;
    x := hospital.num(p->>'found', 0, v.shortage, 'ما وُجد: رقم من 0 إلى ' || v.shortage);
    update hospital.linen_deliveries set reviewed_at = now(), reviewed_by = me, found = x, review_note = hospital.need(p->>'note', 2, 300, 'اكتب نتيجة المراجعة') where id = v.id;
    if v.shortage > x then insert into hospital.linen_custody(branch_id, dept, kind, qty, delivery_id, note, by_id) values (p_branch, v.dept, 'lost', x - v.shortage, v.id, btrim(p->>'note'), me); end if;
    perform hospital.log(p_branch, 'laundry', me, 'review', v.id::text, null, jsonb_build_object('found', x, 'lost', v.shortage - x), p->>'note');
  elsif p_action = 'count' then
    n := hospital.linen_balance(p_branch, hospital.pick(p->>'dept', d, 'اختر القسم'));
    x := hospital.num(p->>'qty', 0, 99999, 'اكتب العدد');
    insert into hospital.linen_custody(branch_id, dept, kind, qty, by_id, note) values (p_branch, p->>'dept', 'count', x, me, left(btrim(coalesce(p->>'note', '')), 300));
    perform hospital.log(p_branch, 'laundry', me, 'count', p->>'dept', to_jsonb(n), to_jsonb(x), p->>'note');
  elsif p_action = 'request_done' then
    update hospital.linen_requests set done_at = now(), done_by = me where id = (p->>'id')::uuid and branch_id = p_branch and done_at is null returning * into q;
    if not found then raise exception 'تم التعويض من قبل'; end if;
    insert into hospital.linen_custody(branch_id, dept, kind, qty, delivery_id, by_id) values (p_branch, q.dept, 'replaced', q.qty, q.delivery_id, me);
    perform hospital.log(p_branch, 'laundry', me, 'request_done', q.id::text);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.laundry_board(p_branch, null);
end $$;

revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.linen_balance
-- grant-decision: hospital.laundry_board
-- grant-decision: public.hospital_laundry
-- grant-decision: public.hospital_laundry_act
revoke all on function public.hospital_laundry(uuid, date), public.hospital_laundry_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_laundry(uuid, date), public.hospital_laundry_act(uuid, text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the hospital schema changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'hospital' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\_%';
insert into dry(step, ok, actual) select 'every branch is still switched off', not bool_or(support_on), count(*)::text from hospital.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hs-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hs-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; b jsonb; m int; r uuid; r2 uuid; f text := 'select public.hospital_laundry_act(%L, %L, %L)';
begin
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'switched off: refused', x = '', x from pg_temp.refused(format('select public.hospital_laundry(%L)', z)) x;
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'laundry', true, now()); perform pg_temp.duty(1, 'laundry_worker'), pg_temp.duty(2, 'laundry_supervisor');
  insert into hospital.places(branch_id, kind, name) values (z, 'machine', 'ماكينة تجربة') returning id into m;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account: refused', x = '', x from pg_temp.refused(format('select public.hospital_laundry(%L)', z)) x;
  perform pg_temp.me(1); b := public.hospital_laundry_act(z, 'receive', '{"dept":"inner","place":"مكان تجربة","class":"infectious","qty":"10","kg":"5"}'); r := (b->'receipts'->0->>'id')::uuid; b := public.hospital_laundry_act(z, 'receive', '{"dept":"theatre","place":"مكان تجربة 2","class":"normal","qty":"10","kg":"5"}'); select (e->>'id')::uuid into r2 from jsonb_array_elements(b->'receipts') e where e->>'dept' = 'theatre';
  insert into dry(step, ok, actual) select 'infectious linen is washed alone', x = '', x from pg_temp.refused(format(f, z, 'wash', jsonb_build_object('machine_id', m, 'program', 'برنامج', 'temp', '60', 'kg', '10', 'receipts', jsonb_build_array(r, r2))), 'P0001') x;
  b := public.hospital_laundry_act(z, 'wash', jsonb_build_object('machine_id', m, 'program', 'برنامج', 'temp', '60', 'kg', '5', 'receipts', jsonb_build_array(r))); perform public.hospital_laundry_act(z, 'wash_end', jsonb_build_object('id', b->'cycles'->0->>'id'));
  b := public.hospital_laundry_act(z, 'deliver', jsonb_build_object('receipt_id', r, 'delivered', '7', 'condemned', '1', 'cause', 'torn')); insert into dry(step, ok, actual) values ('the shortage is worked out', (b->'deliveries'->0->>'shortage')::int = 2, b->'deliveries'->0->>'shortage'), ('condemned pieces open a replacement request', jsonb_array_length(b->'requests') = 1, null);
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_laundry(uuid, date), public.hospital_laundry_act(uuid, text, jsonb);
drop function hospital.laundry_board(uuid, date), hospital.linen_balance(uuid, text);
drop table hospital.linen_requests, hospital.linen_custody, hospital.linen_deliveries, hospital.linen_receipts, hospital.linen_cycles;
delete from hospital.private_views where service = 'laundry';
delete from hospital.files where service = 'laundry';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'laundry');
delete from hospital.approvals where service = 'laundry';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'laundry');
delete from hospital.notices where service = 'laundry';
delete from hospital.audit where service = 'laundry';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'laundry');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'laundry');
delete from hospital.setting_keys where service = 'laundry';
update hospital.duties set services = array_remove(services, 'laundry') where 'laundry' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['laundry']);
delete from hospital.duties where services = array['laundry'];
delete from hospital.numbers where kind = 'linen_cycle';
delete from hospital.branch_services where service = 'laundry';
delete from hospital.services where code = 'laundry';
notify pgrst, 'reload schema';
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;

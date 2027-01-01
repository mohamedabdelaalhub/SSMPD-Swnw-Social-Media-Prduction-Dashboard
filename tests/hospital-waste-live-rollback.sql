-- Waste of a hospital
-- A dry run of 20261230210000_hospital_waste.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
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
  if to_regclass('hospital.waste_bags') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital.issue_places(uuid)') is null then raise exception 'طبّق 20261230200000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('waste', 'النفايات', 95);
insert into hospital.duties(code, name, services, sort) values ('waste_worker', 'عامل النفايات', '{waste}', 9501), ('waste_supervisor', 'مشرف النفايات', '{waste}', 9502);
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, required, note, sort) values
  ('waste_limit_hours', 'waste', 'أقصى مدة للتخزين', 'int', 'ساعة', 1, 720, '72', true, '72 ساعة = 3 أيام. تُراجع مع المدة القانونية', 9501),
  ('waste_alert_hours', 'waste', 'يبدأ التنبيه بعد دخول غرفة التخزين بـ', 'int', 'ساعة', 1, 720, '24', false, '', 9502),
  ('waste_temperature_max', 'waste', 'أعلى حرارة لغرفة التخزين', 'int', 'درجة', 0, 60, null, false, '', 9503);

create table hospital.waste_collections (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), place text not null check (length(btrim(place)) >= 1),
  kind text not null check (kind in ('black', 'red', 'sharps', 'other')), bags integer not null check (bags between 1 and 50),
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  cancelled_at timestamptz, cancelled_by uuid references public.admins(id), cancel_reason text not null default '',
  unique (id, branch_id), check (cancelled_at is null or length(btrim(cancel_reason)) >= 3)
);
create index waste_collections_recent on hospital.waste_collections(branch_id, created_at desc);
create table hospital.waste_disposals (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id),
  company text not null check (length(btrim(company)) >= 2), driver text not null check (length(btrim(driver)) >= 2), car text not null check (length(btrim(car)) >= 2),
  stored_weight numeric(9,3) not null, unweighed integer not null default 0, actual_weight numeric(9,3) not null check (actual_weight > 0),
  receipt_no text not null check (length(btrim(receipt_no)) >= 1), receipt_file uuid not null,
  review_note text not null default '', reviewed_by uuid references public.admins(id), reviewed_at timestamptz,
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  unique (id, branch_id), unique (branch_id, company, receipt_no), foreign key (receipt_file, branch_id) references hospital.files(id, branch_id)
);
create table hospital.waste_bags (
  id bigint generated always as identity primary key, branch_id uuid not null, collection_id uuid not null, code text not null check (length(btrim(code)) between 1 and 40),
  weight numeric(9,3) check (weight > 0), weighed_by uuid references public.admins(id), weighed_at timestamptz,          -- null = it waits for its weight
  stored_at timestamptz, stored_by uuid references public.admins(id), disposal_id uuid,
  unique (branch_id, code), foreign key (collection_id, branch_id) references hospital.waste_collections(id, branch_id), foreign key (disposal_id, branch_id) references hospital.waste_disposals(id, branch_id),
  check (disposal_id is null or stored_at is not null), check ((weight is null) = (weighed_at is null) and (weight is null) = (weighed_by is null))
);
create index waste_bags_collection on hospital.waste_bags(collection_id);
create index waste_bags_in_room on hospital.waste_bags(branch_id) where stored_at is not null and disposal_id is null;
create table hospital.waste_temperatures (
  branch_id uuid not null references hospital.branches(branch_id), day date not null, degrees numeric(4,1) not null, at timestamptz not null, by_id uuid not null references public.admins(id), primary key (branch_id, day)
);
alter table hospital.waste_collections enable row level security;
alter table hospital.waste_disposals enable row level security;
alter table hospital.waste_bags enable row level security;
alter table hospital.waste_temperatures enable row level security;
revoke all on hospital.waste_collections, hospital.waste_disposals, hospital.waste_bags, hospital.waste_temperatures from public, anon, authenticated;

-- what is in the room now: one row per kind (kind null = the whole room).
create function hospital.waste_room(p_branch uuid) returns table(kind text, bags bigint, weight numeric, unweighed bigint, oldest timestamptz, must_leave timestamptz, alert_at timestamptz) language sql stable security definer set search_path = pg_catalog, public as $$
  select c.kind, count(*), coalesce(sum(b.weight), 0), count(*) filter (where b.weight is null), min(b.stored_at), min(b.stored_at) + make_interval(hours => hospital.setting_int(p_branch, 'waste_limit_hours')), min(b.stored_at) + make_interval(hours => hospital.setting_int(p_branch, 'waste_alert_hours'))
    from hospital.waste_bags b join hospital.waste_collections c on c.id = b.collection_id where b.branch_id = p_branch and b.stored_at is not null and b.disposal_id is null group by grouping sets ((c.kind), ()) having count(*) > 0 $$;
-- a scanned label holds the digits only
create function hospital.waste_code(p text) returns text language sql immutable set search_path = pg_catalog as $$ select case when btrim(p) ~ '^\d{4,12}$' then 'ن-' || btrim(p) else btrim(p) end $$;

create function hospital.waste_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital.common(p_branch, 'waste') || jsonb_build_object(
    'can', jsonb_build_object('work', hospital.has_duty(p_branch, array['waste_worker', 'waste_supervisor']), 'manage', hospital.has_duty(p_branch, array['waste_supervisor'])),
    'issue_places', (select coalesce(jsonb_agg(n.name order by n.sort), '[]') from hospital.issue_places(p_branch) n),
    'today_kinds', (select coalesce(jsonb_object_agg(x.kind, jsonb_build_object('weight', x.w, 'bags', x.n, 'unweighed', x.u)), '{}') from (select c.kind, coalesce(sum(b.weight), 0) w, count(*) n, count(*) filter (where b.weight is null) u from hospital.waste_collections c join hospital.waste_bags b on b.collection_id = c.id
        where c.branch_id = p_branch and c.cancelled_at is null and hospital.day(c.created_at) = hospital.day(now()) group by c.kind) x),
    'collections', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'place', c.place, 'kind', c.kind, 'bags', c.bags, 'weight', (select sum(b.weight) from hospital.waste_bags b where b.collection_id = c.id), 'unweighed', (select count(*) from hospital.waste_bags b where b.collection_id = c.id and b.weight is null), 'by', hospital.who(c.created_by), 'at', c.created_at, 'codes', (select jsonb_agg(b.code order by b.id) from hospital.waste_bags b where b.collection_id = c.id),
        'items', (select jsonb_agg(jsonb_build_object('code', b.code, 'weight', b.weight, 'gone', b.disposal_id is not null) order by b.id) from hospital.waste_bags b where b.collection_id = c.id),
        'moved', exists (select 1 from hospital.waste_bags b where b.collection_id = c.id and b.disposal_id is not null)) order by c.created_at desc), '[]') from (select * from hospital.waste_collections where branch_id = p_branch and cancelled_at is null order by created_at desc limit 60) c),
    'outside', (select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'collection', b.collection_id, 'kind', b.kind, 'place', b.place, 'bags', b.bags, 'weight', b.weight) order by b.id desc), '[]') from (select b.*, c.kind, c.place, c.bags from hospital.waste_bags b join hospital.waste_collections c on c.id = b.collection_id
        where b.branch_id = p_branch and b.stored_at is null and c.cancelled_at is null order by b.id desc limit 500) b),
    'room', (select coalesce(jsonb_agg(jsonb_build_object('kind', r.kind, 'bags', r.bags, 'weight', r.weight, 'unweighed', r.unweighed, 'oldest', r.oldest, 'must_leave', r.must_leave, 'alert_at', r.alert_at) order by r.oldest), '[]') from hospital.waste_room(p_branch) r where r.kind is not null),
    'total', (select jsonb_build_object('bags', r.bags, 'weight', r.weight, 'unweighed', r.unweighed, 'oldest', r.oldest, 'must_leave', r.must_leave, 'alert_at', r.alert_at) from hospital.waste_room(p_branch) r where r.kind is null),
    'room_bags', (select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'kind', c.kind, 'place', c.place, 'at', b.stored_at, 'weight', b.weight) order by b.stored_at, b.id), '[]') from hospital.waste_bags b join hospital.waste_collections c on c.id = b.collection_id where b.branch_id = p_branch and b.stored_at is not null and b.disposal_id is null),
    'temperature', (select jsonb_build_object('degrees', t.degrees, 'at', t.at, 'by', hospital.who(t.by_id)) from hospital.waste_temperatures t where t.branch_id = p_branch and t.day = hospital.day(now())),
    'companies', (select coalesce(jsonb_agg(distinct x.company), '[]') from hospital.waste_disposals x where x.branch_id = p_branch),
    'disposals', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'company', x.company, 'driver', x.driver, 'car', x.car, 'stored', x.stored_weight, 'unweighed', x.unweighed, 'actual', x.actual_weight, 'receipt', x.receipt_no, 'file', x.receipt_file, 'at', x.created_at,
        'review', x.review_note, 'reviewed_by', hospital.who(x.reviewed_by), 'codes', (select jsonb_agg(b.code order by b.id) from hospital.waste_bags b where b.disposal_id = x.id)) order by x.created_at desc), '[]') from (select * from hospital.waste_disposals where branch_id = p_branch order by created_at desc limit 40) x)) $$;
create function public.hospital_waste(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'waste'); return hospital.waste_board(p_branch); end $$;

create function public.hospital_waste_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; test boolean; c hospital.waste_collections; x hospital.waste_disposals; n integer; w numeric; u integer; t text; codes text[] := '{}'; ws numeric[] := '{}'; g hospital.waste_bags; l jsonb; v uuid; i integer; f uuid; was jsonb;
begin
  me := hospital.access(p_branch, 'waste', case when p_action in ('collect', 'weigh', 'store') then array['waste_worker', 'waste_supervisor'] when p_action in ('dispose', 'review', 'cancel') then array['waste_supervisor'] else '{}' end);
  select setup_mode into test from hospital.branches where branch_id = p_branch;

  if p_action = 'collect' then
    t := hospital.issue_place(p_branch, p->>'place'); perform hospital.pick(p->>'kind', array['black', 'red', 'sharps', 'other'], 'اختر نوع النفاية');
    if coalesce(p->>'bags', '') !~ '^\d{1,2}$' or (p->>'bags')::int not between 1 and 50 then raise exception 'اكتب عدد الأكياس من 1 إلى 50'; end if;
    n := (p->>'bags')::int;
    if jsonb_typeof(p->'codes') = 'array' and jsonb_array_length(p->'codes') > n then raise exception 'عدد الأكواد أكبر من عدد الأكياس'; end if;
    if jsonb_typeof(p->'weights') = 'array' and jsonb_array_length(p->'weights') > n then raise exception 'عدد الأوزان أكبر من عدد الأكياس'; end if;
    for i in 0..n - 1 loop
      t := hospital.waste_code(coalesce(p->'codes'->>i, ''));
      if t = '' then loop t := hospital.next_no(p_branch, 'waste_bag', 'ن-'); exit when not exists (select 1 from hospital.waste_bags where branch_id = p_branch and code = t); end loop; end if;
      if length(t) > 40 then raise exception 'كود الكيس % طويل', i + 1; end if;
      if t = any(codes) or exists (select 1 from hospital.waste_bags where branch_id = p_branch and code = t) then raise exception 'الكود % مسجل من قبل. لكل كيس كود مختلف', t; end if;
      codes := codes || t; ws := ws || case when coalesce(p->'weights'->>i, '') <> '' then hospital.num(p->'weights'->>i, 0.001, 99999, 'اكتب وزن الكيس ' || i + 1 || ' بالأرقام') end;
    end loop;
    insert into hospital.waste_collections(branch_id, place, kind, bags, is_test, created_by) values (p_branch, p->>'place', p->>'kind', n, test, me) returning * into c;
    begin insert into hospital.waste_bags(branch_id, collection_id, code, weight, weighed_by, weighed_at) select p_branch, c.id, z, k, case when k is not null then me end, case when k is not null then now() end from unnest(codes, ws) with ordinality q(z, k, o) order by o;
    exception when unique_violation then raise exception 'أحد الأكواد مسجل من قبل. لكل كيس كود مختلف'; end;
    perform hospital.log(p_branch, 'waste', me, 'collected', c.id::text, null, jsonb_build_object('place', c.place, 'kind', c.kind, 'weights', to_jsonb(ws), 'codes', codes));

  elsif p_action = 'weigh' then
    select * into c from hospital.waste_collections where id::text = p->>'id' and branch_id = p_branch and cancelled_at is null for update;
    if not found then raise exception 'التجميع غير موجود'; end if;
    n := 0;
    for l in select z.value from jsonb_array_elements(case when jsonb_typeof(p->'bags') = 'array' then p->'bags' else '[]' end) z loop      -- [{code, weight}]: the bags that were on the scale
      select * into g from hospital.waste_bags where collection_id = c.id and code = l->>'code' for update;
      if not found then raise exception 'الكود % ليس من هذا التجميع', coalesce(l->>'code', '—'); end if;
      w := hospital.num(l->>'weight', 0.001, 99999, 'اكتب وزن الكيس ' || g.code || ' بالأرقام');
      if g.weight = w then continue; end if;
      if g.disposal_id is not null then raise exception 'سُلِّم الكيس %. لا يتغير وزنه', g.code; end if;
      if g.weight is not null and not hospital.has_duty(p_branch, array['waste_supervisor']) then raise exception 'وزن الكيس % مسجل. يعدله المشرف', g.code using errcode = '42501'; end if;
      update hospital.waste_bags set weight = w, weighed_by = me, weighed_at = now() where id = g.id; n := n + 1;
      perform hospital.log(p_branch, 'waste', me, 'weighed', g.code, to_jsonb(g.weight), to_jsonb(w));
    end loop;
    if n = 0 then raise exception 'اكتب وزن كيس واحد على الأقل'; end if;

  elsif p_action = 'store' then                                              -- a bag enters the room, or the day's temperature, or both
    t := hospital.waste_code(coalesce(p->>'code', ''));
    if t = '' and coalesce(p->>'degrees', '') = '' then raise exception 'اكتب كود الكيس أو درجة الحرارة'; end if;
    if t <> '' then
      select b.collection_id, b.stored_at into v, was from (select collection_id, to_jsonb(stored_at) stored_at from hospital.waste_bags where branch_id = p_branch and code = t for update) b;
      if not found or exists (select 1 from hospital.waste_collections z where z.id = v and z.cancelled_at is not null) then raise exception 'الكود % غير مسجل', t; end if;
      if was is not null then raise exception 'الكيس % دخل الغرفة من قبل', t; end if;
      update hospital.waste_bags set stored_at = now(), stored_by = me where collection_id = v and stored_at is null and (code = t or coalesce(p->>'all', '') = 'true');
      get diagnostics n = row_count;
      perform hospital.log(p_branch, 'waste', me, 'stored', v::text, null, jsonb_build_object('code', t, 'bags', n));
    end if;
    if coalesce(p->>'degrees', '') <> '' then
      w := hospital.degrees(p->>'degrees', 'اكتب الدرجة بالأرقام');
      select to_jsonb(z.degrees) into was from hospital.waste_temperatures z where z.branch_id = p_branch and z.day = hospital.day(now());
      insert into hospital.waste_temperatures(branch_id, day, degrees, at, by_id) values (p_branch, hospital.day(now()), w, now(), me) on conflict (branch_id, day) do update set degrees = excluded.degrees, at = excluded.at, by_id = excluded.by_id;
      perform hospital.log(p_branch, 'waste', me, 'temperature', hospital.day(now())::text, was, to_jsonb(w));
    end if;

  elsif p_action = 'dispose' then
    if coalesce(p->>'kind', '') not in ('', 'black', 'red', 'sharps', 'other') then raise exception 'اختر ما سيُسلَّم'; end if;
    perform 1 from hospital.branches where branch_id = p_branch for update;                                 -- two handovers of one room wait for each other
    select array_agg(b.id::text) into codes from hospital.waste_bags b join hospital.waste_collections z on z.id = b.collection_id
      where b.branch_id = p_branch and b.stored_at is not null and b.disposal_id is null and (coalesce(p->>'kind', '') = '' or z.kind = p->>'kind') and b.stored_at <= coalesce((p->>'seen')::timestamptz, now());   -- what the person saw, not a bag that came in after
    if codes is null then raise exception 'لا توجد نفايات في الغرفة للتسليم'; end if;
    select coalesce(sum(b.weight), 0), count(*) filter (where b.weight is null) into w, u from hospital.waste_bags b where b.id = any(codes::bigint[]);
    perform hospital.num(p->>'actual', 0.001, 99999, 'اكتب الوزن الفعلي'); perform hospital.need(p->>'receipt', 1, 60, 'اكتب رقم إيصال التخلص الرسمي');
    if exists (select 1 from hospital.waste_disposals z where z.branch_id = p_branch and z.company = btrim(p->>'company') and z.receipt_no = btrim(p->>'receipt')) then raise exception 'رقم الإيصال مسجل من قبل لهذه الشركة'; end if;
    if jsonb_typeof(p->'picture') is distinct from 'object' then raise exception 'أرفق صورة الإيصال موقعًا ومختومًا'; end if;
    f := hospital.file_add(p_branch, 'waste', 'photo', 'إيصال تخلص ' || btrim(p->>'receipt'), p->'picture', me);
    insert into hospital.waste_disposals(branch_id, company, driver, car, stored_weight, unweighed, actual_weight, receipt_no, receipt_file, is_test, created_by) values (p_branch, hospital.need(p->>'company', 2, 120, 'اكتب اسم الشركة أو الجهة'),
      hospital.need(p->>'driver', 2, 120, 'اكتب اسم السائق'), hospital.need(p->>'car', 2, 40, 'اكتب رقم السيارة'), w, u, (p->>'actual')::numeric, btrim(p->>'receipt'), f, test, me) returning * into x;
    update hospital.waste_bags set disposal_id = x.id where id = any(codes::bigint[]);
    perform hospital.log(p_branch, 'waste', me, 'disposed', x.id::text, null, jsonb_build_object('stored', w, 'actual', x.actual_weight, 'receipt', x.receipt_no, 'bags', cardinality(codes)));

  elsif p_action = 'review' then
    t := hospital.need(p->>'note', 3, 500, 'اكتب نتيجة المراجعة');
    update hospital.waste_disposals set review_note = t, reviewed_by = me, reviewed_at = now() where id::text = p->>'id' and branch_id = p_branch returning * into x;
    if not found then raise exception 'التسليم غير موجود'; end if;
    perform hospital.log(p_branch, 'waste', me, 'reviewed', x.id::text, null, null, t);

  elsif p_action = 'cancel' then                                             -- a wrong entry, before any bag of it left the hospital. Its codes stay taken
    t := hospital.need(p->>'reason', 3, 300, 'اكتب سبب الإلغاء');
    select * into c from hospital.waste_collections where id::text = p->>'id' and branch_id = p_branch and cancelled_at is null for update;
    if not found then raise exception 'التجميع غير موجود'; end if;
    if exists (select 1 from hospital.waste_bags where collection_id = c.id and disposal_id is not null) then raise exception 'سُلِّمت النفايات. لا يُلغى التجميع'; end if;
    update hospital.waste_collections set cancelled_at = now(), cancelled_by = me, cancel_reason = t where id = c.id;
    update hospital.waste_bags set stored_at = null, stored_by = null where collection_id = c.id;
    perform hospital.log(p_branch, 'waste', me, 'cancelled', c.id::text, to_jsonb(c), null, t);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.waste_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.waste_room
-- grant-decision: hospital.waste_board
-- grant-decision: public.hospital_waste
-- grant-decision: public.hospital_waste_act
revoke all on function public.hospital_waste(uuid, jsonb), public.hospital_waste_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_waste(uuid, jsonb), public.hospital_waste_act(uuid, text, jsonb) to authenticated;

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
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; sw constant uuid := '00000000-0000-4000-8000-000000000002'; r jsonb; m text := ''; i int; pl text; pic jsonb;
begin
  for i in 1..5 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.hospital_waste(%L)', z)); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone', m = '', m);
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on) values (z, 'waste', true);
  perform pg_temp.duty(1, 'waste_worker'), pg_temp.duty(2, 'waste_supervisor'); select name into pl from hospital.issue_places(z) order by sort limit 1;
  pic := jsonb_build_object('mime', 'image/jpeg', 'b64', encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64'));
  perform pg_temp.me(1); r := public.hospital_waste_act(z, 'collect', jsonb_build_object('place', pl, 'kind', 'red', 'bags', '3', 'weights', jsonb_build_array('1', '2', '3')));
  insert into dry(step, ok, actual) values ('three bags, three codes', jsonb_array_length(r->'collections'->0->'codes') = 3, r->'collections'->0->>'codes');
  r := public.hospital_waste_act(z, 'store', jsonb_build_object('code', r->'collections'->0->'codes'->>0, 'all', 'true', 'degrees', '16'));
  insert into dry(step, ok, actual) values ('the room: 6 kg, 72 hours to leave', (r->'total'->>'weight')::numeric = 6 and (r->'total'->>'must_leave')::timestamptz - (r->'total'->>'oldest')::timestamptz = interval '72 hours', r->>'total');
  insert into dry(step, ok, actual) select 'the worker cannot hand over', q = '', q from pg_temp.refused(format('select public.hospital_waste_act(%L, ''dispose'', ''{}'')', z)) q;
  perform pg_temp.me(2); insert into dry(step, ok, actual) select 'no handover without the picture of the receipt', q = '', q from pg_temp.refused(format('select public.hospital_waste_act(%L, ''dispose'', %L)', z, jsonb_build_object('company', 'شركة تجربة', 'driver', 'سائق تجربة', 'car', 'أ ب 1', 'actual', '5', 'receipt', '1')), 'P0001') q;
  r := public.hospital_waste_act(z, 'dispose', jsonb_build_object('company', 'شركة تجربة', 'driver', 'سائق تجربة', 'car', 'أ ب 1', 'actual', '5', 'receipt', '1', 'picture', pic));
  insert into dry(step, ok, actual) values ('handed over, the difference is kept, the room is empty', (r->'disposals'->0->>'stored')::numeric = 6 and (r->'disposals'->0->>'actual')::numeric = 5 and r->>'total' is null, r->'disposals'->0->>'receipt');
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.hospital_waste(%L)', z)) q;
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.waste_collections where not is_test) then raise exception 'فيه تجميعات حقيقية: احفظها الأول'; end if; end $$;
drop function public.hospital_waste(uuid, jsonb), public.hospital_waste_act(uuid, text, jsonb), hospital.waste_board(uuid), hospital.waste_room(uuid), hospital.waste_code(text);
drop table hospital.waste_temperatures, hospital.waste_bags, hospital.waste_disposals, hospital.waste_collections;
delete from hospital.numbers where kind = 'waste_bag'; delete from hospital.audit where service = 'waste'; delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'waste'); delete from hospital.notices where service = 'waste';
delete from hospital.files where service = 'waste'; delete from hospital.settings where key like 'waste\_%'; delete from hospital.setting_history where key like 'waste\_%'; delete from hospital.setting_keys where service = 'waste';
delete from hospital.assignments where duty in ('waste_worker', 'waste_supervisor'); delete from hospital.duties where code in ('waste_worker', 'waste_supervisor');
delete from hospital.branch_services where service = 'waste'; delete from hospital.services where code = 'waste';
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

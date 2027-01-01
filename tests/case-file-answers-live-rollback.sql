-- The case file: the medical director's three answers
-- A dry run of 20270102100000_case_file_answers.sql on the live server (after 20261231300000). Invented accounts (@invalid.test), patients, class, beds, tests and prices only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint case_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'i' || indexdef from pg_indexes where schemaname = 'case_file'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) everything, (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.oid::regprocedure::text !~ '^(case_file\.(day_case_price|orders_of|from_days|from_companion|from_orders|sync|one|head|setup_board)|case_file_act|case_file_setup_act)\('
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and not (a.attrelid = 'case_file.branches'::regclass and a.attname in ('day_case', 'day_case_share'))
    union all select 'i' || indexdef from pg_indexes where schemaname = 'case_file' and indexname <> 'companions_one_open'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) outside, (select count(*) from case_file.lines) n_lines, (select md5(coalesce(string_agg(l.id || coalesce(l.ref, '') || l.name || l.qty, '|' order by l.id), '')) from case_file.lines l) lines;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('case_file.from_operations(case_file.accounts)') is null or to_regclass('lab_rad.exams') is null then raise exception 'طبّق 20261231300000 وملفات المعمل والأشعة الأول'; end if;
  if to_regprocedure('case_file.orders_of(case_file.accounts)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
-- >>> pins >>>
do $$ declare r record; begin
  for r in select * from (values
    ('case_file.from_days(case_file.accounts)', '4784bb63a5461c598cf886290404a53f'),
    ('case_file.from_companion(case_file.accounts)', '391cf37d68d0d3f180cbce5c510d8bdc'),
    ('case_file.from_orders(case_file.accounts, text)', '896ae506bf57981626b1654aa3a412b0'),
    ('case_file.sync(uuid)', '52067a7a6292d40e6b5f75e8c79f672b'),
    ('case_file.one(case_file.accounts)', '208c9ee19a6c706e1b061af4cbbada8a'),
    ('public.case_file_act(uuid, text, jsonb)', 'c8dccb9ff6d410f9efc86dc3474f7791'),
    ('case_file.head(uuid)', 'a4dfa3d495aa202c1c1994a3e7d3f628'),
    ('case_file.setup_board(uuid)', 'a2d5f5c1c73124c76c378253949daed5'),
    ('public.case_file_setup_act(uuid, text, jsonb)', '17150cbfd0b6749233d87d1268170f11')
  ) x(f, h) loop
    if to_regprocedure(r.f) is null or (select md5(prosrc) from pg_proc where oid = to_regprocedure(r.f)) <> r.h then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء', r.f; end if;
  end loop;
end $$;
-- <<< pins <<<

alter table case_file.branches add column day_case text not null default 'share' check (day_case in ('share', 'own')), add column day_case_share integer not null default 50 check (day_case_share between 1 and 100);
-- one open row for each companion, not for each account
drop index case_file.companions_one_open;
create unique index companions_one_open on case_file.companions(account_id, name) where to_at is null;

-- ───────────────────────── the day case ─────────────────────────
-- the price of a day case of a class at a moment, by the way the branch chose. null = no price
create function case_file.day_case_price(p_branch uuid, p_class integer, p_at timestamptz) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select case when day_case = 'own' then case_file.price_at(p_class, 'day_case', p_at) else round(case_file.price_at(p_class, 'stay', p_at) * day_case_share / 100, 2) end from case_file.branches where branch_id = p_branch $$;
-- as in 20261231110000; only the price of a day case, and the words that say how it was worked out. The class is the one at the entry
create or replace function case_file.from_days(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select 'day_case', 'stay', 'حالة نهارية', concat_ws(' · ', nullif(y.procedure_name, ''), case when s.day_case = 'share' and v.price is not null then s.day_case_share || '% من سعر يوم الإقامة' end), 1::numeric, v.price, y.started_at, null::uuid, 'coverage', c.id
    from inpatient.stays y join case_file.branches s on s.branch_id = a.branch_id cross join lateral (select case_file.class_at(y.id, y.started_at) id) c
    cross join lateral (select case_file.day_case_price(a.branch_id, c.id, y.started_at) price) v where y.id = a.stay_id and y.kind = 'day_case'
  union all
  select d.day::text, 'stay', 'يوم إقامة', '', 1, case_file.price_at(c.id, 'stay', d.at), d.at, null, 'coverage', c.id
    from inpatient.stays y cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d cross join lateral (select case_file.class_at(y.id, d.at) id) c
   where y.id = a.stay_id and y.kind = 'stay' and d.counted $$;

-- ───────────────────────── the companions ─────────────────────────
-- the companions: each of them one amount by the class of the room, for each counted day of the patient on which he was there. Two on one day, together or one after the other, are two amounts.
-- The same name that left and came back on one day is one person: one amount. ref = the day and the companion's id.
-- A line from before this file has the day alone as its ref: it stays the line of the companion it was written for (the first one told before it), so nobody is counted twice
create or replace function case_file.from_companion(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  with k as (select d.day, greatest(d.at, m.from_at) at, m.id, m.name, m.bearer, m.by_id, m.at told, row_number() over (partition by d.day, m.name order by m.at, m.id) n
    from case_file.companions m join inpatient.stays y on y.id = a.stay_id cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d
   where m.account_id = a.id and d.counted and m.from_at < case_file.day_starts(a.branch_id, d.day + 1) and coalesce(m.to_at, 'infinity') > d.at and m.from_at <= now()),
  o as (select distinct on (k.day) k.day, k.id from k join case_file.lines l on l.account_id = a.id and l.source = 'companion' and l.ref = k.day::text and l.reverses is null and not l.reversed and k.told <= l.created_at where k.n = 1 order by k.day, k.told, k.id)
  select case when o.id is null then k.day || ':' || k.id else k.day::text end, 'companion', 'مرافق', k.name || ' · الإقامة والوجبات الأساسية', 1::numeric, case_file.price_at(c.id, 'companion', k.at), k.at, k.by_id, k.bearer, c.id
    from k left join o on o.day = k.day and o.id = k.id cross join lateral (select case_file.class_at(a.stay_id, k.at) id) c where k.n = 1 $$;

-- ───────────────────────── tests and images ─────────────────────────
-- what was ordered for the patient while he is inside: lab_rad.orders, read only. An order of the outpatient clinics is not on this account, and a closed one is nothing. done_at null = it waits
create function case_file.orders_of(a case_file.accounts) returns table (id uuid, kind text, name text, doctor text, status text, at timestamptz, by_id uuid, done_at timestamptz, done_by uuid) language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id, case when t.kind = 'lab' then 'lab' else 'radiology' end, t.name, o.doctor, o.status, o.created_at, o.created_by, case when d.done then coalesce(s.collected_at, e.ended_at, o.created_at) end, case when d.done then coalesce(s.collected_by, e.ended_by, o.created_by) end
    from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join inpatient.stays y on y.id = a.stay_id
    left join lab_rad.samples s on s.order_id = o.id and s.rejected_at is null left join lab_rad.exams e on e.order_id = o.id
    cross join lateral (select case when t.kind = 'lab' then o.status not in ('waiting', 'rejected') else o.status in ('ended', 'reported') end done) d
   where o.branch_id = a.branch_id and o.patient_id = a.patient_id and o.source <> 'clinics' and o.status <> 'closed'
     and o.created_at >= y.started_at and (y.ended_at is null or o.created_at <= y.ended_at) $$;
-- only what was carried out reaches the account, at the time it was carried out and by who did it. The reference is the order, as before: a line that is there already is not written again
create or replace function case_file.from_orders(a case_file.accounts, p_kind text) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id::text, o.kind, o.name, o.doctor, 1::numeric, null::numeric, o.done_at, o.done_by, 'coverage', null::integer from case_file.orders_of(a) o where o.kind = p_kind and o.done_at is not null $$;

-- as in 20261231300000; only the words of the opposite line of a test or an image that is on the account and was not carried out yet
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record; op record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id, x.ref from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام'
        else case when s in ('lab', 'radiology') and exists (select 1 from lab_rad.orders o where o.id::text = l.ref and o.status <> 'closed') then 'لم يُنفَّذ الطلب بعد، ويُضاف عند تنفيذه' else 'أُلغي من مصدره' end end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
  -- the closed operations of the stay: each ready row once, through the one door
  for op in select x.* from case_file.from_operations(a) with ordinality x(ref, grp, name, detail, qty, unit_price, at, by_id, bearer, class_id, n)
      where not exists (select 1 from case_file.lines k where k.account_id = a.id and k.source = 'operation' and k.ref = x.ref and k.reverses is null and not k.reversed) order by x.n loop
    perform case_file.operation_line(a.stay_id, op.ref, op.name, op.grp, op.qty, null, op.at, op.by_id);
  end loop;
end $$;

-- ───────────────────────── reading and writing ─────────────────────────
-- as in 20261231110000, and: the companion's id on his lines («ref» stays the day), and the orders that wait to be carried out
create or replace function case_file.one(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select l.*, q.payer, q.patient from case_file.lines l left join case_file.parts(a) q on q.id = l.id where l.account_id = a.id)
  select case_file.file_row(a) || jsonb_build_object('doctor', y.doctor, 'source', y.source, 'source_name', y.source_name, 'procedure', y.procedure_name,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('grp', g.grp, 'total', g.t, 'payer', g.e, 'patient', g.p, 'unsplit', g.u, 'n', g.n)), '[]') from (select grp, sum(amount) filter (where state = 'on') t, coalesce(sum(payer), 0) e, coalesce(sum(patient), 0) p, bool_or(state = 'on' and amount is not null and payer is null) u, count(*) n from x group by grp) g),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'grp', x.grp, 'source', x.source, 'ref', case when x.source = 'companion' or (x.source = 'day' and x.ref <> 'day_case') then left(x.ref, 10) end, 'companion', case when x.source = 'companion' then nullif(split_part(x.ref, ':', 2), '') end, 'name', x.name, 'detail', x.detail, 'qty', x.qty, 'unit_price', x.unit_price, 'amount', x.amount, 'payer', x.payer, 'patient', x.patient,
        'class', (select name from case_file.classes where id = x.class_id), 'bearer', x.bearer, 'state', x.state, 'reversed', x.reversed, 'reverses', x.reverses, 'corrects', x.corrects, 'at', x.at, 'by', hospital.who(x.by_id), 'mine', x.by_id = public.my_admin_id(), 'reason', x.reason,
        'decided_by', hospital.who(x.decided_by), 'decided_at', x.decided_at, 'decide_note', x.decide_note) order by x.at, x.id), '[]') from x),
    'day_list', case when y.kind = 'stay' then (select jsonb_agg(jsonb_build_object('day', d.day, 'counted', d.counted, 'why', d.why) order by d.day) from case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d) else '[]' end,
    'companions', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'bearer', m.bearer, 'from', m.from_at, 'to', m.to_at, 'by', hospital.who(m.by_id)) order by m.from_at), '[]') from case_file.companions m where m.account_id = a.id),
    'orders_waiting', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'kind', o.kind, 'name', o.name, 'doctor', o.doctor, 'status', o.status, 'at', o.at, 'by', hospital.who(o.by_id)) order by o.at, o.id), '[]') from case_file.orders_of(a) o where o.done_at is null),
    'payments', (select coalesce(jsonb_agg(case_file.pay_row(z) order by z.asked_at desc), '[]') from case_file.payments z where z.account_id = a.id),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'action', r.action, 'told', r.told, 'told_at', r.told_at, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) order by r.id desc), '[]') from case_file.reviews r where r.account_id = a.id),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'before', u.before, 'after', u.after, 'reason', u.reason) order by u.id desc), '[]') from (select * from case_file.audit where account_id = a.id order by id desc limit 100) u))
    from inpatient.stays y where y.id = a.stay_id $$;
-- as in 20261231110000; more than one companion may be open, and the one who leaves is named
create or replace function public.case_file_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a case_file.accounts; y inpatient.stays; l case_file.lines; m case_file.companions; z case_file.payments; t text; v numeric; q numeric; f timestamptz; b jsonb; was jsonb;
begin
  me := case_file.access(p_branch, case when p_action in ('receive', 'void') then array['hospital_cash'] else array['patient_accounts'] end);
  select * into a from case_file.accounts where id::text = p->>'account' and branch_id = p_branch for update;
  if not found then raise exception 'الملف غير موجود'; end if;
  select * into y from inpatient.stays where id = a.stay_id;
  if p_action <> 'receive' and p_action <> 'void' then perform case_file.sync(a.id); end if;

  if p_action = 'terms' then                                                 -- the payer's percentage, and what it approved: an amount, days, or both
    if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة لها موافقة'; end if;
    if coalesce(btrim(p->>'share'), '') <> '' then v := round(hospital.num(p->>'share', 0, 100, 'اكتب نسبة الجهة من 0 إلى 100'), 2); end if;
    if coalesce(btrim(p->>'amount'), '') <> '' then q := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب مبلغ الموافقة بالأرقام'), 2); end if;
    if coalesce(btrim(p->>'days'), '') <> '' and p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if;
    was := jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days); b := jsonb_build_object('share', v, 'amount', q, 'days', nullif(p->>'days', '')::int);
    if b = was then raise exception 'لم يتغيّر شيء'; end if;
    if was <> '{"share":null,"amount":null,"days":null}' then t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التغيير'); else t := left(btrim(coalesce(p->>'reason', '')), 500); end if;
    update case_file.accounts set payer_share = v, limit_amount = q, limit_days = nullif(p->>'days', '')::int where id = a.id returning * into a;
    perform case_file.log(a, me, 'terms', was, b, t);

  elsif p_action = 'companion' then
    t := regexp_replace(hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق'), '\s+', ' ', 'g'); perform hospital.pick(p->>'bearer', array['patient', 'payer'], 'اختر على حساب من');
    if y.payer = 'cash' and p->>'bearer' = 'payer' then raise exception 'المريض نقدي: المرافق على المريض'; end if;
    if y.ended_at is not null then raise exception 'خرج المريض'; end if;
    f := inpatient.at(p->>'from'); if f > now() + interval '10 minutes' then raise exception 'وقت البداية لم يأت بعد'; end if; f := least(greatest(f, y.started_at), now());
    if exists (select 1 from case_file.companions where account_id = a.id and name = t and coalesce(to_at, 'infinity') > f) then raise exception 'هذا المرافق مسجَّل في هذا الوقت'; end if;
    insert into case_file.companions(branch_id, account_id, name, bearer, from_at, by_id) values (p_branch, a.id, t, p->>'bearer', f, me);
    perform case_file.log(a, me, 'companion', null, jsonb_build_object('name', t, 'from', f, 'bearer', p->>'bearer')); perform case_file.sync(a.id);
  elsif p_action = 'companion_end' then
    if coalesce(p->>'companion', '') = '' and (select count(*) from case_file.companions where account_id = a.id and to_at is null) > 1 then raise exception 'اختر المرافق الذي خرج'; end if;
    select * into m from case_file.companions where account_id = a.id and to_at is null and (coalesce(p->>'companion', '') = '' or id::text = p->>'companion') for update; if not found then raise exception 'لا يوجد مرافق الآن'; end if;
    f := inpatient.at(p->>'to'); if f < m.from_at - interval '1 minute' or f > now() + interval '10 minutes' then raise exception 'وقت الخروج يكون بعد البداية وليس في المستقبل'; end if; f := greatest(least(f, now()), m.from_at);
    update case_file.companions set to_at = f, ended_by = me where id = m.id;
    perform case_file.log(a, me, 'companion_end', null, jsonb_build_object('name', m.name, 'to', f)); perform case_file.sync(a.id);

  elsif p_action = 'manual' then                                             -- it waits: another person of the same duty approves it
    t := hospital.need(p->>'name', 2, 200, 'اكتب اسم الخدمة أو الصنف'); perform hospital.pick(p->>'grp', array['stay', 'medical', 'supplies', 'drugs', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other'], 'اختر المجموعة');
    q := hospital.num(p->>'qty', 0.001, 9999, 'اكتب العدد'); v := round(hospital.num(p->>'price', 0, 9999999, 'اكتب السعر. خدمة بلا سعر لا تُسجَّل'), 2);
    perform hospital.pick(p->>'bearer', case when y.payer = 'cash' then array['coverage', 'patient'] else array['coverage', 'patient', 'payer'] end, 'اختر من يتحمله'); perform hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإضافة');
    insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, bearer, state, at, by_id, reason) values (p_branch, a.id, 'manual', p->>'grp', t, q, v, round(q * v, 2), p->>'bearer', 'waiting', now(), me, btrim(p->>'reason')) returning * into l;
    perform case_file.log(a, me, 'manual', null, jsonb_build_object('name', t, 'amount', l.amount), l.reason);
  elsif p_action in ('correct', 'bearer') then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if l.reversed or l.reverses is not null or l.corrects is not null or l.state <> 'on' then raise exception 'هذا البند لا يُعدَّل'; end if;
    t := hospital.need(p->>'reason', 3, 500, 'اكتب السبب');
    if p_action = 'bearer' then
      if y.payer = 'cash' then raise exception 'المريض نقدي: كل البنود عليه'; end if;
      perform hospital.pick(p->>'bearer', array['coverage', 'patient', 'payer'], 'اختر من يتحمله'); if l.bearer = p->>'bearer' then raise exception 'لم يتغيّر شيء'; end if;
      update case_file.lines set bearer = p->>'bearer' where id = l.id or corrects = l.id;
      perform case_file.log(a, me, 'bearer', jsonb_build_object('name', l.name, 'bearer', l.bearer), jsonb_build_object('name', l.name, 'bearer', p->>'bearer'), t);
    else                                                                     -- the right amount is typed; the new line is the difference
      v := round(hospital.num(p->>'amount', 0, 99999999, 'اكتب المبلغ الصحيح'), 2);
      if exists (select 1 from case_file.lines where corrects = l.id and state = 'waiting') then raise exception 'يوجد تصحيح ينتظر الاعتماد'; end if;
      select coalesce(l.amount, 0) + coalesce(sum(amount), 0) into q from case_file.lines where corrects = l.id and state = 'on';
      if v = q and (l.amount is not null or exists (select 1 from case_file.lines where corrects = l.id and state = 'on')) then raise exception 'لم يتغيّر شيء'; end if;
      insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, class_id, bearer, state, corrects, at, by_id, reason) values (p_branch, a.id, 'manual', l.grp, 'تصحيح: ' || left(l.name, 180), 1, v - q, v - q, l.class_id, l.bearer, 'waiting', l.id, now(), me, t);
      perform case_file.log(a, me, 'correct', jsonb_build_object('name', l.name, 'amount', case when l.amount is null and q = 0 then null else q end), jsonb_build_object('name', l.name, 'amount', v), t);
    end if;
  elsif p_action = 'decide' then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found or l.state <> 'waiting' then raise exception 'البند لا ينتظر الاعتماد'; end if;
    if l.by_id = me then raise exception 'يعتمد البند شخص آخر غير من سجّله' using errcode = '42501'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
    if (p->>'ok')::boolean then t := left(btrim(coalesce(p->>'note', '')), 500); else t := hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update case_file.lines set state = case when (p->>'ok')::boolean then 'on' else 'refused' end, decided_by = me, decided_at = now(), decide_note = t where id = l.id;
    perform case_file.log(a, me, case when (p->>'ok')::boolean then 'approved' else 'refused' end, null, jsonb_build_object('name', l.name, 'amount', l.amount), t);

  elsif p_action = 'ask' then                                                -- payments: a record only, nothing is posted anywhere
    v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المطلوب'), 2); perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ');
    if exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then raise exception 'يوجد طلب دفعة ينتظر الخزنة'; end if;
    insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, p->>'told', left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', p->>'told'), p->>'note');
  elsif p_action in ('ask_cancel', 'receive', 'void') then
    select * into z from case_file.payments where id::text = p->>'payment' and account_id = a.id for update; if not found then raise exception 'الدفعة غير موجودة'; end if;
    if z.state <> (case p_action when 'void' then 'paid' else 'waiting' end) then raise exception '%', case when z.state = 'paid' then 'سُجِّل إيصال هذه الدفعة من قبل' when z.state = 'cancelled' then 'الدفعة ملغاة' else 'الدفعة لم تُحصَّل بعد' end; end if;
    if p_action = 'receive' then
      v := round(hospital.num(p->>'received', 0.01, 99999999, 'اكتب المبلغ المستلم'), 2); perform hospital.pick(p->>'method', array['cash', 'card', 'transfer'], 'اختر طريقة الدفع'); t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments where branch_id = p_branch and receipt_no = t and state = 'paid') then raise exception 'رقم الإيصال مسجل من قبل'; end if;
      update case_file.payments set state = 'paid', received = v, method = p->>'method', receipt_no = t, received_by = me, received_at = now() where id = z.id;
      perform case_file.log(a, me, 'receive', null, jsonb_build_object('amount', v, 'receipt', t, 'method', p->>'method'));
    else
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled', cancelled_by = me, cancelled_at = now(), cancel_reason = t where id = z.id;
      perform case_file.log(a, me, p_action, jsonb_build_object('amount', coalesce(z.received, z.amount), 'receipt', z.receipt_no), null, t);
    end if;

  elsif p_action = 'review' then
    perform hospital.pick(p->>'action', array['ok', 'extend', 'payment', 'doctor'], 'اختر الإجراء');
    if p->>'action' = 'extend' and y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد موافقة تُمدَّد'; end if;
    if coalesce(p->>'told', '') <> '' then
      perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ'); if coalesce(p->>'told_at', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب وقت الإبلاغ مثل 09:15'; end if;
      f := inpatient.at(hospital.day(now()) || 'T' || (p->>'told_at')); if f > now() + interval '10 minutes' then raise exception 'وقت الإبلاغ لم يأت بعد'; end if;
    elsif p->>'action' in ('extend', 'payment') then raise exception 'اختر من أُبلغ'; end if;
    insert into case_file.reviews(branch_id, account_id, day, action, told, told_at, note, by_id) values (p_branch, a.id, hospital.day(now()), p->>'action', nullif(p->>'told', ''), f, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'review', null, jsonb_build_object('action', p->>'action', 'told', nullif(p->>'told', '')), p->>'note');
  else raise exception 'إجراء غير معروف';
  end if;
  b := case_file.board(p_branch);
  if (b #>> '{can,accounts}')::boolean then select * into a from case_file.accounts where id = a.id; b := b || jsonb_build_object('file', case_file.one(a)); end if;
  return b;
end $$;

-- ───────────────────────── the setup ─────────────────────────
-- as in 20261231100000, and the two settings of the day case among the rules
create or replace function case_file.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', b.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']), 'setup', public.has_role('super_admin')),
    'rules', jsonb_build_object('day_start', to_char(b.day_start, 'HH24:MI'), 'leave_hours', b.leave_hours, 'short_stay', b.short_stay, 'before_start', b.before_start, 'alert_percent', b.alert_percent, 'day_case', b.day_case, 'day_case_share', b.day_case_share))
    from case_file.branches b join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;
-- as in 20261231100000, and what a day case of the class comes to now
create or replace function case_file.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case_file.head(p_branch) || jsonb_build_object(
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'active', c.active, 'stay', case_file.price_now(c.id, 'stay'), 'companion', case_file.price_now(c.id, 'companion'), 'day_case', case_file.price_now(c.id, 'day_case'), 'day_case_now', case_file.day_case_price(p_branch, c.id, now())) order by c.id), '[]')
      from case_file.classes c where c.branch_id = p_branch),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'class_id', (select class_id from case_file.placed where unit_id = u.id),
        'beds', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'class_id', (select class_id from case_file.placed where bed_id = d.id)) order by d.sort, d.id), '[]') from inpatient.beds d where d.unit_id = u.id)) order by u.sort, u.id), '[]')
      from inpatient.units u where u.branch_id = p_branch and u.counted),
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort) from hospital.duties d where d.code in ('patient_accounts', 'hospital_cash')),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', hospital.who(x.by_id), 'what', x.what, 'before', x.before, 'after', x.after) order by x.id desc), '[]') from (select * from case_file.setting_history where branch_id = p_branch order by id desc limit 60) x)) $$;
-- as in 20261231100000, and the action «day_case». A class saved without the field of the day case keeps its stored price
create or replace function public.case_file_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := case_file.setup_access(p_branch); s case_file.branches; c case_file.classes; a hospital.assignments; t text; k text; v numeric; was jsonb; now_ jsonb; v_unit integer; v_bed integer; n integer;
begin
  select * into s from case_file.branches where branch_id = p_branch for update;
  if p_action = 'rules' then
    if coalesce(p->>'day_start', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب بداية اليوم مثل 12:00'; end if;
    perform hospital.num(p->>'leave_hours', 0, 72, 'اكتب عدد الساعات من 0 إلى 72'); perform hospital.num(p->>'alert_percent', 1, 100, 'اكتب نسبة التنبيه من 1 إلى 100');
    if p->>'leave_hours' !~ '^\d+$' or p->>'alert_percent' !~ '^\d+$' then raise exception 'اكتب أرقامًا صحيحة'; end if;
    perform hospital.pick(p->>'short_stay', array['one', 'none'], 'اختر حساب الإقامة القصيرة'); perform hospital.pick(p->>'before_start', array['join', 'own'], 'اختر حساب ما قبل بداية اليوم');
    was := case_file.head(p_branch)->'rules';
    update case_file.branches set day_start = (p->>'day_start')::time, leave_hours = (p->>'leave_hours')::int, short_stay = p->>'short_stay', before_start = p->>'before_start', alert_percent = (p->>'alert_percent')::int, updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := case_file.head(p_branch)->'rules'; if now_ is distinct from was then perform case_file.remember(p_branch, me, 'rules', was, now_); end if;

  elsif p_action = 'day_case' then                                           -- a share of the day's stay price, or a price of its own for each class
    perform hospital.pick(p->>'day_case', array['share', 'own'], 'اختر طريقة حساب الحالة النهارية'); k := case when p->>'day_case' = 'share' then p->>'share' else s.day_case_share::text end;
    perform hospital.num(k, 1, 100, 'اكتب النسبة من 1 إلى 100'); if k !~ '^\d+$' then raise exception 'اكتب النسبة رقمًا صحيحًا'; end if;
    was := jsonb_build_object('day_case', s.day_case, 'share', s.day_case_share); now_ := jsonb_build_object('day_case', p->>'day_case', 'share', k::int);
    if now_ is distinct from was then
      update case_file.branches set day_case = p->>'day_case', day_case_share = k::int, updated_by = me, updated_at = now() where branch_id = p_branch;
      perform case_file.remember(p_branch, me, 'day_case', was, now_);
    end if;

  elsif p_action = 'class' then                                              -- a class and its three prices. An empty price = none
    t := hospital.need(p->>'name', 2, 60, 'اكتب اسم الدرجة');
    if exists (select 1 from case_file.classes where branch_id = p_branch and name = t and id::text is distinct from nullif(p->>'id', '')) then raise exception 'توجد درجة بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then insert into case_file.classes(branch_id, name) values (p_branch, t) returning * into c;
    else
      select * into c from case_file.classes where id::text = p->>'id' and branch_id = p_branch for update; if not found then raise exception 'الدرجة غير موجودة'; end if;
      if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر حالة الدرجة'; end if;
      if not (p->>'active')::boolean and exists (select 1 from case_file.placed where class_id = c.id) then raise exception 'الدرجة مستخدمة في وحدة أو سرير. غيّرها هناك أولًا'; end if;
      was := jsonb_build_object('name', c.name, 'active', c.active);
      update case_file.classes set name = t, active = (p->>'active')::boolean where id = c.id returning * into c;
    end if;
    now_ := jsonb_build_object('name', c.name, 'active', c.active);
    foreach k in array array['stay', 'companion', 'day_case'] loop
      continue when k = 'day_case' and not p ? k;                              -- the screen does not show it while it is worked out: its stored price stays
      v := case when coalesce(btrim(p->>k), '') = '' then null else round(hospital.num(p->>k, 0, 9999999, 'اكتب السعر بالأرقام'), 2) end;
      if was is not null then was := was || jsonb_build_object(k, case_file.price_now(c.id, k)); end if; now_ := now_ || jsonb_build_object(k, v);
      if v is distinct from case_file.price_now(c.id, k) then insert into case_file.prices(branch_id, class_id, kind, price, by_id) values (p_branch, c.id, k, v, me); end if;
    end loop;
    if now_ is distinct from was then perform case_file.remember(p_branch, me, 'class', was, now_); end if;

  elsif p_action = 'place' then                                              -- the class of a unit, or of one bed. Empty = none (a bed goes back to its unit's class)
    if coalesce(p->>'bed_id', '') <> '' then select id into v_bed from inpatient.beds where id::text = p->>'bed_id' and branch_id = p_branch;
    else select id into v_unit from inpatient.units where id::text = p->>'unit_id' and branch_id = p_branch; end if;
    if v_bed is null and v_unit is null then raise exception 'اختر الوحدة أو السرير'; end if;
    if coalesce(p->>'class_id', '') <> '' then select * into c from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch and active; if not found then raise exception 'اختر الدرجة'; end if; end if;
    select x.class_id into n from case_file.placed x where x.bed_id = v_bed or x.unit_id = v_unit;
    if n is distinct from c.id then
      delete from case_file.placed where bed_id = v_bed or unit_id = v_unit;
      if c.id is not null then insert into case_file.placed(branch_id, unit_id, bed_id, class_id, by_id) values (p_branch, v_unit, v_bed, c.id, me); end if;
      t := coalesce((select u.name || ' · ' || d.name from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.id = v_bed), (select name from inpatient.units where id = v_unit));
      perform case_file.remember(p_branch, me, 'place', jsonb_build_object('place', t, 'class', (select name from case_file.classes where id = n)), jsonb_build_object('place', t, 'class', c.name));
    end if;

  elsif p_action = 'assign' then
    select name into k from hospital.duties where code = p->>'duty' and code in ('patient_accounts', 'hospital_cash'); if not found then raise exception 'اختر المهمة'; end if;
    select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform case_file.remember(p_branch, me, 'assign', null, jsonb_build_object('duty', k, 'person', t));

  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty in ('patient_accounts', 'hospital_cash') and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform case_file.remember(p_branch, me, 'unassign', jsonb_build_object('duty', (select name from hospital.duties where code = a.duty), 'person', hospital.who(a.admin_id)), null);
  else raise exception 'إجراء غير معروف';
  end if;
  return case_file.setup_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on function case_file.day_case_price(uuid, integer, timestamptz) from public, anon, authenticated;
revoke all on function case_file.orders_of(case_file.accounts) from public, anon, authenticated;
-- grant-decision: case_file.day_case_price
-- grant-decision: case_file.orders_of
-- grant-decision: case_file.from_days
-- grant-decision: case_file.from_companion
-- grant-decision: case_file.from_orders
-- grant-decision: case_file.sync
-- grant-decision: case_file.one
-- grant-decision: public.case_file_act
-- grant-decision: case_file.head
-- grant-decision: case_file.setup_board
-- grant-decision: public.case_file_setup_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing else changed', (select outside from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and p.oid::regprocedure::text !~ '^(case_file\.(day_case_price|orders_of|from_days|from_companion|from_orders|sync|one|head|setup_board)|case_file_act|case_file_setup_act)\('
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_' and not (a.attrelid = 'case_file.branches'::regclass and a.attname in ('day_case', 'day_case_share'))
    union all select 'i' || indexdef from pg_indexes where schemaname = 'case_file' and indexname <> 'companions_one_open'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'inside functions closed to clients', not bool_or(has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p where p.pronamespace = 'case_file'::regnamespace;
insert into dry(step, ok, actual) select 'the switch did not move, and the day case starts as half the stay price', bool_and(day_case = 'share' and day_case_share = 50), count(*) filter (where case_on)::text || ' on' from case_file.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 2);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'cf-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'cf-' || n || left(u::text, 8) || '@invalid.test', case n when 2 then 'super_admin' else 'reception' end, true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp on conflict do nothing;
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', coalesce((select u from tp where n = p)::text, ''), true), set_config('request.jwt.claims', coalesce(jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, ''), true), set_config('ssmpd.ro', '', true); end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; me uuid := (select a from tp where n = 1); p uuid[]; bed int[]; v uuid[]; ward int; c int; t int[]; o uuid[]; acc uuid; acc2 uuid; r jsonb; m uuid; i int; x uuid; b int; q uuid;
begin
  -- two invented patients on two invented beds of an invented class: one for two days, one a day case. Added while nobody is signed in
  perform set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true), set_config('ssmpd.ro', '', true);
  select id into ward from inpatient.units where branch_id = z and code = 'emergency';
  for i in 1..2 loop
    insert into public.patients(full_name, phone, age, branch_id) values ('مريض تجربة الحساب ' || chr(1575 + i), '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, z) returning id into x; p[i] := x;
    insert into inpatient.beds(branch_id, unit_id, name, sort) values (z, ward, 'سرير تجربة الحساب ' || i, 990 + i) returning id into b; bed[i] := b;
    insert into inpatient.stays(branch_id, patient_id, kind, procedure_name, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by)
      values (z, x, case i when 1 then 'stay' else 'day_case' end, case i when 1 then '' else 'إجراء تجربة' end, now() - case i when 1 then interval '50 hours' else interval '1 hour' end, now() + interval '1 hour', 'د. تجربة', 'direct', 'insurance', true, true, me) returning id into q; v[i] := q;
    insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, q, b, now() - case i when 1 then interval '50 hours' else interval '1 hour' end, me);
  end loop;
  update case_file.branches set case_on = true where branch_id = z;
  insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (z, 'patient_accounts', me, me);
  insert into case_file.classes(branch_id, name) values (z, 'درجة تجربة الحساب') returning id into c;
  insert into case_file.prices(branch_id, class_id, kind, price, by_id, at) values (z, c, 'stay', 325, me, now() - interval '9 days'), (z, c, 'companion', 40, me, now() - interval '9 days'), (z, c, 'day_case', 90, me, now() - interval '9 days');
  insert into case_file.placed(branch_id, bed_id, class_id, by_id) values (z, bed[1], c, me), (z, bed[2], c, me);

  -- the day case, and its switch
  perform pg_temp.me(1); r := public.case_file(z); acc := (select f->>'id' from jsonb_array_elements(r->'files') f where f->>'stay_id' = v[1]::text)::uuid; acc2 := (select f->>'id' from jsonb_array_elements(r->'files') f where f->>'stay_id' = v[2]::text)::uuid;
  insert into dry(step, ok, actual) select 'a day case is half the stay price of its class', count(*) = 1 and bool_and(amount = 162.50), string_agg(detail || ' ' || amount, ',') from case_file.lines where account_id = acc2;
  perform pg_temp.me(2); r := public.case_file_setup_act(z, 'day_case', '{"day_case":"own"}');
  insert into dry(step, ok, actual) values ('one switch: a price of its own, and the log says so', (select (k->>'day_case_now')::numeric = 90 from jsonb_array_elements(r->'classes') k where k->>'id' = c::text) and r #>> '{log,0,what}' = 'day_case', r #>> '{log,0,after}');
  perform pg_temp.me(1); r := public.case_file_one(z, acc2); insert into dry(step, ok, actual) values ('a day case that has its amount keeps it', (r #>> '{sums,total}')::numeric = 162.50, r #>> '{sums,total}');

  -- the days, and two companions
  r := public.case_file_one(z, acc); i := (r #>> '{sums,days}')::int; insert into dry(step, ok, actual) values ('each counted day at the stay price', i >= 2 and (r #>> '{sums,total}')::numeric = i * 325, r->>'sums');
  r := public.case_file_act(z, 'companion', jsonb_build_object('account', acc, 'name', 'مرافق تجربة 1', 'from', to_char((now() - interval '60 hours') at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'), 'bearer', 'patient'));
  r := public.case_file_act(z, 'companion', jsonb_build_object('account', acc, 'name', 'مرافق تجربة 2', 'from', to_char((now() - interval '60 hours') at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'), 'bearer', 'patient'));
  insert into dry(step, ok, actual) select 'two companions on a day = two amounts', count(*) = 2 * i and sum(amount) = 80 * i and count(distinct ref) = 2 * i, count(*) || ' ' || sum(amount) from case_file.lines where account_id = acc and source = 'companion';
  begin perform public.case_file_act(z, 'companion_end', jsonb_build_object('account', acc, 'to', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'))); insert into dry(step, ok) values ('the one who leaves must be named', false);
  exception when raise_exception then insert into dry(step, ok, actual) values ('the one who leaves must be named', sqlerrm ~ 'اختر المرافق', sqlerrm); end;
  select id into m from case_file.companions where account_id = acc and name = 'مرافق تجربة 1';
  r := public.case_file_act(z, 'companion_end', jsonb_build_object('account', acc, 'companion', m, 'to', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI')));
  insert into dry(step, ok, actual) select 'he leaves and the other stays', count(*) filter (where to_at is null) = 1 and count(*) filter (where id = m and to_at is not null) = 1, null from case_file.companions where account_id = acc;

  -- tests and images: when they are carried out
  for i in 1..2 loop insert into lab_rad.tests(branch_id, kind, lab_unit, name, code) values (z, case i when 1 then 'lab' else 'xray' end, case i when 1 then 'chemistry' end, 'فحص تجربة الحساب ' || i, 'CFT' || i) returning id into b; t[i] := b;
    insert into lab_rad.orders(branch_id, patient_id, test_id, source, payer, is_test, created_by) values (z, p[1], b, 'inpatient', 'insurance', true, me) returning id into x; o[i] := x; end loop;
  r := public.case_file_one(z, acc); insert into dry(step, ok, actual) values ('ordered: listed as waiting, and not a line', jsonb_array_length(r->'orders_waiting') = 2 and not exists (select 1 from case_file.lines where account_id = acc and source in ('lab', 'radiology')), r->>'orders_waiting');
  insert into lab_rad.samples(branch_id, order_id, attempt, code, collected_by) values (z, o[1], 1, 'CFT-' || left(o[1]::text, 8), me); update lab_rad.orders set status = 'collected' where id = o[1];
  insert into lab_rad.exams(order_id, branch_id, doctor_id, started_by) values (o[2], z, me, me); update lab_rad.orders set status = 'started' where id = o[2];
  r := public.case_file_one(z, acc); insert into dry(step, ok, actual) select 'the sample is taken: a line. The exam is running: not yet', count(*) filter (where source = 'lab') = 1 and count(*) filter (where source = 'radiology') = 0 and jsonb_array_length(r->'orders_waiting') = 1, count(*)::text from case_file.lines where account_id = acc and source in ('lab', 'radiology');
  update lab_rad.exams set ended_by = me, ended_at = now() where order_id = o[2]; update lab_rad.orders set status = 'ended' where id = o[2]; perform public.case_file_one(z, acc), public.case_file_one(z, acc);
  insert into dry(step, ok, actual) select 'the exam ended: a line, once', count(*) = 2 and count(distinct ref) = 2, count(*)::text from case_file.lines where account_id = acc and source in ('lab', 'radiology');
  update lab_rad.samples set rejected_by = me, rejected_at = now(), reject_reason = 'label', redo = true where order_id = o[1]; update lab_rad.orders set status = 'rejected' where id = o[1]; r := public.case_file_one(z, acc);
  insert into dry(step, ok, actual) select 'the sample is refused: an opposite line, and it waits again', count(*) filter (where reverses is not null) = 1 and count(*) filter (where reversed) = 1 and jsonb_array_length(r->'orders_waiting') = 1, max(reason) from case_file.lines where account_id = acc and source = 'lab';
  insert into dry(step, ok, actual) select 'the total is the sum of the lines', (r #>> '{sums,total}')::numeric = sum(amount), r #>> '{sums,total}' from case_file.lines where account_id = acc and state = 'on';
end $$;
insert into dry(step, ok, actual) select 'the lines that were there before did not change', (select lines from was) = md5(coalesce(string_agg(l.id || coalesce(l.ref, '') || l.name || l.qty, '|' order by l.id), '')), count(*)::text from (select l.* from case_file.lines l where l.created_at < now()) l;
-- the way back
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('case_file.orders_of(case_file.accounts)') is null then raise exception 'هذا الملف غير مطبَّق'; end if;
  if exists (select 1 from case_file.companions where to_at is null group by account_id having count(*) > 1) then raise exception 'يوجد حساب عليه أكثر من مرافق الآن: سجّل خروجهم أولًا'; end if;
end $$;
-- >>> pins >>>
do $$ declare r record; begin
  for r in select * from (values
    ('case_file.from_days(case_file.accounts)', '701b0e39fa9c4f8367b7644e7ed84fb6'),
    ('case_file.from_companion(case_file.accounts)', '518b79c52f7b293da3faf79a90fdfdd0'),
    ('case_file.from_orders(case_file.accounts, text)', 'c37001de539e86678dfc80009ef07cf3'),
    ('case_file.sync(uuid)', '46f045fb92f431b8e3c0adb415ed0646'),
    ('case_file.one(case_file.accounts)', '5d40e80e624b99d12cbbadd6d7bcb53f'),
    ('public.case_file_act(uuid, text, jsonb)', 'dcc4ab88de224c146cb8e3671a598c10'),
    ('case_file.head(uuid)', '58780062fd0f9d2b8160fe461853df0b'),
    ('case_file.setup_board(uuid)', 'e445a9fa416f2ea7465cc647e6122f7e'),
    ('public.case_file_setup_act(uuid, text, jsonb)', '0d2ae904015bfc0f18cdff38c08ae36f')
  ) x(f, h) loop
    if to_regprocedure(r.f) is null or (select md5(prosrc) from pg_proc where oid = to_regprocedure(r.f)) <> r.h then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع — لم يُرجَع عن أي شيء', r.f; end if;
  end loop;
end $$;
-- <<< pins <<<

create or replace function case_file.from_days(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select 'day_case', 'stay', 'حالة نهارية', y.procedure_name, 1::numeric, case_file.price_at(c.id, 'day_case', y.started_at), y.started_at, null::uuid, 'coverage', c.id
    from inpatient.stays y cross join lateral (select case_file.class_at(y.id, y.started_at) id) c where y.id = a.stay_id and y.kind = 'day_case'
  union all
  select d.day::text, 'stay', 'يوم إقامة', '', 1, case_file.price_at(c.id, 'stay', d.at), d.at, null, 'coverage', c.id
    from inpatient.stays y cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d cross join lateral (select case_file.class_at(y.id, d.at) id) c
   where y.id = a.stay_id and y.kind = 'stay' and d.counted $$;
create or replace function case_file.from_companion(a case_file.accounts) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select distinct on (d.day) d.day::text, 'companion', 'مرافق', 'الإقامة والوجبات الأساسية', 1::numeric, case_file.price_at(c.id, 'companion', greatest(d.at, m.from_at)), greatest(d.at, m.from_at), m.by_id, m.bearer, c.id
    from case_file.companions m join inpatient.stays y on y.id = a.stay_id cross join lateral case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d
    cross join lateral (select case_file.class_at(y.id, greatest(d.at, m.from_at)) id) c
   where m.account_id = a.id and d.counted and m.from_at < case_file.day_starts(a.branch_id, d.day + 1) and coalesce(m.to_at, 'infinity') > d.at and m.from_at <= now() order by d.day, m.from_at $$;
create or replace function case_file.from_orders(a case_file.accounts, p_kind text) returns setof case_file.src language sql stable security definer set search_path = pg_catalog, public as $$
  select o.id::text, p_kind, t.name, o.doctor, 1::numeric, null::numeric, o.created_at, o.created_by, 'coverage', null::integer
    from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join inpatient.stays y on y.id = a.stay_id
   where o.branch_id = a.branch_id and o.patient_id = a.patient_id and o.source <> 'clinics' and o.status <> 'closed' and (t.kind = 'lab') = (p_kind = 'lab')
     and o.created_at >= y.started_at and (y.ended_at is null or o.created_at <= y.ended_at) $$;
create or replace function case_file.sync(p_account uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare a case_file.accounts; s text; l record; op record;
begin
  select * into strict a from case_file.accounts where id = p_account for update;
  foreach s in array array['day', 'companion', 'kitchen', 'supplies', 'lab', 'radiology'] loop
    for l in select x.id from case_file.lines x where x.account_id = a.id and x.source = s and x.reverses is null and not x.reversed and not exists (select 1 from case_file.from_source(a, s) d where d.ref = x.ref) order by x.id loop
      perform case_file.withdraw(a, l.id, null, case s when 'day' then 'تغيّر حساب الأيام' when 'companion' then 'تغيّرت مدة المرافق أو حساب الأيام' else 'أُلغي من مصدره' end);
    end loop;
    insert into case_file.lines(branch_id, account_id, source, ref, grp, name, detail, qty, unit_price, amount, class_id, bearer, at, by_id)
      select a.branch_id, a.id, s, d.ref, d.grp, d.name, d.detail, d.qty, d.unit_price, round(d.qty * d.unit_price, 2), d.class_id, d.bearer, d.at, d.by_id from case_file.from_source(a, s) d order by d.at, d.ref
      on conflict (account_id, source, ref) where reverses is null and not reversed and ref is not null do nothing;
    -- a price that came later: only a line that has none, and that accounts did not price by a correction
    for l in update case_file.lines x set unit_price = d.unit_price, amount = round(x.qty * d.unit_price, 2), class_id = coalesce(x.class_id, d.class_id) from case_file.from_source(a, s) d
      where x.account_id = a.id and x.source = s and x.ref = d.ref and x.reverses is null and not x.reversed and x.amount is null and d.unit_price is not null
        and not exists (select 1 from case_file.lines k where k.corrects = x.id and k.state <> 'refused') returning x.name, x.amount loop
      perform case_file.log(a, null, 'priced', null, jsonb_build_object('name', l.name, 'amount', l.amount));
    end loop;
  end loop;
  -- the closed operations of the stay: each ready row once, through the one door
  for op in select x.* from case_file.from_operations(a) with ordinality x(ref, grp, name, detail, qty, unit_price, at, by_id, bearer, class_id, n)
      where not exists (select 1 from case_file.lines k where k.account_id = a.id and k.source = 'operation' and k.ref = x.ref and k.reverses is null and not k.reversed) order by x.n loop
    perform case_file.operation_line(a.stay_id, op.ref, op.name, op.grp, op.qty, null, op.at, op.by_id);
  end loop;
end $$;
create or replace function case_file.one(a case_file.accounts) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select l.*, q.payer, q.patient from case_file.lines l left join case_file.parts(a) q on q.id = l.id where l.account_id = a.id)
  select case_file.file_row(a) || jsonb_build_object('doctor', y.doctor, 'source', y.source, 'source_name', y.source_name, 'procedure', y.procedure_name,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object('grp', g.grp, 'total', g.t, 'payer', g.e, 'patient', g.p, 'unsplit', g.u, 'n', g.n)), '[]') from (select grp, sum(amount) filter (where state = 'on') t, coalesce(sum(payer), 0) e, coalesce(sum(patient), 0) p, bool_or(state = 'on' and amount is not null and payer is null) u, count(*) n from x group by grp) g),
    'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'grp', x.grp, 'source', x.source, 'ref', case when x.source = 'companion' or (x.source = 'day' and x.ref <> 'day_case') then x.ref end, 'name', x.name, 'detail', x.detail, 'qty', x.qty, 'unit_price', x.unit_price, 'amount', x.amount, 'payer', x.payer, 'patient', x.patient,
        'class', (select name from case_file.classes where id = x.class_id), 'bearer', x.bearer, 'state', x.state, 'reversed', x.reversed, 'reverses', x.reverses, 'corrects', x.corrects, 'at', x.at, 'by', hospital.who(x.by_id), 'mine', x.by_id = public.my_admin_id(), 'reason', x.reason,
        'decided_by', hospital.who(x.decided_by), 'decided_at', x.decided_at, 'decide_note', x.decide_note) order by x.at, x.id), '[]') from x),
    'day_list', case when y.kind = 'stay' then (select jsonb_agg(jsonb_build_object('day', d.day, 'counted', d.counted, 'why', d.why) order by d.day) from case_file.days(a.branch_id, y.started_at, coalesce(y.ended_at, now()), y.ended_at is not null) d) else '[]' end,
    'companions', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'bearer', m.bearer, 'from', m.from_at, 'to', m.to_at, 'by', hospital.who(m.by_id)) order by m.from_at), '[]') from case_file.companions m where m.account_id = a.id),
    'payments', (select coalesce(jsonb_agg(case_file.pay_row(z) order by z.asked_at desc), '[]') from case_file.payments z where z.account_id = a.id),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('day', r.day, 'action', r.action, 'told', r.told, 'told_at', r.told_at, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.at) order by r.id desc), '[]') from case_file.reviews r where r.account_id = a.id),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', u.at, 'by', hospital.who(u.actor_id), 'action', u.action, 'before', u.before, 'after', u.after, 'reason', u.reason) order by u.id desc), '[]') from (select * from case_file.audit where account_id = a.id order by id desc limit 100) u))
    from inpatient.stays y where y.id = a.stay_id $$;
create or replace function public.case_file_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a case_file.accounts; y inpatient.stays; l case_file.lines; m case_file.companions; z case_file.payments; t text; v numeric; q numeric; f timestamptz; b jsonb; was jsonb;
begin
  me := case_file.access(p_branch, case when p_action in ('receive', 'void') then array['hospital_cash'] else array['patient_accounts'] end);
  select * into a from case_file.accounts where id::text = p->>'account' and branch_id = p_branch for update;
  if not found then raise exception 'الملف غير موجود'; end if;
  select * into y from inpatient.stays where id = a.stay_id;
  if p_action <> 'receive' and p_action <> 'void' then perform case_file.sync(a.id); end if;

  if p_action = 'terms' then                                                 -- the payer's percentage, and what it approved: an amount, days, or both
    if y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد جهة لها موافقة'; end if;
    if coalesce(btrim(p->>'share'), '') <> '' then v := round(hospital.num(p->>'share', 0, 100, 'اكتب نسبة الجهة من 0 إلى 100'), 2); end if;
    if coalesce(btrim(p->>'amount'), '') <> '' then q := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب مبلغ الموافقة بالأرقام'), 2); end if;
    if coalesce(btrim(p->>'days'), '') <> '' and p->>'days' !~ '^[1-9]\d{0,2}$' then raise exception 'اكتب عدد الأيام من 1 إلى 999'; end if;
    was := jsonb_build_object('share', a.payer_share, 'amount', a.limit_amount, 'days', a.limit_days); b := jsonb_build_object('share', v, 'amount', q, 'days', nullif(p->>'days', '')::int);
    if b = was then raise exception 'لم يتغيّر شيء'; end if;
    if was <> '{"share":null,"amount":null,"days":null}' then t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التغيير'); else t := left(btrim(coalesce(p->>'reason', '')), 500); end if;
    update case_file.accounts set payer_share = v, limit_amount = q, limit_days = nullif(p->>'days', '')::int where id = a.id returning * into a;
    perform case_file.log(a, me, 'terms', was, b, t);

  elsif p_action = 'companion' then
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق'); perform hospital.pick(p->>'bearer', array['patient', 'payer'], 'اختر على حساب من');
    if y.payer = 'cash' and p->>'bearer' = 'payer' then raise exception 'المريض نقدي: المرافق على المريض'; end if;
    if y.ended_at is not null then raise exception 'خرج المريض'; end if;
    if exists (select 1 from case_file.companions where account_id = a.id and to_at is null) then raise exception 'يوجد مرافق على الحساب الآن'; end if;
    f := inpatient.at(p->>'from'); if f > now() + interval '10 minutes' then raise exception 'وقت البداية لم يأت بعد'; end if; f := least(greatest(f, y.started_at), now());
    if exists (select 1 from case_file.companions where account_id = a.id and to_at > f) then raise exception 'يوجد مرافق آخر في هذا الوقت'; end if;
    insert into case_file.companions(branch_id, account_id, name, bearer, from_at, by_id) values (p_branch, a.id, t, p->>'bearer', f, me);
    perform case_file.log(a, me, 'companion', null, jsonb_build_object('name', t, 'from', f, 'bearer', p->>'bearer')); perform case_file.sync(a.id);
  elsif p_action = 'companion_end' then
    select * into m from case_file.companions where account_id = a.id and to_at is null for update; if not found then raise exception 'لا يوجد مرافق الآن'; end if;
    f := inpatient.at(p->>'to'); if f < m.from_at - interval '1 minute' or f > now() + interval '10 minutes' then raise exception 'وقت الخروج يكون بعد البداية وليس في المستقبل'; end if; f := greatest(least(f, now()), m.from_at);
    update case_file.companions set to_at = f, ended_by = me where id = m.id;
    perform case_file.log(a, me, 'companion_end', null, jsonb_build_object('name', m.name, 'to', f)); perform case_file.sync(a.id);

  elsif p_action = 'manual' then                                             -- it waits: another person of the same duty approves it
    t := hospital.need(p->>'name', 2, 200, 'اكتب اسم الخدمة أو الصنف'); perform hospital.pick(p->>'grp', array['stay', 'medical', 'supplies', 'drugs', 'lab', 'radiology', 'theatre', 'doctors', 'companion', 'room', 'other'], 'اختر المجموعة');
    q := hospital.num(p->>'qty', 0.001, 9999, 'اكتب العدد'); v := round(hospital.num(p->>'price', 0, 9999999, 'اكتب السعر. خدمة بلا سعر لا تُسجَّل'), 2);
    perform hospital.pick(p->>'bearer', case when y.payer = 'cash' then array['coverage', 'patient'] else array['coverage', 'patient', 'payer'] end, 'اختر من يتحمله'); perform hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإضافة');
    insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, bearer, state, at, by_id, reason) values (p_branch, a.id, 'manual', p->>'grp', t, q, v, round(q * v, 2), p->>'bearer', 'waiting', now(), me, btrim(p->>'reason')) returning * into l;
    perform case_file.log(a, me, 'manual', null, jsonb_build_object('name', t, 'amount', l.amount), l.reason);
  elsif p_action in ('correct', 'bearer') then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found then raise exception 'البند غير موجود'; end if;
    if l.reversed or l.reverses is not null or l.corrects is not null or l.state <> 'on' then raise exception 'هذا البند لا يُعدَّل'; end if;
    t := hospital.need(p->>'reason', 3, 500, 'اكتب السبب');
    if p_action = 'bearer' then
      if y.payer = 'cash' then raise exception 'المريض نقدي: كل البنود عليه'; end if;
      perform hospital.pick(p->>'bearer', array['coverage', 'patient', 'payer'], 'اختر من يتحمله'); if l.bearer = p->>'bearer' then raise exception 'لم يتغيّر شيء'; end if;
      update case_file.lines set bearer = p->>'bearer' where id = l.id or corrects = l.id;
      perform case_file.log(a, me, 'bearer', jsonb_build_object('name', l.name, 'bearer', l.bearer), jsonb_build_object('name', l.name, 'bearer', p->>'bearer'), t);
    else                                                                     -- the right amount is typed; the new line is the difference
      v := round(hospital.num(p->>'amount', 0, 99999999, 'اكتب المبلغ الصحيح'), 2);
      if exists (select 1 from case_file.lines where corrects = l.id and state = 'waiting') then raise exception 'يوجد تصحيح ينتظر الاعتماد'; end if;
      select coalesce(l.amount, 0) + coalesce(sum(amount), 0) into q from case_file.lines where corrects = l.id and state = 'on';
      if v = q and (l.amount is not null or exists (select 1 from case_file.lines where corrects = l.id and state = 'on')) then raise exception 'لم يتغيّر شيء'; end if;
      insert into case_file.lines(branch_id, account_id, source, grp, name, qty, unit_price, amount, class_id, bearer, state, corrects, at, by_id, reason) values (p_branch, a.id, 'manual', l.grp, 'تصحيح: ' || left(l.name, 180), 1, v - q, v - q, l.class_id, l.bearer, 'waiting', l.id, now(), me, t);
      perform case_file.log(a, me, 'correct', jsonb_build_object('name', l.name, 'amount', case when l.amount is null and q = 0 then null else q end), jsonb_build_object('name', l.name, 'amount', v), t);
    end if;
  elsif p_action = 'decide' then
    select * into l from case_file.lines where id::text = p->>'line' and account_id = a.id for update;
    if not found or l.state <> 'waiting' then raise exception 'البند لا ينتظر الاعتماد'; end if;
    if l.by_id = me then raise exception 'يعتمد البند شخص آخر غير من سجّله' using errcode = '42501'; end if;
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الاعتماد أو الرفض'; end if;
    if (p->>'ok')::boolean then t := left(btrim(coalesce(p->>'note', '')), 500); else t := hospital.need(p->>'note', 3, 500, 'اكتب سبب الرفض'); end if;
    update case_file.lines set state = case when (p->>'ok')::boolean then 'on' else 'refused' end, decided_by = me, decided_at = now(), decide_note = t where id = l.id;
    perform case_file.log(a, me, case when (p->>'ok')::boolean then 'approved' else 'refused' end, null, jsonb_build_object('name', l.name, 'amount', l.amount), t);

  elsif p_action = 'ask' then                                                -- payments: a record only, nothing is posted anywhere
    v := round(hospital.num(p->>'amount', 0.01, 99999999, 'اكتب المبلغ المطلوب'), 2); perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ');
    if exists (select 1 from case_file.payments where account_id = a.id and state = 'waiting') then raise exception 'يوجد طلب دفعة ينتظر الخزنة'; end if;
    insert into case_file.payments(branch_id, account_id, amount, told, note, asked_by) values (p_branch, a.id, v, p->>'told', left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'ask', null, jsonb_build_object('amount', v, 'told', p->>'told'), p->>'note');
  elsif p_action in ('ask_cancel', 'receive', 'void') then
    select * into z from case_file.payments where id::text = p->>'payment' and account_id = a.id for update; if not found then raise exception 'الدفعة غير موجودة'; end if;
    if z.state <> (case p_action when 'void' then 'paid' else 'waiting' end) then raise exception '%', case when z.state = 'paid' then 'سُجِّل إيصال هذه الدفعة من قبل' when z.state = 'cancelled' then 'الدفعة ملغاة' else 'الدفعة لم تُحصَّل بعد' end; end if;
    if p_action = 'receive' then
      v := round(hospital.num(p->>'received', 0.01, 99999999, 'اكتب المبلغ المستلم'), 2); perform hospital.pick(p->>'method', array['cash', 'card', 'transfer'], 'اختر طريقة الدفع'); t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments where branch_id = p_branch and receipt_no = t and state = 'paid') then raise exception 'رقم الإيصال مسجل من قبل'; end if;
      update case_file.payments set state = 'paid', received = v, method = p->>'method', receipt_no = t, received_by = me, received_at = now() where id = z.id;
      perform case_file.log(a, me, 'receive', null, jsonb_build_object('amount', v, 'receipt', t, 'method', p->>'method'));
    else
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled', cancelled_by = me, cancelled_at = now(), cancel_reason = t where id = z.id;
      perform case_file.log(a, me, p_action, jsonb_build_object('amount', coalesce(z.received, z.amount), 'receipt', z.receipt_no), null, t);
    end if;

  elsif p_action = 'review' then
    perform hospital.pick(p->>'action', array['ok', 'extend', 'payment', 'doctor'], 'اختر الإجراء');
    if p->>'action' = 'extend' and y.payer = 'cash' then raise exception 'المريض نقدي: لا توجد موافقة تُمدَّد'; end if;
    if coalesce(p->>'told', '') <> '' then
      perform hospital.pick(p->>'told', array['patient', 'companion', 'entity'], 'اختر من أُبلغ'); if coalesce(p->>'told_at', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب وقت الإبلاغ مثل 09:15'; end if;
      f := inpatient.at(hospital.day(now()) || 'T' || (p->>'told_at')); if f > now() + interval '10 minutes' then raise exception 'وقت الإبلاغ لم يأت بعد'; end if;
    elsif p->>'action' in ('extend', 'payment') then raise exception 'اختر من أُبلغ'; end if;
    insert into case_file.reviews(branch_id, account_id, day, action, told, told_at, note, by_id) values (p_branch, a.id, hospital.day(now()), p->>'action', nullif(p->>'told', ''), f, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform case_file.log(a, me, 'review', null, jsonb_build_object('action', p->>'action', 'told', nullif(p->>'told', '')), p->>'note');
  else raise exception 'إجراء غير معروف';
  end if;
  b := case_file.board(p_branch);
  if (b #>> '{can,accounts}')::boolean then select * into a from case_file.accounts where id = a.id; b := b || jsonb_build_object('file', case_file.one(a)); end if;
  return b;
end $$;
create or replace function case_file.head(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'today', hospital.day(now()), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', i.color), 'setup_mode', b.setup_mode,
    'me', jsonb_build_object('id', public.my_admin_id(), 'name', hospital.who(public.my_admin_id())),
    'can', jsonb_build_object('accounts', hospital.has_duty(p_branch, array['patient_accounts']), 'cash', hospital.has_duty(p_branch, array['hospital_cash']), 'setup', public.has_role('super_admin')),
    'rules', jsonb_build_object('day_start', to_char(b.day_start, 'HH24:MI'), 'leave_hours', b.leave_hours, 'short_stay', b.short_stay, 'before_start', b.before_start, 'alert_percent', b.alert_percent))
    from case_file.branches b join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id where b.branch_id = p_branch $$;
create or replace function case_file.setup_board(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case_file.head(p_branch) || jsonb_build_object(
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'active', c.active, 'stay', case_file.price_now(c.id, 'stay'), 'companion', case_file.price_now(c.id, 'companion'), 'day_case', case_file.price_now(c.id, 'day_case')) order by c.id), '[]')
      from case_file.classes c where c.branch_id = p_branch),
    'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'class_id', (select class_id from case_file.placed where unit_id = u.id),
        'beds', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'class_id', (select class_id from case_file.placed where bed_id = d.id)) order by d.sort, d.id), '[]') from inpatient.beds d where d.unit_id = u.id)) order by u.sort, u.id), '[]')
      from inpatient.units u where u.branch_id = p_branch and u.counted),
    'duties', (select jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'people', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'admin_id', a.admin_id, 'name', hospital.who(a.admin_id)) order by a.id), '[]')
        from hospital.assignments a where a.branch_id = p_branch and a.duty = d.code and a.ended_at is null)) order by d.sort) from hospital.duties d where d.code in ('patient_accounts', 'hospital_cash')),
    'people', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name), '[]') from public.admins m where m.active and m.role <> 'ai_assistant'
        and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch))),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('at', x.at, 'by', hospital.who(x.by_id), 'what', x.what, 'before', x.before, 'after', x.after) order by x.id desc), '[]') from (select * from case_file.setting_history where branch_id = p_branch order by id desc limit 60) x)) $$;
create or replace function public.case_file_setup_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := case_file.setup_access(p_branch); s case_file.branches; c case_file.classes; a hospital.assignments; t text; k text; v numeric; was jsonb; now_ jsonb; v_unit integer; v_bed integer; n integer;
begin
  select * into s from case_file.branches where branch_id = p_branch for update;
  if p_action = 'rules' then
    if coalesce(p->>'day_start', '') !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'اكتب بداية اليوم مثل 12:00'; end if;
    perform hospital.num(p->>'leave_hours', 0, 72, 'اكتب عدد الساعات من 0 إلى 72'); perform hospital.num(p->>'alert_percent', 1, 100, 'اكتب نسبة التنبيه من 1 إلى 100');
    if p->>'leave_hours' !~ '^\d+$' or p->>'alert_percent' !~ '^\d+$' then raise exception 'اكتب أرقامًا صحيحة'; end if;
    perform hospital.pick(p->>'short_stay', array['one', 'none'], 'اختر حساب الإقامة القصيرة'); perform hospital.pick(p->>'before_start', array['join', 'own'], 'اختر حساب ما قبل بداية اليوم');
    was := case_file.head(p_branch)->'rules';
    update case_file.branches set day_start = (p->>'day_start')::time, leave_hours = (p->>'leave_hours')::int, short_stay = p->>'short_stay', before_start = p->>'before_start', alert_percent = (p->>'alert_percent')::int, updated_by = me, updated_at = now() where branch_id = p_branch;
    now_ := case_file.head(p_branch)->'rules'; if now_ is distinct from was then perform case_file.remember(p_branch, me, 'rules', was, now_); end if;

  elsif p_action = 'class' then                                              -- a class and its three prices. An empty price = none
    t := hospital.need(p->>'name', 2, 60, 'اكتب اسم الدرجة');
    if exists (select 1 from case_file.classes where branch_id = p_branch and name = t and id::text is distinct from nullif(p->>'id', '')) then raise exception 'توجد درجة بنفس الاسم'; end if;
    if coalesce(p->>'id', '') = '' then insert into case_file.classes(branch_id, name) values (p_branch, t) returning * into c;
    else
      select * into c from case_file.classes where id::text = p->>'id' and branch_id = p_branch for update; if not found then raise exception 'الدرجة غير موجودة'; end if;
      if jsonb_typeof(p->'active') is distinct from 'boolean' then raise exception 'اختر حالة الدرجة'; end if;
      if not (p->>'active')::boolean and exists (select 1 from case_file.placed where class_id = c.id) then raise exception 'الدرجة مستخدمة في وحدة أو سرير. غيّرها هناك أولًا'; end if;
      was := jsonb_build_object('name', c.name, 'active', c.active);
      update case_file.classes set name = t, active = (p->>'active')::boolean where id = c.id returning * into c;
    end if;
    now_ := jsonb_build_object('name', c.name, 'active', c.active);
    foreach k in array array['stay', 'companion', 'day_case'] loop
      v := case when coalesce(btrim(p->>k), '') = '' then null else round(hospital.num(p->>k, 0, 9999999, 'اكتب السعر بالأرقام'), 2) end;
      if was is not null then was := was || jsonb_build_object(k, case_file.price_now(c.id, k)); end if; now_ := now_ || jsonb_build_object(k, v);
      if v is distinct from case_file.price_now(c.id, k) then insert into case_file.prices(branch_id, class_id, kind, price, by_id) values (p_branch, c.id, k, v, me); end if;
    end loop;
    if now_ is distinct from was then perform case_file.remember(p_branch, me, 'class', was, now_); end if;

  elsif p_action = 'place' then                                              -- the class of a unit, or of one bed. Empty = none (a bed goes back to its unit's class)
    if coalesce(p->>'bed_id', '') <> '' then select id into v_bed from inpatient.beds where id::text = p->>'bed_id' and branch_id = p_branch;
    else select id into v_unit from inpatient.units where id::text = p->>'unit_id' and branch_id = p_branch; end if;
    if v_bed is null and v_unit is null then raise exception 'اختر الوحدة أو السرير'; end if;
    if coalesce(p->>'class_id', '') <> '' then select * into c from case_file.classes where id::text = p->>'class_id' and branch_id = p_branch and active; if not found then raise exception 'اختر الدرجة'; end if; end if;
    select x.class_id into n from case_file.placed x where x.bed_id = v_bed or x.unit_id = v_unit;
    if n is distinct from c.id then
      delete from case_file.placed where bed_id = v_bed or unit_id = v_unit;
      if c.id is not null then insert into case_file.placed(branch_id, unit_id, bed_id, class_id, by_id) values (p_branch, v_unit, v_bed, c.id, me); end if;
      t := coalesce((select u.name || ' · ' || d.name from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.id = v_bed), (select name from inpatient.units where id = v_unit));
      perform case_file.remember(p_branch, me, 'place', jsonb_build_object('place', t, 'class', (select name from case_file.classes where id = n)), jsonb_build_object('place', t, 'class', c.name));
    end if;

  elsif p_action = 'assign' then
    select name into k from hospital.duties where code = p->>'duty' and code in ('patient_accounts', 'hospital_cash'); if not found then raise exception 'اختر المهمة'; end if;
    select m.name into t from public.admins m where m.id::text = p->>'admin_id' and m.active and m.role <> 'ai_assistant' and (m.role = 'super_admin' or exists (select 1 from public.admin_branches y where y.admin_id = m.id and y.branch_id = p_branch));
    if not found then raise exception 'اختر شخصًا يعمل في هذا الفرع'; end if;
    if exists (select 1 from hospital.assignments where branch_id = p_branch and duty = p->>'duty' and admin_id::text = p->>'admin_id' and ended_at is null) then raise exception 'المهمة مسجلة لهذا الشخص'; end if;
    insert into hospital.assignments(branch_id, duty, admin_id, given_by) values (p_branch, p->>'duty', (p->>'admin_id')::uuid, me);
    perform case_file.remember(p_branch, me, 'assign', null, jsonb_build_object('duty', k, 'person', t));

  elsif p_action = 'unassign' then
    update hospital.assignments set ended_at = now(), ended_by = me where id::text = p->>'id' and branch_id = p_branch and duty in ('patient_accounts', 'hospital_cash') and ended_at is null returning * into a;
    if not found then raise exception 'المهمة انتهت من قبل'; end if;
    perform case_file.remember(p_branch, me, 'unassign', jsonb_build_object('duty', (select name from hospital.duties where code = a.duty), 'person', hospital.who(a.admin_id)), null);
  else raise exception 'إجراء غير معروف';
  end if;
  return case_file.setup_board(p_branch);
end $$;
drop function case_file.orders_of(case_file.accounts), case_file.day_case_price(uuid, integer, timestamptz);
drop index case_file.companions_one_open;
create unique index companions_one_open on case_file.companions(account_id) where to_at is null;
alter table case_file.branches drop column day_case, drop column day_case_share;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select 'after the way back everything is as before', (select everything from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema') and n.nspname !~ '^pg_'
    union all select 'i' || indexdef from pg_indexes where schemaname = 'case_file'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t where not t.tgisinternal
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;

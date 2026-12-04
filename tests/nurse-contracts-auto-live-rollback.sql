-- Live dry-run for 20261205250000_nurse_contracts_auto.sql (owner 2026-12-04: «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»).
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. Migration body verbatim between the markers, then the rollback body.
-- Real accounts: the first active primary super admin (acts in «المستخدمين والصلاحيات»), general_manager Shorouk (reviewer),
-- financial_manager Mahmoud (reads the list). Real people: two active employees with a linked login and no nursing / finance role
-- (they become nurses inside this transaction only).
-- Expected: template = the 20 live scopes incl. NUR-F61284 + the 49 ER nursing scopes; role → nursing files the whole template as PENDING
-- requests (maker = the super admin); the real hr_command('person') save of a new nurse files it once and a second save files nothing;
-- repeating files nothing; extra role 'head_nursing' files 20 (owner: head nursing like the nurses); run_all over the real nurses
-- files exactly what they miss (0 for the 6 nurses today; a live head_nursing account gets its 20); GM cannot edit the list, FM can read it; GM approves the new ones → active, NUR-F61284 resolves one contract;
-- after the rollback body a role change files nothing.
begin;
select set_config('nc_live.in_txn', 'yes', true);
create temp table nc_res(n serial, step text, ok boolean, detail text);
create temp table nc_ctx(k text primary key, v text);
grant select, insert on nc_res, nc_ctx to authenticated; grant usage on sequence nc_res_n_seq to authenticated;
create function pg_temp.nc_as(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true); end $f$;
create function pg_temp.nc_clear() returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); end $f$;

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regclass('clinic_people.people') is null
     or to_regclass('public.admin_extra_roles') is null or to_regclass('clinic_finance.audit') is null then
    raise exception 'جداول العقود / الموظفين / الأدوار مش موجودة';
  end if;
  if to_regclass('clinic_finance.nurse_contract_template') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.nurse_contract_template(
  scope text primary key check (length(btrim(scope)) between 1 and 200),
  rate numeric not null check (rate >= 0 and rate <= 100),
  basis text not null, base_scope text not null, deduction text not null, refund_policy text not null,
  fee_kind text not null default 'percent' check (fee_kind = 'percent'),
  valid_to date not null,
  reference text not null check (length(btrim(reference)) >= 3),
  active boolean not null default true,
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
alter table clinic_finance.nurse_contract_template enable row level security;
revoke all on clinic_finance.nurse_contract_template from public, anon, authenticated;

insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference)
select distinct on (c.service_scope) c.service_scope, c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind, c.valid_to, c.reference
  from clinic_finance.doctor_contracts c
 where c.status = 'active' and c.fee_kind = 'percent' and c.reference = 'تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20'
 order by c.service_scope, (c.doctor_key = 'EMP-000001') desc, c.created_at;

insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference)
select v.scope, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.fee_kind, t.valid_to, 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04'
  from (values ('0000167'), ('0000168'), ('0000169'), ('0000170'), ('0000171'), ('0000172'), ('0000173'), ('0000174'), ('0000175'), ('0000177'), ('0000186'), ('0000199'), ('0000200'), ('0000207'), ('0000208'), ('0000210'), ('0000211'), ('0000212'), ('0000213'), ('0000216'), ('0000217'), ('0000218'), ('0000219'), ('0000220'), ('0000221'), ('0000222'), ('0000223'), ('0000224'), ('0000225'), ('0000226'), ('0000227'), ('0000228'), ('0000231'), ('0000232'), ('0000234'), ('0000235'), ('0000236'), ('0000237'), ('0000239'), ('0000240'), ('0000243'), ('0000244'), ('0000245'), ('0000246'), ('0000247'), ('0000248'), ('0000249'), ('0000250'), ('0000251')) v(scope)
  join clinic_finance.nurse_contract_template t on t.scope = '0000180'
on conflict (scope) do nothing;

create function clinic_finance.is_nurse_person(p_person uuid) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_people.people p join public.admins a on a.id = p.admin_id
                  where p.id = p_person and a.active and p.status in ('active', 'on_leave') and p.kind <> 'unclassified'
                    and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('nursing', 'head_nursing'))))
$$;

create function clinic_finance.ensure_nurse_contracts(p_person uuid, p_maker uuid default null) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p clinic_people.people%rowtype; t record; maker uuid; today date := (now() at time zone 'Africa/Cairo')::date; n integer := 0;
  filed text[] := '{}'; pl jsonb;
begin
  if not clinic_finance.is_nurse_person(p_person) then return 0; end if;
  perform pg_advisory_xact_lock(hashtext('nurse_contracts_auto:' || p_person::text));   -- two saves at once file a scope once
  select * into p from clinic_people.people where id = p_person;
  maker := coalesce(p_maker, public.my_admin_id(), p.created_by,
    (select a.id from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1));
  if maker is null then return 0; end if;
  for t in select * from clinic_finance.nurse_contract_template where active and valid_to >= today order by scope loop
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope
                           and (c.status in ('active', 'pending') and c.valid_to >= today or c.status = 'rejected' or c.ended_at is not null));
    pl := jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', t.scope, 'from', today, 'to', t.valid_to,
      'fee_kind', t.fee_kind, 'rate', t.rate, 'basis', t.basis, 'base_scope', t.base_scope, 'deduction', t.deduction,
      'refund_policy', t.refund_policy, 'reference', t.reference,
      'note', 'تلقائي لممرض/ة جديد — قرار المالك 2026-12-04 «واي ممرض جديد يتعمل له نفس التفاصيل دي اوتوماتيك»');
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, status, fee_kind)
    values (p.code, p.full_name, t.scope, today, t.valid_to, t.rate, t.basis, t.base_scope, t.deduction, t.refund_policy, t.reference,
      pl, maker, gen_random_uuid(), 'pending', t.fee_kind);
    n := n + 1; filed := filed || t.scope;
  end loop;
  if n > 0 then
    insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (maker, 'nurse_contracts_auto', p.id, jsonb_build_object('person', p.code, 'scopes', to_jsonb(filed), 'count', n));
  end if;
  return n;
end $$;
revoke all on function clinic_finance.is_nurse_person(uuid), clinic_finance.ensure_nurse_contracts(uuid, uuid) from public, anon, authenticated;

create function clinic_finance.nurse_contracts_people_trg() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  begin perform clinic_finance.ensure_nurse_contracts(new.id);
  exception when others then raise warning 'nurse_contracts_auto (person %): %', new.code, sqlerrm; end;
  return null;
end $$;
create function clinic_finance.nurse_contracts_admin_trg() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
declare pid uuid;
begin
  if tg_table_name = 'admins' then select id into pid from clinic_people.people where admin_id = new.id;
  else select id into pid from clinic_people.people where admin_id = new.admin_id; end if;
  if pid is not null then
    begin perform clinic_finance.ensure_nurse_contracts(pid);
    exception when others then raise warning 'nurse_contracts_auto (admin %): %', pid, sqlerrm; end;
  end if;
  return null;
end $$;
revoke all on function clinic_finance.nurse_contracts_people_trg(), clinic_finance.nurse_contracts_admin_trg() from public, anon, authenticated;
create trigger zz_nurse_contracts_auto after insert on clinic_people.people
  for each row execute function clinic_finance.nurse_contracts_people_trg();
create trigger zz_nurse_contracts_auto_upd after update of admin_id, status, kind on clinic_people.people
  for each row when (old.admin_id is distinct from new.admin_id or old.status is distinct from new.status or old.kind is distinct from new.kind)
  execute function clinic_finance.nurse_contracts_people_trg();
create trigger zz_nurse_contracts_auto after update of role, active on public.admins
  for each row when (new.role in ('nursing', 'head_nursing') and (old.role is distinct from new.role or old.active is distinct from new.active))
  execute function clinic_finance.nurse_contracts_admin_trg();
create trigger zz_nurse_contracts_auto after insert on public.admin_extra_roles
  for each row when (new.role in ('nursing', 'head_nursing')) execute function clinic_finance.nurse_contracts_admin_trg();

-- API: list (finance view), set / off (super admin), run_all (super admin: file what is missing for every current nurse)
create function public.clinic_finance_nurse_template(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; s text; n integer := 0; r record;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action = 'list' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('rows', coalesce((select jsonb_agg(to_jsonb(t) - 'updated_by' order by t.scope) from clinic_finance.nurse_contract_template t), '[]'::jsonb));
  end if;
  if not public.has_role('super_admin') then raise exception 'قايمة عقود التمريض بيعدّلها السوبر أدمن بس' using errcode = '42501'; end if;
  me := public.my_admin_id();
  s := nullif(btrim(p_payload->>'scope'), '');
  if p_action = 'set' then
    if s is null then raise exception 'اختار الخدمة'; end if;
    insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, valid_to, reference, active, updated_by, updated_at)
    values (s, (p_payload->>'rate')::numeric, coalesce(p_payload->>'basis', 'performed'), coalesce(p_payload->>'base_scope', 'service'),
            coalesce(p_payload->>'deduction', 'none'), coalesce(p_payload->>'refund_policy', 'proportional_revenue'),
            (p_payload->>'valid_to')::date, btrim(p_payload->>'reference'), true, me, now())
    on conflict (scope) do update set rate = excluded.rate, basis = excluded.basis, base_scope = excluded.base_scope, deduction = excluded.deduction,
      refund_policy = excluded.refund_policy, valid_to = excluded.valid_to, reference = excluded.reference, active = true, updated_by = me, updated_at = now();
    insert into clinic_finance.audit(actor, action, detail) values (me, 'nurse_template_set', p_payload);
    return jsonb_build_object('ok', true);
  elsif p_action = 'off' then
    update clinic_finance.nurse_contract_template set active = false, updated_by = me, updated_at = now() where scope = s;
    if not found then raise exception 'الخدمة مش في القايمة'; end if;
    insert into clinic_finance.audit(actor, action, detail) values (me, 'nurse_template_off', jsonb_build_object('scope', s));
    return jsonb_build_object('ok', true);
  elsif p_action = 'run_all' then
    for r in select p.id from clinic_people.people p where clinic_finance.is_nurse_person(p.id) loop
      n := n + clinic_finance.ensure_nurse_contracts(r.id, me);
    end loop;
    return jsonb_build_object('filed', n);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_nurse_template(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_nurse_template(text, jsonb) to authenticated;
-- <<< body <<<

do $t$
declare sa uuid := (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1); sa_id uuid; gm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'general_manager' order by a.created_at limit 1); fm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1);
  p1 record; p2 record; n int; tn int; fr record; pid uuid; rev int; e text; ok boolean; ids uuid[]; v jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
  fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant', 'nursing', 'head_nursing'];
begin
  if current_setting('nc_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  select id into sa_id from public.admins where user_id = sa;
  select count(*) into tn from clinic_finance.nurse_contract_template where active;
  insert into nc_res(step, ok, detail) select 'template = live set + ER', count(*) >= 69 and bool_or(scope = 'NUR-F61284') and bool_and(rate = 20)
    and count(*) filter (where scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) = 49,
    count(*) || ' scopes (' || count(*) filter (where reference like 'طوارئ بواسطة التمريض%') || ' ER), rates ' || string_agg(distinct rate::text, ',') from clinic_finance.nurse_contract_template;
  -- two real employees with no nursing / finance role (primary or extra), active, with a code and a login
  select p.id, p.code, a.id aid, a.role into p1 from clinic_people.people p join public.admins a on a.id = p.admin_id
   where a.active and a.user_id is not null and p.status = 'active' and p.kind <> 'unclassified' and a.role <> all(fin)
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin))
     and not exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code)
   order by p.created_at limit 1;
  select p.id, p.code, a.id aid, a.role into p2 from clinic_people.people p join public.admins a on a.id = p.admin_id
   where a.active and a.user_id is not null and p.status = 'active' and p.kind <> 'unclassified' and a.role <> all(fin) and p.id <> p1.id
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin))
     and not exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code)
   order by p.created_at limit 1;
  insert into nc_res(step, ok, detail) values ('fixture people', p1.id is not null and p2.id is not null and sa is not null and gm is not null,
    coalesce(p1.code || ' (' || p1.role || ')', '-') || ' / ' || coalesce(p2.code || ' (' || p2.role || ')', '-'));
  -- A) the super admin changes the role to nursing (guard_admin_changes accepts the super admin)
  perform pg_temp.nc_as(sa);
  update public.admins set role = 'nursing' where id = p1.aid;
  perform pg_temp.nc_clear();
  select count(*) into n from clinic_finance.doctor_contracts where doctor_key = p1.code and status = 'pending' and created_by = sa_id and valid_from = today;
  insert into nc_res(step, ok, detail) values ('A role → nursing files the whole template', n = tn, n || ' pending, maker = super admin');
  -- B) repeat: nothing more
  perform pg_temp.nc_as(sa);
  update public.admins set active = false where id = p1.aid; update public.admins set active = true where id = p1.aid;
  perform pg_temp.nc_clear();
  update clinic_people.people set status = 'active' where id = p1.id;
  select count(*) into n from clinic_finance.doctor_contracts where doctor_key = p1.code;
  insert into nc_res(step, ok, detail) values ('B repeat files nothing', n = tn, n || ' rows');
  -- C) extra role 'head_nursing' (owner 2026-12-04: «ايوة يتعملها عقد زي بقية الممرضين»)
  perform pg_temp.nc_as(sa);
  insert into public.admin_extra_roles(admin_id, role) values (p2.aid, 'head_nursing');
  perform pg_temp.nc_clear();
  select count(*) into n from clinic_finance.doctor_contracts where doctor_key = p2.code and status = 'pending';
  insert into nc_res(step, ok, detail) values ('C extra role head_nursing files the whole template', n = tn, n || ' pending');
  -- D) run_all over the real nurses: files exactly what they miss
  select count(*) into n from clinic_people.people p cross join clinic_finance.nurse_contract_template t
   where clinic_finance.is_nurse_person(p.id) and t.active and t.valid_to >= today
     and not exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = t.scope and c.status in ('active', 'pending') and c.valid_to >= today);
  perform pg_temp.nc_as(sa); execute 'set local role authenticated';
  v := public.clinic_finance_nurse_template('run_all'); execute 'reset role'; perform pg_temp.nc_clear();
  insert into nc_res(step, ok, detail) values ('D run_all files exactly the missing scopes', (v->>'filed')::int = n,
    v::text || ' expected ' || n || ' (' || coalesce((select string_agg(p.code, ', ') from clinic_people.people p where clinic_finance.is_nurse_person(p.id) and p.id not in (p1.id, p2.id)), '-') || ')');
  -- E) template API by role
  perform pg_temp.nc_as(gm); execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.clinic_finance_nurse_template('set', jsonb_build_object('scope', 'NUR-F61284', 'rate', 99, 'valid_to', '2027-12-31', 'reference', 'dry-run'));
  exception when others then ok := sqlstate = '42501'; e := sqlstate || ' ' || left(sqlerrm, 60); end;
  execute 'reset role'; perform pg_temp.nc_clear();
  insert into nc_res(step, ok, detail) values ('E general manager cannot edit the list', ok, coalesce(e, 'ALLOWED'));
  perform pg_temp.nc_as(fm); execute 'set local role authenticated'; e := null;
  begin v := public.clinic_finance_nurse_template('list'); exception when others then e := left(sqlerrm, 80); end;
  execute 'reset role'; perform pg_temp.nc_clear();
  insert into nc_res(step, ok, detail) values ('E financial manager reads the list', e is null and jsonb_array_length(v->'rows') = tn, coalesce(e, jsonb_array_length(v->'rows') || ' rows'));
  perform pg_temp.nc_as(sa); execute 'set local role authenticated'; e := null;
  begin perform public.clinic_finance_nurse_template('off', '{"scope":"0000180"}');
        perform public.clinic_finance_nurse_template('set', jsonb_build_object('scope', '0000180', 'rate', 20, 'valid_to', '2027-12-31',
          'reference', 'تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20'));
  exception when others then e := left(sqlerrm, 80); end;
  execute 'reset role'; perform pg_temp.nc_clear();
  insert into nc_res(step, ok, detail) values ('E super admin off / set', e is null and (select active from clinic_finance.nurse_contract_template where scope = '0000180'), coalesce(e, 'ok'));
  -- F) a DIFFERENT reviewer approves the new person's requests → active, NUR-F61284 resolves one contract
  select array_agg(id) into ids from clinic_finance.doctor_contracts where doctor_key = p1.code and status = 'pending';
  perform pg_temp.nc_as(gm); execute 'set local role authenticated'; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', to_jsonb(ids), 'approve', true, 'note', 'dry-run approve'), gen_random_uuid());
  exception when others then e := left(sqlerrm, 120); end;
  execute 'reset role'; perform pg_temp.nc_clear();
  insert into nc_res(step, ok, detail) values ('F reviewer approves → active', e is null and (select count(*) from clinic_finance.doctor_contracts where id = any(ids) and status = 'active') = tn,
    coalesce(e, (select count(*) from clinic_finance.doctor_contracts where id = any(ids) and status = 'active') || ' active'));
  insert into nc_res(step, ok, detail) values ('F NUR-F61284 resolves one contract',
    (select count(*) from clinic_finance.doctor_contract_for_service(p1.code, 'NUR-F61284', null, null, today)) = 1, 'via doctor_contract_for_service');
  -- H) the real HR save path: hr_command('person') for a free login that is nursing, then a plain second save → no new rows
  select a.id, a.user_id, a.role into fr from public.admins a
   where a.active and a.user_id is not null and a.role <> all(fin)
     and not exists (select 1 from clinic_people.people p where p.admin_id = a.id)
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin))
   order by a.created_at limit 1;
  if fr.id is null then
    insert into nc_res(step, ok, detail) values ('H hr_command path', true, 'skipped: no active login without an HR file on live');
  else
    perform pg_temp.nc_as(sa); update public.admins set role = 'nursing' where id = fr.id; perform pg_temp.nc_clear();
    perform pg_temp.nc_as(sa); execute 'set local role authenticated'; e := null;
    begin pid := public.hr_command('person', jsonb_build_object('full_name', 'اختبار تمريض تجربة', 'admin_id', fr.id, 'kind', 'employee', 'status', 'active'));
    exception when others then e := left(sqlerrm, 120); end;
    execute 'reset role'; perform pg_temp.nc_clear();
    select count(*) into n from clinic_finance.doctor_contracts c join clinic_people.people p on p.code = c.doctor_key where p.id = pid and c.status = 'pending';
    insert into nc_res(step, ok, detail) values ('H hr_command new nurse files the template once', e is null and n = tn, coalesce(e, n || ' pending (' || fr.role || ' login → nursing)'));
    select revision into rev from clinic_people.people where id = pid;
    perform pg_temp.nc_as(sa); execute 'set local role authenticated'; e := null;
    begin perform public.hr_command('person', jsonb_build_object('id', pid, 'revision', rev, 'full_name', 'اختبار تمريض تجربة', 'admin_id', fr.id, 'kind', 'employee', 'status', 'active', 'phone', '0'));
    exception when others then e := left(sqlerrm, 120); end;
    execute 'reset role'; perform pg_temp.nc_clear();
    select count(*) into n from clinic_finance.doctor_contracts c join clinic_people.people p on p.code = c.doctor_key where p.id = pid;
    insert into nc_res(step, ok, detail) values ('H second profile save files nothing', e is null and n = tn, coalesce(e, n || ' rows'));
  end if;
  insert into nc_ctx values ('p3', (select p.id::text from clinic_people.people p join public.admins a on a.id = p.admin_id
     where a.active and a.user_id is not null and p.status = 'active' and a.role <> all(fin) and p.id not in (p1.id, p2.id)
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin)) order by p.created_at limit 1));
end $t$;

-- rollback body
drop trigger zz_nurse_contracts_auto on clinic_people.people;
drop trigger zz_nurse_contracts_auto_upd on clinic_people.people;
drop trigger zz_nurse_contracts_auto on public.admins;
drop trigger zz_nurse_contracts_auto on public.admin_extra_roles;
drop function public.clinic_finance_nurse_template(text, jsonb);
drop function clinic_finance.nurse_contracts_people_trg(), clinic_finance.nurse_contracts_admin_trg();
drop function clinic_finance.ensure_nurse_contracts(uuid, uuid), clinic_finance.is_nurse_person(uuid);
drop table clinic_finance.nurse_contract_template;

do $t$
declare sa uuid := (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1); pid uuid := (select v::uuid from nc_ctx where k = 'p3'); code text; n int;
begin
  select p.code into code from clinic_people.people p where p.id = pid;
  perform pg_temp.nc_as(sa);
  update public.admins set role = 'nursing' where id = (select admin_id from clinic_people.people where id = pid);
  perform pg_temp.nc_clear();
  select count(*) into n from clinic_finance.doctor_contracts where doctor_key = code and status = 'pending' and valid_from = (now() at time zone 'Africa/Cairo')::date;
  insert into nc_res(step, ok, detail) values ('G after rollback: role change files nothing', pid is not null and n = 0
    and to_regclass('clinic_finance.nurse_contract_template') is null, coalesce(code, '-') || ': ' || n);
end $t$;
select step, ok, detail from nc_res order by n;
select 'VERDICT' v, count(*) filter (where ok) || '/' || count(*) passed, bool_and(ok) all_ok from nc_res;
rollback;

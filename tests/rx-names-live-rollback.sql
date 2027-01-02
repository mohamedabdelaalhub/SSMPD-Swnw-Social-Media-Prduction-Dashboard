-- Live dry-run of 20270103710000_rx_medicine_names.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept and nothing is sent.
-- Accounts, the patient and the prescription are invented here; real prescriptions are only COUNTED (the INFO row), no name is printed. Output: one table, FAILURES FIRST.
begin;
set local statement_timeout = '120s';
savepoint rx_names_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n int generated always as identity, step text, ok boolean, actual text);
create temp table was as select count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0) f from public.patient_prescriptions zz;
-- >>> migration >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('public.rx_drug_names') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.rx_lines_before()') is null or to_regprocedure('public.instinct_not_ai()') is null then raise exception 'طبّق «الروشتة» (20261222300000) الأول'; end if;
end $$;

create table public.rx_drug_names(
  key text primary key check (key <> ''),          -- the word as it was typed, in one shape (rx_name_key)
  name text not null check (length(name) between 2 and 200),
  name_ar text check (length(name_ar) <= 200),
  form text check (length(form) <= 100),
  status text not null check (status in ('approved', 'hidden')),
  decided_by uuid not null references public.admins(id),
  decided_at timestamptz not null default now()
);
create table public.rx_drug_names_settings(
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now()
);
alter table public.rx_drug_names enable row level security;
alter table public.rx_drug_names_settings enable row level security;
revoke all on public.rx_drug_names, public.rx_drug_names_settings from public, anon, authenticated;

-- the same name in another shape: letter case, hamza, tashkeel, Arabic digits, spaces, «500mg» / «500 mg». Another strength stays another name.
create function public.rx_name_key(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select btrim(regexp_replace(regexp_replace(translate(regexp_replace(lower(coalesce(p, '')), '[ً-ْـ]', '', 'g'), 'أإآىة٠١٢٣٤٥٦٧٨٩', 'ااايه0123456789'), '\s+', ' ', 'g'), '([0-9]) (?=[a-zا-ي])', '\1', 'g')) $$;

create function public.rx_drug_names_op(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); boss boolean := public.has_role('general_manager') or public.has_role('super_admin'); v_on boolean; k text; n text := regexp_replace(btrim(coalesce(p_payload->>'name', '')), '\s+', ' ', 'g');
begin
  if me is null or not public.instinct_not_ai() then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  v_on := coalesce((select s.enabled from public.rx_drug_names_settings s where s.id), false);
  if p_action = 'suggest' then
    return jsonb_build_object('on', v_on, 'items', case when v_on then (select coalesce(jsonb_agg(jsonb_build_object('name', z.name, 'name_ar', coalesce(z.name_ar, ''), 'form', coalesce(z.form, '')) order by lower(z.name)), '[]')
      from (select distinct on (public.rx_name_key(d.name)) d.name, d.name_ar, d.form from public.rx_drug_names d where d.status = 'approved' order by public.rx_name_key(d.name), d.decided_at desc) z) else '[]'::jsonb end);
  end if;
  if not boss then raise exception 'مراجعة أسماء الأدوية للمدير العام' using errcode = '42501'; end if;

  if p_action = 'review' then
    return jsonb_build_object('on', v_on,
      'waiting', (select coalesce(jsonb_agg(jsonb_build_object('key', w.key, 'name', w.name, 'count', w.n) order by w.n desc, w.key), '[]') from (
        select t.key, mode() within group (order by t.name) name, count(distinct t.rx) n from (
          select r.id rx, btrim(l->>'name') name, public.rx_name_key(l->>'name') key from public.patient_prescriptions r, jsonb_array_elements(r.lines) l where l->>'kind' = 'drug') t
         where length(t.key) >= 2 and not exists (select 1 from public.rx_drug_names d where d.key = t.key or d.status = 'approved' and public.rx_name_key(d.name) = t.key)
         group by t.key order by count(distinct t.rx) desc, t.key limit 300) w),
      'decided', (select coalesce(jsonb_agg(jsonb_build_object('key', d.key, 'name', d.name, 'name_ar', d.name_ar, 'form', d.form, 'status', d.status) order by d.status, lower(d.name)), '[]') from public.rx_drug_names d));
  elsif p_action = 'switch' then
    if jsonb_typeof(p_payload->'on') is distinct from 'boolean' then raise exception 'حدّد التشغيل أو الإيقاف'; end if;
    insert into public.rx_drug_names_settings(id, enabled, updated_by) values (true, (p_payload->>'on')::boolean, me) on conflict (id) do update set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now();
    return jsonb_build_object('on', (p_payload->>'on')::boolean);
  elsif p_action in ('approve', 'add') then
    if length(n) not between 2 and 200 then raise exception 'اكتب اسم الدواء (من حرفين إلى 200)'; end if;
    k := case when p_action = 'add' then public.rx_name_key(n) else public.rx_name_key(p_payload->>'key') end;
    if k = '' then raise exception 'الاسم غير موجود'; end if;
    insert into public.rx_drug_names(key, name, name_ar, form, status, decided_by) values (k, n, left(nullif(btrim(p_payload->>'name_ar'), ''), 200), left(nullif(btrim(p_payload->>'form'), ''), 100), 'approved', me)
      on conflict (key) do update set name = excluded.name, name_ar = excluded.name_ar, form = excluded.form, status = 'approved', decided_by = excluded.decided_by, decided_at = now();
  elsif p_action = 'hide' then
    k := public.rx_name_key(p_payload->>'key'); if length(k) < 2 then raise exception 'الاسم غير موجود'; end if;
    insert into public.rx_drug_names(key, name, status, decided_by) values (k, case when length(n) between 2 and 200 then n else left(k, 200) end, 'hidden', me)
      on conflict (key) do update set status = 'hidden', decided_by = excluded.decided_by, decided_at = now();
  elsif p_action = 'undo' then
    delete from public.rx_drug_names where key = public.rx_name_key(p_payload->>'key');   -- a typed name waits for a decision again
  else raise exception 'إجراء غير معروف'; end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.rx_name_key(text) from public, anon, authenticated;
revoke all on function public.rx_drug_names_op(text, jsonb) from public, anon;
grant execute on function public.rx_drug_names_op(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< migration <<<
insert into dry(step, ok, actual) select '01 no prescription changed', (select f from was) = count(*) || '/' || coalesce(sum(hashtext(zz::text)::bigint), 0), count(*)::text from public.patient_prescriptions zz;
insert into dry(step, ok, actual) select '02 closed: both tables and the helper', not (has_table_privilege('authenticated', 'public.rx_drug_names', 'select') or has_table_privilege('authenticated', 'public.rx_drug_names_settings', 'select') or has_function_privilege('authenticated', 'public.rx_name_key(text)', 'execute') or has_function_privilege('anon', 'public.rx_drug_names_op(text,jsonb)', 'execute')), null;
insert into dry(step, ok, actual) select '03 the read-only wall is on both tables', count(*) = 2 or to_regprocedure('public.ro_wall_attach()') is null, count(*)::text from pg_trigger t where t.tgname = '_ro_wall' and t.tgrelid in ('public.rx_drug_names'::regclass, 'public.rx_drug_names_settings'::regclass);
insert into dry(step, ok, actual) select 'preview: prescriptions with medicine lines / different names', null, count(distinct r.id) || ' / ' || count(distinct public.rx_name_key(l->>'name')) from public.patient_prescriptions r, jsonb_array_elements(r.lines) l where l->>'kind' = 'drug';
create function pg_temp.act(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_user, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true); end $f$;
create function pg_temp.op(p_user uuid, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $f$ declare r jsonb; begin
  perform pg_temp.act(p_user); set local role authenticated;
  begin r := public.rx_drug_names_op(p_action, p); exception when others then r := jsonb_build_object('error', sqlstate || ' ' || sqlerrm); end;
  reset role; perform pg_temp.act(null); return r; end $f$;
do $t$
declare u uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]; aid uuid; r jsonb; at text := 'accounts'; pat uuid; w text := 'Zz Trial ' || left(md5(random()::text), 8); i int;
begin
  perform pg_temp.act(null);
  insert into auth.users(id, aud, role, email, created_at, updated_at) select y, 'authenticated', 'authenticated', 'rxn-' || left(y::text, 8) || '@invalid.test', now(), now() from unnest(u) y;
  for i in 1..3 loop insert into public.admins(user_id, email, name, role, active) values (u[i], 'rxn-' || left(u[i]::text, 8) || '@invalid.test', (array['طبيب تجربة الأسماء', 'مدير تجربة الأسماء', 'مشرف تجربة الأسماء'])[i], (array['sono_doctor', 'general_manager', 'system_supervisor'])[i], true) returning id into aid; end loop;
  at := 'the prescription'; insert into public.patients(full_name, phone, age) values ('مريض تجربة الأسماء', '010' || lpad((floor(random() * 100000000))::int::text, 8, '0'), 40) returning id into pat;
  insert into public.patient_prescriptions(patient_id, doctor_name, rx_free_text, lines) values (pat, 'طبيب تجربة الأسماء', '', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'kind', 'drug', 'name', w || ' 500 mg', 'manual', true, 'freq', 'prn')));
  at := 'off'; r := pg_temp.op(u[1], 'suggest'); insert into dry(step, ok, actual) values ('10 off: the doctor gets no name', coalesce(r = '{"on": false, "items": []}', false), r::text);
  r := pg_temp.op(u[1], 'review'); insert into dry(step, ok, actual) values ('11 a doctor does not review', coalesce(r->>'error' like '42501%', false), r->>'error');
  r := pg_temp.op(u[2], 'review'); insert into dry(step, ok, actual) select '12 the manager sees the typed name with one prescription', count(*) = 1, coalesce(r->>'error', count(*)::text) from jsonb_array_elements(r->'waiting') x where x->>'key' = public.rx_name_key(w || ' 500mg') and x->>'count' = '1';
  insert into dry(step, ok, actual) select '13 … a key, a name and a number only', coalesce(bool_and(k.k in ('key', 'name', 'count')), false), null from jsonb_array_elements(r->'waiting') x, jsonb_object_keys(x) k(k);
  at := 'approve'; r := pg_temp.op(u[2], 'approve', jsonb_build_object('key', w || ' 500 mg', 'name', w || ' 500 mg', 'form', 'أقراص')); insert into dry(step, ok, actual) values ('20 approved', coalesce(r->>'ok' = 'true', false), r::text);
  r := pg_temp.op(u[2], 'switch', '{"on":true}'); r := pg_temp.op(u[1], 'suggest'); insert into dry(step, ok, actual) values ('21 on: the doctor finds it', coalesce(r->>'on' = 'true' and r->'items' @> jsonb_build_array(jsonb_build_object('name', w || ' 500 mg', 'form', 'أقراص')), false), coalesce(r->>'error', jsonb_array_length(r->'items')::text));
  if exists (select 1 from pg_trigger y where y.tgname = '_ro_wall' and y.tgrelid = 'public.rx_drug_names'::regclass) then   -- always on the server
    r := pg_temp.op(u[3], 'add', jsonb_build_object('name', w)); insert into dry(step, ok, actual) values ('22 the read-only supervisor records nothing', r ? 'error', left(r->>'error', 100)); end if;
  r := pg_temp.op(u[2], 'switch', '{"on":false}'); r := pg_temp.op(u[1], 'suggest'); insert into dry(step, ok, actual) values ('23 turned off: no names', coalesce(r->>'on' = 'false' and r->'items' = '[]', false), r::text);
exception when others then reset role; perform pg_temp.act(null); insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function if exists public.rx_drug_names_op(text, jsonb);
drop table if exists public.rx_drug_names, public.rx_drug_names_settings;
drop function if exists public.rx_name_key(text);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry(step, ok, actual) select '90 after the rollback file: nothing of it is left', to_regclass('public.rx_drug_names') is null and to_regclass('public.rx_drug_names_settings') is null and not exists (select 1 from pg_proc where proname in ('rx_name_key', 'rx_drug_names_op')), null;
select step, case when ok is null then 'INFO' when ok then 'PASS' else 'FAIL' end result, actual from dry order by coalesce(ok, step like 'preview%'), n;
rollback;

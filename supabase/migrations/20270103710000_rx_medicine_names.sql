-- Medicine names in the prescription (owner 2027-01-01 «ابدأ فيه»), without any outside list: the names our own doctors type, approved once by the general manager / super admin.
-- A name only: never a dose, an alternative or an interaction. Writing any name by hand stays as it is, and no prescription is read by a user or changed here.
--   public.rx_drug_names_op(action, payload)
--     suggest                         on / off, and while on the approved names (the search box of the form shows by itself when there are any)
--     review                          manager: the names typed in prescriptions that nobody decided on yet, each with its number of prescriptions (no patient, no doctor), and the decided ones
--     approve {key, name, name_ar, form} / hide {key} / undo {key}       manager: the spelling can be corrected; the word as it was typed is then not asked about again
--     add {name, name_ar, form}       manager: a name nobody typed yet
--     switch {on}                     manager. OFF is the default
-- Rollback: supabase/rollbacks/20270103710000_rx_medicine_names.rollback.sql   PGlite: tests/rx-names-sql.cjs   Live dry-run: tests/rx-names-live-rollback.sql
begin;
-- >>> body >>>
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
-- <<< body <<<
commit;

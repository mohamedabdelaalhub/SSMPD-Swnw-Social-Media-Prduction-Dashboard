-- Live dry-run (rolled back) of 20261206110000_app_toasts.sql: the migration body verbatim, then on the live workspace:
--   1. a vezeeta booking by a PLAIN reception account (a copy of a real booking's patient / provider / service, tomorrow) →
--      after «set constraints all immediate» one booking notice «فيزيتا»;
--   2. a SECOND plain reception account (skipped when there is none) sees it in app_toasts_feed() and closes it
--      (app_toasts_dismiss) → gone from its feed (rule 9: «✕» and «فتح التفاصيل» both dismiss);
--   3. a plain designer sees no booking notice (or skipped when there is none).
-- Nothing stays: ROLLBACK at the end. No message is sent.
begin;
do $$ begin
  if to_regclass('public.booking_notices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.appointments') is null or to_regclass('public.request_decision_notices') is null
     or to_regclass('clinic_reception.external_bookings') is null or to_regclass('clinic_people.people') is null then
    raise exception 'طبّق الاستقبال والحجز الآلي وإشعار قرار الطلب (20261205430000) الأول'; end if;
end $$;

create table public.booking_notices (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null unique,
  workspace_id uuid not null,
  source_key text not null,
  source_label text not null,
  patient_name text,
  provider_id uuid,
  doctor_key text,
  provider_name text,
  department text,
  service_name text,
  starts_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now()
);
create index booking_notices_created on public.booking_notices (created_at desc);

-- who may see a booking notice
create function public.booking_notice_visible(p_doctor_key text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')
      or (nullif(btrim(coalesce(p_doctor_key, '')), '') is not null and exists (
            select 1 from clinic_people.people p where p.admin_id = public.my_admin_id() and p.doctor_key = p_doctor_key))
$$;
revoke all on function public.booking_notice_visible(text) from public, anon;
grant execute on function public.booking_notice_visible(text) to authenticated;

alter table public.booking_notices enable row level security;
revoke all on public.booking_notices from public, anon, authenticated;
grant select on public.booking_notices to authenticated;
create policy booking_notices_visible on public.booking_notices for select to authenticated
  using (public.booking_notice_visible(doctor_key));

create function clinic_reception.booking_notice_on_insert() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare eb text; k text; l text; mode text; pv record; sv text; pn text;
begin
  begin
    if new.status <> 'booked' then return new; end if;
    select w.mode into mode from clinic_reception.workspaces w where w.id = new.workspace_id;
    if mode is distinct from 'live' then return new; end if;
    select x.source into eb from clinic_reception.external_bookings x where x.appointment_id = new.id order by x.created_at desc nulls last limit 1;
    if eb is not null then
      k := eb;
      l := case eb when 'masa' then 'ماسا' when 'whatsapp' then 'وكيل الواتساب' when 'website' then 'الموقع' when 'social' then 'السوشيال'
                   when 'portal' then 'بوابة المرضى' else eb end;
    elsif new.source in ('vezeeta', 'akshef', 'clinidu', 'website') then
      k := new.source;
      l := case new.source when 'vezeeta' then 'فيزيتا' when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' else 'الموقع' end;
    else
      return new;
    end if;
    select p.name, p.doctor_key, p.department into pv from clinic_reception.providers p where p.id = new.provider_id;
    select s.name into sv from clinic_reception.services s where s.id = new.service_id;
    select rp.name into pn from clinic_reception.patients rp where rp.id = new.patient_id;
    insert into public.booking_notices (appointment_id, workspace_id, source_key, source_label, patient_name, provider_id, doctor_key,
                                        provider_name, department, service_name, starts_at, created_by)
      values (new.id, new.workspace_id, k, l, pn, new.provider_id, pv.doctor_key, pv.name, pv.department, sv, new.starts_at, new.created_by)
      on conflict (appointment_id) do nothing;
  exception when others then
    raise warning 'booking_notice_on_insert skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.booking_notice_on_insert() from public, anon, authenticated;
create constraint trigger trg_booking_notice after insert on clinic_reception.appointments deferrable initially deferred
  for each row execute function clinic_reception.booking_notice_on_insert();

create table public.app_toast_dismissals (
  admin_id uuid not null references public.admins(id) on delete cascade,
  kind text not null check (kind in ('booking', 'decision')),
  ref_id uuid not null,
  dismissed_at timestamptz not null default now(),
  primary key (admin_id, kind, ref_id)
);
alter table public.app_toast_dismissals enable row level security;
revoke all on public.app_toast_dismissals from public, anon, authenticated;

create function public.app_toasts_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  return jsonb_build_object(
    'bookings', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from (
       select b.id, b.appointment_id, b.source_key, b.source_label, b.patient_name, b.provider_name, b.department, b.service_name,
              b.starts_at, (b.starts_at at time zone 'Africa/Cairo')::date as day, b.created_at
         from public.booking_notices b
        where b.created_at > now() - interval '24 hours' and b.created_by is distinct from me
          and public.booking_notice_visible(b.doctor_key)
          and not exists (select 1 from public.app_toast_dismissals t where t.admin_id = me and t.kind = 'booking' and t.ref_id = b.id)
        order by b.created_at limit 50) x), '[]'::jsonb),
    'decisions', coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at) from (
       select n.id, n.decision, n.kind_label, n.subject, n.decided_by_name, n.note, n.appointment_id, n.appointment_day as day, n.created_at
         from public.request_decision_notices n
        where n.recipient_admin_id = me and n.read_at is null and n.created_at > now() - interval '3 days'
          and not exists (select 1 from public.app_toast_dismissals t where t.admin_id = me and t.kind = 'decision' and t.ref_id = n.id)
        order by n.created_at limit 50) x), '[]'::jsonb));
end $$;
revoke all on function public.app_toasts_feed() from public, anon;
grant execute on function public.app_toasts_feed() to authenticated;

create function public.app_toasts_dismiss(p_kind text, p_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); n integer;
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  if p_kind is null or p_kind not in ('booking', 'decision') then raise exception 'نوع غير صحيح'; end if;
  if p_ids is null or cardinality(p_ids) = 0 or cardinality(p_ids) > 100 then raise exception 'اختار إشعار واحد على الأقل'; end if;
  insert into public.app_toast_dismissals (admin_id, kind, ref_id) select me, p_kind, i from unnest(p_ids) i on conflict do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'dismissed', n);
end $$;
revoke all on function public.app_toasts_dismiss(text, uuid[]) from public, anon;
grant execute on function public.app_toasts_dismiss(text, uuid[]) to authenticated;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.booking_notices';
  end if;
end $$;

create temp table atv(step text, ok boolean, detail text) on commit drop;
grant all on atv to authenticated;
do $$
declare rec_admin uuid; rec_uid uuid; two_uid uuid; dz_admin uuid; dz uuid; ws uuid; ap clinic_reception.appointments%rowtype; r jsonb; f jsonb; nid uuid; n int;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): a SECOND plain reception account
  select xr_a.user_id into two_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.id <> rec_admin
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select id into ws from clinic_reception.workspaces where mode = 'live' limit 1;
  select a.* into ap from clinic_reception.appointments a where a.workspace_id = ws and a.status in ('booked', 'arrived', 'completed')
   order by a.created_at desc limit 1;
  if ap.id is null then raise exception 'no appointment to copy patient / provider / service from'; end if;
  -- the booking itself (not a button of this PR): a copy of a real one, tomorrow 23:40, source vezeeta, booked by the reception account
  insert into clinic_reception.appointments (workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by)
    values (ws, ap.patient_id, ap.provider_id, ap.service_id, date_trunc('day', now()) + interval '1 day 21 hours 40 minutes',
            date_trunc('day', now()) + interval '1 day 21 hours 55 minutes', 'vezeeta', rec_admin)
    returning jsonb_build_object('id', id) into r;
  set constraints all immediate;
  select id into nid from public.booking_notices where appointment_id = (r->>'id')::uuid;
  insert into atv values ('1 vezeeta booking → notice', nid is not null and (select source_label from public.booking_notices where id = nid) = 'فيزيتا', coalesce(r::text, '-'));
  if two_uid is not null and nid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', two_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', two_uid::text, true);
    execute 'set local role authenticated';
    f := public.app_toasts_feed();
    r := public.app_toasts_dismiss('booking', array[nid]);
    n := (select count(*) from jsonb_array_elements(public.app_toasts_feed()->'bookings') e where e->>'id' = nid::text);
    execute 'reset role';
    insert into atv values ('2 another reception sees + closes', exists (select 1 from jsonb_array_elements(f->'bookings') e where e->>'id' = nid::text) and n = 0,
      'feed ' || jsonb_array_length(f->'bookings') || ' · after ✕ ' || n);
  else insert into atv values ('2 another reception sees + closes', nid is not null, 'no second account — skipped'); end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'designer', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into dz_admin, dz
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'designer' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if dz is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', dz, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', dz::text, true);
    execute 'set local role authenticated';
    n := jsonb_array_length(public.app_toasts_feed()->'bookings') + (select count(*) from public.booking_notices);
    execute 'reset role';
    insert into atv values ('3 designer sees no booking', n = 0, 'seen ' || n);
  else insert into atv values ('3 designer sees no booking', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from atv order by step;
do $$ begin if exists (select 1 from atv where not ok) then raise exception 'app_toasts live check failed'; end if; end $$;
rollback;

-- «إشعار حجز جديد / اعتماد الطلب» (owner 2026-12-06, design approved «تمام»; mockup docs/ui-references/mockups/booking-decision-toasts.html):
-- a full readable card in the corner for every new booking from an outside source and for every decision on the employee's own
-- request, with «فتح التفاصيل» and ✕; when several arrive the oldest shows with an orange +N that opens the rest.
-- 1. public.booking_notices: one row per new booking from an outside source, written by a never-failing DEFERRED trigger on
--    clinic_reception.appointments (end of the booking's transaction, so the auto-booking link is already there). Live workspace only.
--    Source: the auto-booking link (clinic_reception.external_bookings.source) → ماسا / وكيل الواتساب / الموقع / السوشيال /
--    بوابة المرضى; otherwise a manual booking whose source is vezeeta / akshef / clinidu / website → فيزيتا / اكشف / كلينيدو / الموقع.
--    Other manual bookings (walk-in, phone, social…) make no notice.
--    Who sees it (RLS, also for Realtime): reception, customer service, general manager, super admin; a doctor linked to the
--    booking's provider (clinic_people.people.admin_id + doctor_key) sees the bookings with him only («والدكتور يشوف حجوزاته بس»).
--    Added to the supabase_realtime publication when it exists.
-- 2. public.app_toast_dismissals: what each person closed (✕ or «فتح التفاصيل»), own rows only, so a closed card never comes back
--    on another device.
-- 3. public.app_toasts_feed(): my open cards, oldest first: bookings (last 24 hours, not booked by me) + decisions on my requests
--    (public.request_decision_notices, last 3 days, unread). public.app_toasts_dismiss(kind, ids).
-- No money, no permission and no existing behaviour changes. The 🔔 bell stays as it is.
-- Rollback: supabase/rollbacks/20261206110000_app_toasts.rollback.sql · Live dry-run (rolled back): tests/app-toasts-live-rollback.sql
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

commit;

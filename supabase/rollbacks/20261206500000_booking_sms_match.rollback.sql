-- Rollback of 20261206500000_booking_sms_match.sql (a booking already moved / cancelled by an SMS stays as it is — it went through the
-- normal reception commands and their audit): the triggers and functions go, the list goes back to the 20261206450000 text, the
-- match columns go (an SMS already marked «done» by a match stays done; a booking source already set to the platform stays — it was
-- 'unknown' before and the platform is right).
begin;
drop trigger if exists trg_bsms_on_booking on clinic_reception.appointments;
drop trigger if exists trg_bsms_on_insert on public.vezeeta_sms;
drop trigger if exists trg_bsms_source on public.vezeeta_sms;
drop trigger if exists trg_bsms_hold_masa on clinic_reception.external_bookings;
drop function if exists clinic_reception.bsms_hold_masa();
drop function if exists clinic_reception.bsms_set_source();
create or replace function public.vezeeta_sms_ingest(p_key text, p_sender text, p_body text, p_sent_at timestamptz, p_source text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; src text := coalesce(nullif(btrim(lower(coalesce(p_source, ''))), ''), 'vezeeta');
begin
  if src not in ('vezeeta', 'akshef', 'clinidu') then return jsonb_build_object('ok', false, 'error', 'invalid_source'); end if;
  r := public.vezeeta_sms_ingest(p_key, p_sender, p_body, p_sent_at);
  if (r->>'ok')::boolean and (r->>'created')::boolean then
    update public.vezeeta_sms set source = src where id = (r->>'id')::uuid;
  end if;
  return r || jsonb_build_object('source', src);
end $$;
revoke all on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) to service_role;
drop function if exists public.booking_sms_sweep(uuid);
drop function if exists clinic_reception.bsms_on_booking();
drop function if exists clinic_reception.bsms_on_insert();
drop function if exists clinic_reception.bsms_match(uuid);
drop function if exists clinic_reception.bsms_act(public.vezeeta_sms);
drop function if exists clinic_reception.bsms_notice(text, uuid, timestamptz, text, uuid);
drop function if exists clinic_reception.bsms_command(uuid, text, jsonb);
drop function if exists clinic_reception.bsms_free(uuid);
drop function if exists clinic_reception.bsms_label(text);
drop function if exists clinic_reception.bsms_change_find(uuid, text, text, date, text[]);
drop function if exists clinic_reception.bsms_same_doctor(text, text);
drop function if exists clinic_reception.bsms_doctor_words(text);
drop function if exists clinic_reception.bsms_parse(text, text, timestamptz);
drop function if exists clinic_reception.bsms_day(int, int, text, timestamptz);
drop function if exists clinic_reception.bsms_day_md(int, int, timestamptz);
drop function if exists clinic_reception.bsms_hm(int, int, text);
drop function if exists clinic_reception.bsms_phone(text);
drop function if exists clinic_reception.bsms_ar(text);
drop function if exists clinic_reception.bsms_digits(text);
create or replace function public.vezeeta_sms_list(p_workspace uuid, p_status text default null, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.received_at desc) from (
    select v.id, v.source, v.sender, v.body, v.sent_at, v.received_at, v.kind, v.parsed, v.status, v.note, v.reviewed_at,
           (select a.name from public.admins a where a.id = v.reviewed_by) as reviewed_by_name
      from public.vezeeta_sms v
     where p_status is null or v.status = p_status
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;
revoke all on function public.vezeeta_sms_list(uuid, text, integer) from public, anon;
grant execute on function public.vezeeta_sms_list(uuid, text, integer) to authenticated;
-- the corner cards: moved / cancelled cards go, the table and its trigger / feed go back to the 20261206110000 text
delete from public.booking_notices where event <> 'new';
create or replace function clinic_reception.booking_notice_on_insert() returns trigger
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
create or replace function public.app_toasts_feed() returns jsonb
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
drop index if exists public.booking_notices_new_once;
alter table public.booking_notices drop column if exists event, drop column if exists old_starts_at, drop column if exists sms_id;
alter table public.booking_notices add constraint booking_notices_appointment_id_key unique (appointment_id);
alter table public.vezeeta_sms drop column if exists match_state, drop column if exists match_note, drop column if exists appointment_id,
  drop column if exists matched_at, drop column if exists sms_action;
commit;

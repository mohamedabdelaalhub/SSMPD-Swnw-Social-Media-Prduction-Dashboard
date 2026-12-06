-- Rollback of 20261206500000_booking_sms_match.sql: the triggers and functions go, the list goes back to the 20261206450000 text, the
-- match columns go (an SMS already marked «done» by a match stays done; a booking source already set to the platform stays — it was
-- 'unknown' before and the platform is right).
begin;
drop trigger if exists trg_bsms_on_booking on clinic_reception.appointments;
drop trigger if exists trg_bsms_on_insert on public.vezeeta_sms;
drop trigger if exists trg_bsms_source on public.vezeeta_sms;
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
drop function if exists clinic_reception.bsms_match_change(public.vezeeta_sms);
drop function if exists clinic_reception.bsms_change_find(uuid, text, text, date);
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
alter table public.vezeeta_sms drop column if exists match_state, drop column if exists match_note, drop column if exists appointment_id,
  drop column if exists matched_at;
commit;

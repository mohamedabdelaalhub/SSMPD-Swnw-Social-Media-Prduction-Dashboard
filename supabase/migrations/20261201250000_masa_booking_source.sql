-- «مصدر حجوزات ماسا» (owner 2026-12-01 «موافق على مصدر حجوزات ماسا» + «موافق على تصور المصدر»; mockup
-- docs/ui-references/mockups/masa-booking-source.html). The WhatsApp agent (swnw-agent) sends Masa's booking method in every
-- masa_import item: booking_method_id (int), booking_method (Masa's text) and source_kind. They are optional: an item without
-- them is imported exactly as before and keeps what was stored.
-- * clinic_reception.masa_bookings: booking_method_id int, booking_method text (≤ 60), source_kind text (null allowed).
-- * clinic_reception.masa_source_kind(id): the FIXED mapping (1 facebook · 3 doctor_referral · 5 phone · 6 vezeeta · 7 whatsapp ·
--   8 clinic · 11 clinido · 12 akshef · 13 website · 43 social; 14-56 are doctors' names in Masa = referral, no kind; else null).
--   The server's mapping wins over the agent's source_kind; the agent's kind is used only when no id is sent and it is a known kind.
-- * public.clinic_reception_fallback_api('masa_import'): after the unchanged import, stores those three columns (rename-wrap, the
--   previous function is kept as clinic_reception.fallback_api_before_source).
-- * public.clinic_reception_masa_sources(workspace, action, payload) — READ ONLY, clinic_reception.access(ws,'view'):
--   'tags'   {from,to}  → the source of each auto-booked Masa appointment (appointment_id → kind / method / doctor)
--   'report' {from,to}  → active Masa bookings in the period grouped by source (+ referrals by doctor) and the list (≤ 500).
-- Nothing existing is changed or removed; clinic_reception_auto_book is untouched.
-- Rollback: supabase/rollbacks/20261201250000_masa_booking_source.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.masa_bookings') is null or to_regclass('clinic_reception.external_bookings') is null
     or to_regprocedure('public.clinic_reception_fallback_api(text,jsonb)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.cairo_day(timestamptz)') is null then
    raise exception 'مكونات حجوزات ماسا غير موجودة';
  end if;
  if to_regprocedure('clinic_reception.fallback_api_before_source(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.masa_bookings add column if not exists booking_method_id int check (booking_method_id between 0 and 999999);
alter table clinic_reception.masa_bookings add column if not exists booking_method text check (length(booking_method) <= 60);
alter table clinic_reception.masa_bookings add column if not exists source_kind text check (source_kind in
  ('facebook','doctor_referral','phone','vezeeta','whatsapp','clinic','clinido','akshef','website','social'));

create function clinic_reception.masa_source_kind(p_id int) returns text language sql immutable as $$
  select case p_id when 1 then 'facebook' when 3 then 'doctor_referral' when 5 then 'phone' when 6 then 'vezeeta' when 7 then 'whatsapp'
    when 8 then 'clinic' when 11 then 'clinido' when 12 then 'akshef' when 13 then 'website' when 43 then 'social' end $$;
-- the group a booking is counted under: its kind, a doctor in Masa's list (14-56) = referral, otherwise 'unknown'
create function clinic_reception.masa_source_group(p_id int, p_kind text) returns text language sql immutable as $$
  select coalesce(p_kind, clinic_reception.masa_source_kind(p_id), case when p_id between 14 and 56 then 'doctor_referral' end, 'unknown') $$;

do $$ begin
  alter function public.clinic_reception_fallback_api(text, jsonb) rename to fallback_api_before_source;
  alter function public.fallback_api_before_source(text, jsonb) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.fallback_api_before_source(text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_fallback_api(p_op text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; it jsonb; oid text; v_id int; v_m text; v_k text;
begin
  r := clinic_reception.fallback_api_before_source(p_op, p_payload);
  if p_op = 'masa_import' and coalesce((r->>'ok')::boolean, true) and jsonb_typeof(p_payload->'items') = 'array' then
    for it in select value from jsonb_array_elements(p_payload->'items') loop
      if jsonb_typeof(it) <> 'object' or not (it ? 'booking_method_id' or it ? 'booking_method' or it ? 'source_kind') then continue; end if;
      oid := left(nullif(trim(it->>'official_booking_id'), ''), 80);
      if oid is null then continue; end if;
      v_id := case when coalesce(it->>'booking_method_id', '') ~ '^[0-9]{1,6}$' then (it->>'booking_method_id')::int end;
      v_m := left(nullif(trim(it->>'booking_method'), ''), 60);
      v_k := coalesce(clinic_reception.masa_source_kind(v_id),
               case when v_id is null and it->>'source_kind' in ('facebook','doctor_referral','phone','vezeeta','whatsapp','clinic','clinido','akshef','website','social')
                    then it->>'source_kind' end);
      update clinic_reception.masa_bookings set booking_method_id = v_id, booking_method = v_m, source_kind = v_k
       where official_booking_id = oid
         and (booking_method_id, booking_method, source_kind) is distinct from (v_id, v_m, v_k);
    end loop;
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_fallback_api(text, jsonb) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.clinic_reception_fallback_api(text, jsonb) to service_role;
  end if;
end $$;

create function public.clinic_reception_masa_sources(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f date; t date; groups jsonb; rows jsonb; n int;
begin
  perform clinic_reception.access(p_workspace, 'view');
  f := coalesce(nullif(p_payload->>'from', '')::date, clinic_reception.cairo_day(now()));
  t := coalesce(nullif(p_payload->>'to', '')::date, f);
  if t < f or t - f > 62 then raise exception 'اختر فترة حتى ٦٢ يوم'; end if;
  if p_action = 'tags' then
    return jsonb_build_object('tags', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', e.appointment_id,
        'kind', clinic_reception.masa_source_group(m.booking_method_id, m.source_kind), 'method_id', m.booking_method_id, 'method', m.booking_method))
      from clinic_reception.external_bookings e join clinic_reception.masa_bookings m on m.official_booking_id = e.external_id
     where e.source = 'masa' and e.appointment_id is not null and m.workspace_id = p_workspace and e.day between f and t
       and (m.booking_method_id is not null or m.source_kind is not null)), '[]'::jsonb));
  elsif p_action = 'report' then
    select count(*) into n from clinic_reception.masa_bookings m
     where m.workspace_id = p_workspace and m.status = 'active' and clinic_reception.cairo_day(m.starts_at) between f and t;
    select coalesce(jsonb_agg(jsonb_build_object('kind', g.kind, 'count', g.c, 'doctors', g.docs) order by g.c desc, g.kind), '[]'::jsonb) into groups
      from (select clinic_reception.masa_source_group(m.booking_method_id, m.source_kind) kind, count(*) c,
                   case when clinic_reception.masa_source_group(m.booking_method_id, m.source_kind) = 'doctor_referral' then
                     (select coalesce(jsonb_agg(jsonb_build_object('name', d.name, 'count', d.c) order by d.c desc, d.name), '[]'::jsonb)
                        from (select coalesce(case when m2.booking_method_id between 14 and 56 then m2.booking_method end, '') name, count(*) c
                                from clinic_reception.masa_bookings m2
                               where m2.workspace_id = p_workspace and m2.status = 'active' and clinic_reception.cairo_day(m2.starts_at) between f and t
                                 and clinic_reception.masa_source_group(m2.booking_method_id, m2.source_kind) = 'doctor_referral'
                               group by 1) d) end docs
              from clinic_reception.masa_bookings m
             where m.workspace_id = p_workspace and m.status = 'active' and clinic_reception.cairo_day(m.starts_at) between f and t
             group by 1) g;
    select coalesce(jsonb_agg(x order by x->>'starts_at'), '[]'::jsonb) into rows from (
      select jsonb_build_object('id', m.official_booking_id, 'starts_at', m.starts_at, 'patient_name', m.patient_name,
               'doctor_name', pr.name, 'kind', clinic_reception.masa_source_group(m.booking_method_id, m.source_kind),
               'method_id', m.booking_method_id, 'method', m.booking_method) x
        from clinic_reception.masa_bookings m left join clinic_reception.providers pr on pr.id = m.provider_id
       where m.workspace_id = p_workspace and m.status = 'active' and clinic_reception.cairo_day(m.starts_at) between f and t
       order by m.starts_at limit 500) q;
    return jsonb_build_object('from', f, 'to', t, 'total', n, 'groups', groups, 'rows', rows);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_masa_sources(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_masa_sources(uuid, text, jsonb) to authenticated;
revoke all on function clinic_reception.masa_source_kind(int) from public, anon;
revoke all on function clinic_reception.masa_source_group(int, text) from public, anon;
commit;

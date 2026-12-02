-- Live rollback check for 20261201250000_masa_booking_source.sql («مصدر حجوزات ماسا»). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept: no column, no function, no Masa booking. Output is ONE table (step, expected, actual, ok), no patient data.
-- (a) the migration body (between the markers, without begin / commit);
-- (b) masa_import with three TEST items (official ids ZZ-SRC-…, a linked Masa doctor, tomorrow; rolled back):
--     T0 without the new keys → same answer as the previous function (run first and undone), nothing stored;
--     T1 booking_method_id 6 «Vezeeta» → source_kind vezeeta; T2 id 20 «د. اختبار» → id + name kept, no kind (= referral);
-- (c) as Mazen (reception, live member): clinic_reception_masa_sources 'report' for tomorrow → vezeeta ≥ 1 and the referral
--     grouped under «تحويل دكتور» with «د. اختبار»; 'tags' answers; anon / authenticated cannot call masa_import.
begin;
set local lock_timeout = '5s';
select set_config('mbs_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('mbs_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table mbs_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on mbs_live to authenticated; grant usage on sequence mbs_live_n_seq to authenticated;
-- >>> BEGIN migration body: supabase/migrations/20261201250000_masa_booking_source.sql (without begin / commit) <<<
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
-- >>> END migration body <<<

do $$
declare l record; d date := (now() at time zone 'Africa/Cairo')::date + 1; it0 jsonb; it1 jsonb; it2 jsonb; r_old jsonb; r_new jsonb;
  m clinic_reception.masa_bookings%rowtype; mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; rep jsonb; tg jsonb; g jsonb; err text;
begin
  select k.* into l from clinic_reception.masa_doctor_links k join clinic_reception.workspaces w on w.id = k.workspace_id
   where w.mode = 'live' and k.provider_id is not null order by k.masa_doctor_id limit 1;
  if l.masa_doctor_id is null then insert into mbs_live(step, expected, actual, ok) values ('setup linked Masa doctor', 'found', 'none', false); return; end if;
  it0 := jsonb_build_object('official_booking_id', 'ZZ-SRC-T0', 'masa_doctor_id', l.masa_doctor_id, 'appointment_date', d, 'appointment_time', '10:00', 'patient_name', 'تجربة مصدر 0', 'phone', '01000000000');
  it1 := jsonb_build_object('official_booking_id', 'ZZ-SRC-T1', 'masa_doctor_id', l.masa_doctor_id, 'appointment_date', d, 'appointment_time', '10:30', 'patient_name', 'تجربة مصدر 1', 'phone', '01000000001',
           'booking_method_id', 6, 'booking_method', 'Vezeeta', 'source_kind', 'vezeeta');
  it2 := jsonb_build_object('official_booking_id', 'ZZ-SRC-T2', 'masa_doctor_id', l.masa_doctor_id, 'appointment_date', d, 'appointment_time', '11:00', 'patient_name', 'تجربة مصدر 2', 'phone', '01000000002',
           'booking_method_id', 20, 'booking_method', 'د. اختبار');
  -- T0: previous function first (undone), then the new one: same answer
  begin r_old := clinic_reception.fallback_api_before_source('masa_import', jsonb_build_object('items', jsonb_build_array(it0))); raise exception 'mbs-undo';
  exception when others then if sqlerrm <> 'mbs-undo' then r_old := jsonb_build_object('error', sqlerrm); end if; end;
  r_new := public.clinic_reception_fallback_api('masa_import', jsonb_build_object('items', jsonb_build_array(it0)));
  select * into m from clinic_reception.masa_bookings where official_booking_id = 'ZZ-SRC-T0';
  insert into mbs_live(step, expected, actual, ok) values ('T0 import without the new keys = previous answer', r_old::text, r_new::text, r_old = r_new and r_new->>'ok' = 'true'),
    ('T0 stored, no source', 'row · null/null/null', coalesce(m.official_booking_id, 'no row') || ' · ' || coalesce(m.booking_method_id::text, 'null') || '/' || coalesce(m.booking_method, 'null') || '/' || coalesce(m.source_kind, 'null'),
     m.official_booking_id is not null and m.booking_method_id is null and m.booking_method is null and m.source_kind is null);
  r_new := public.clinic_reception_fallback_api('masa_import', jsonb_build_object('items', jsonb_build_array(it1, it2)));
  select * into m from clinic_reception.masa_bookings where official_booking_id = 'ZZ-SRC-T1';
  insert into mbs_live(step, expected, actual, ok) values ('T1 id 6 → فيزيتا', '6 / Vezeeta / vezeeta', coalesce(m.booking_method_id::text, 'null') || ' / ' || coalesce(m.booking_method, 'null') || ' / ' || coalesce(m.source_kind, 'null'),
    m.booking_method_id = 6 and m.booking_method = 'Vezeeta' and m.source_kind = 'vezeeta');
  select * into m from clinic_reception.masa_bookings where official_booking_id = 'ZZ-SRC-T2';
  insert into mbs_live(step, expected, actual, ok) values ('T2 id 20 → تحويل + اسم الدكتور', '20 / د. اختبار / null → doctor_referral',
    coalesce(m.booking_method_id::text, 'null') || ' / ' || coalesce(m.booking_method, 'null') || ' / ' || coalesce(m.source_kind, 'null') || ' → ' || clinic_reception.masa_source_group(m.booking_method_id, m.source_kind),
    m.booking_method_id = 20 and m.booking_method = 'د. اختبار' and m.source_kind is null and clinic_reception.masa_source_group(m.booking_method_id, m.source_kind) = 'doctor_referral');
  -- T3: the same booking re-imported without the keys keeps its source
  perform public.clinic_reception_fallback_api('masa_import', jsonb_build_object('items', jsonb_build_array(it1 - 'booking_method_id' - 'booking_method' - 'source_kind')));
  select * into m from clinic_reception.masa_bookings where official_booking_id = 'ZZ-SRC-T1';
  insert into mbs_live(step, expected, actual, ok) values ('T3 later import without keys keeps the source', 'vezeeta', coalesce(m.source_kind, 'null'), m.source_kind = 'vezeeta');
  -- as Mazen (reception member of the live workspace)
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    rep := public.clinic_reception_masa_sources(l.workspace_id, 'report', jsonb_build_object('from', d, 'to', d));
    tg := public.clinic_reception_masa_sources(l.workspace_id, 'tags', jsonb_build_object('from', d - 14, 'to', d + 40)); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into mbs_live(step, expected, actual, ok) values ('R1 Mazen opens «حسب المصدر» (report + tags)', 'ok', err || ' · total ' || coalesce(rep->>'total', '?') || ' · tags ' || coalesce(jsonb_array_length(tg->'tags')::text, '?'), err = 'ok');
  select x into g from jsonb_array_elements(coalesce(rep->'groups', '[]')) x where x->>'kind' = 'vezeeta';
  insert into mbs_live(step, expected, actual, ok) values ('R2 report: فيزيتا counted', '≥ 1', coalesce(g->>'count', '0'), coalesce((g->>'count')::int, 0) >= 1);
  select x into g from jsonb_array_elements(coalesce(rep->'groups', '[]')) x where x->>'kind' = 'doctor_referral';
  insert into mbs_live(step, expected, actual, ok) values ('R3 report: «تحويل دكتور» → د. اختبار', 'د. اختبار listed', coalesce((g->'doctors')::text, 'none'),
    exists (select 1 from jsonb_array_elements(coalesce(g->'doctors', '[]')) y where y->>'name' = 'د. اختبار'));
  insert into mbs_live(step, expected, actual, ok) values ('R4 report rows: test bookings listed with their kind', 'T1 vezeeta · T2 doctor_referral',
    (select string_agg(x->>'id' || ' ' || (x->>'kind'), ' · ' order by x->>'id') from jsonb_array_elements(coalesce(rep->'rows', '[]')) x where x->>'id' like 'ZZ-SRC-T%'),
    exists (select 1 from jsonb_array_elements(rep->'rows') x where x->>'id' = 'ZZ-SRC-T1' and x->>'kind' = 'vezeeta')
      and exists (select 1 from jsonb_array_elements(rep->'rows') x where x->>'id' = 'ZZ-SRC-T2' and x->>'kind' = 'doctor_referral'));
  insert into mbs_live(step, expected, actual, ok) values
    ('P1 masa_import not callable by anon / authenticated', 'f / f', has_function_privilege('anon', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute')::text || ' / ' || has_function_privilege('authenticated', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute')::text,
      not has_function_privilege('anon', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute')),
    ('P2 masa_import callable by service_role (the agent)', 't', has_function_privilege('service_role', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute')::text, has_function_privilege('service_role', 'public.clinic_reception_fallback_api(text,jsonb)', 'execute')),
    ('P3 «حسب المصدر» not callable by anon', 'f', has_function_privilege('anon', 'public.clinic_reception_masa_sources(uuid,text,jsonb)', 'execute')::text, not has_function_privilege('anon', 'public.clinic_reception_masa_sources(uuid,text,jsonb)', 'execute'));
end $$;
select step, expected, actual, ok from mbs_live order by n;
rollback;

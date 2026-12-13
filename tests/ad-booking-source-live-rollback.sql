-- Live dry-run of 20261213950000_ad_booking_source.sql (booking source «إعلان» + ad code + «اعمل ليد من الحجز»).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. Output: ONE table, ids/codes only (no names, no phones printed).
-- Every call runs AS A PLAIN reception account, with the real 'book' command, on the live workspace, with a test mobile.
--   X1 source 'ad' without a code → refused «اكتب كود الإعلان» (hint ad_code_required), no appointment
--   A1 source 'ad' + a REAL campaign code from meta_ads_daily, no lead → booked, ad_code_bookings matched, attribution has the campaign, no lead
--   A2 same + make_lead → booked, ONE lead (source clinic, acquisition ad, campaign set), booking linked (attributions.lead_id), lead «تم الحجز»
--   A3 a second booking, same patient/mobile + make_lead → the SAME lead (no duplicate)
--   A4 source 'ad' + a code that matches nothing → booked anyway, matched=false («كود غير معروف»)
--   A5 same token again → the same answer, still one ad_code_bookings row
--   A6 ads_code_bookings() as a page manager → counts the matched ones per campaign
--   A7 a booking with source 'phone' is untouched (no ad_code_bookings row)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «مصدر الحجز: إعلان» (owner 2026-12-13 via main chat 9: «في مصدر الحجز أضف خيار إعلان … خانة اكتب كود الإعلان … يرتبط الحجز أوتوماتيك بالإعلان …
-- و«اعمل ليد من الحجز» … احسب حجوزات بكود إعلان حتى لو من غير ليد»).
--   1) public.clinic_reception_command (rename-wrap; previous kept as clinic_reception.command_before_ad_source): a 'book' / 'walk_in' whose
--      payload.source = 'ad' needs payload.ad_code (refused «اكتب كود الإعلان» otherwise). The inner function gets the payload WITHOUT ad_code /
--      make_lead (so its idempotency, validation and result are exactly as before). After it succeeds the booking is recorded in
--      clinic_reception.ad_code_bookings and — when the code matches — in clinic_reception.attributions (campaign_id / ad_id, evidence 'patient':
--      an «إفادة استقبال», NOT verified tracking). A code that matches nothing NEVER blocks the booking: it is kept as «كود غير معروف».
--   2) «اعمل ليد من الحجز» (payload.make_lead): ONE open lead per normalized phone (same rule as ingest_lead: open lead of the last 30 days is
--      reused and only its missing ad ids are filled; otherwise a lead is created, source 'clinic', acquisition 'ad'). The booking is linked to it
--      through attributions.lead_id (the existing trigger sets the lead «تم الحجز»). A failure here is swallowed and audited — the booking stays.
--   3) Matching (clinic_reception.ad_code_match): normalized (upper-case, Arabic digits → Latin, spaces/underscores dropped) and EXACT — against the
--      campaign code inside the campaign name (PHY1 / LZF1-F / DEN1, the same rule as render-adsroi.js) or against an ad name, over the last 180
--      days of public.meta_ads_daily. More than one campaign with that code → the one that spent last, flagged ambiguous.
--   4) public.ads_code_bookings(p_from, p_to) — READ-ONLY, per campaign: bookings typed with an ad code (matched / unknown, with a lead / without).
--      Same access as the ads screens (page_manager, approver, general_manager, super_admin); money is not in it. It is shown NEXT TO the
--      existing lead-based booking count, which is not changed.
-- Nothing removed. Rollback: supabase/rollbacks/20261213950000_ad_booking_source.rollback.sql
-- Live dry-run (rolled back): tests/ad-booking-source-live-rollback.sql

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then raise exception 'clinic_reception_command مش موجود'; end if;
  if to_regclass('clinic_reception.attributions') is null or to_regclass('public.meta_ads_daily') is null or to_regclass('public.leads') is null then
    raise exception 'مكونات الحجز / الإعلانات غير موجودة'; end if;
  if to_regprocedure('public.normalize_phone_eg(text)') is null then raise exception 'normalize_phone_eg مش موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_ad_source(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- 1) the record of an ad-coded booking ----------
create table clinic_reception.ad_code_bookings(
  appointment_id uuid primary key references clinic_reception.appointments(id),
  workspace_id   uuid not null references clinic_reception.workspaces(id),
  code_typed     text not null,
  code_norm      text not null,
  matched        boolean not null,
  ambiguous      boolean not null default false,
  campaign_id    text,
  campaign_name  text,
  ad_id          text,
  lead_id        uuid,
  lead_wanted    boolean not null default false,
  lead_error     text,
  created_by     uuid references public.admins(id),
  created_at     timestamptz not null default now()
);
create index ad_code_bookings_campaign on clinic_reception.ad_code_bookings(campaign_id, created_at);
alter table clinic_reception.ad_code_bookings enable row level security;  -- no policies: read only through the SECURITY DEFINER functions below
revoke all on clinic_reception.ad_code_bookings from public, anon, authenticated;

-- ---------- 2) the code → campaign / ad matcher ----------
create function clinic_reception.ad_code_norm(p text) returns text language sql immutable as $$
  select upper(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '[\s_]+', '', 'g'))
$$;

create function clinic_reception.ad_code_match(p_code text)
returns table(matched boolean, ambiguous boolean, campaign_id text, campaign_name text, ad_id text)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n text := clinic_reception.ad_code_norm(p_code); c record; k int;
begin
  if n = '' then return query select false, false, null::text, null::text, null::text; return; end if;
  -- (a) the campaign code inside the campaign name: «PHY1», «LZF1-F», «DEN1» (render-adsroi.js CODE_RE)
  select count(distinct x.campaign_id) into k from (
    select distinct on (d.campaign_id) d.campaign_id, d.campaign_name, d.day from public.meta_ads_daily d
     where d.campaign_id is not null and d.day >= current_date - 180 order by d.campaign_id, d.day desc) x
   where clinic_reception.ad_code_norm(substring(upper(coalesce(x.campaign_name, '')) from '(?:^|[\s|])([A-Z]{2,4}[0-9](?:-[A-Z])?)(?=$|[\s|])')) = n;
  if k > 0 then
    select x.campaign_id, x.campaign_name into c from (
      select distinct on (d.campaign_id) d.campaign_id, d.campaign_name, d.day from public.meta_ads_daily d
       where d.campaign_id is not null and d.day >= current_date - 180 order by d.campaign_id, d.day desc) x
     where clinic_reception.ad_code_norm(substring(upper(coalesce(x.campaign_name, '')) from '(?:^|[\s|])([A-Z]{2,4}[0-9](?:-[A-Z])?)(?=$|[\s|])')) = n
     order by x.day desc limit 1;
    return query select true, k > 1, c.campaign_id, c.campaign_name, null::text; return;
  end if;
  -- (b) a whole ad name typed
  select d.ad_id, d.campaign_id, d.campaign_name into c from public.meta_ads_daily d
   where d.day >= current_date - 180 and clinic_reception.ad_code_norm(d.ad_name) = n order by d.day desc limit 1;
  if found then return query select true, false, c.campaign_id, c.campaign_name, c.ad_id; return; end if;
  return query select false, false, null::text, null::text, null::text;
end $$;
revoke all on function clinic_reception.ad_code_norm(text), clinic_reception.ad_code_match(text) from public, anon, authenticated;

-- ---------- 3) record the booking (+ the lead when asked) ----------
create function clinic_reception.ad_code_record(p_workspace uuid, p_appointment uuid, p_code text, p_make_lead boolean)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); m record; rp record; l uuid; ph text; live boolean; err text; lead_new boolean := false;
begin
  select * into m from clinic_reception.ad_code_match(p_code);
  insert into clinic_reception.ad_code_bookings(appointment_id, workspace_id, code_typed, code_norm, matched, ambiguous, campaign_id, campaign_name, ad_id, lead_wanted, created_by)
    values (p_appointment, p_workspace, left(btrim(p_code), 80), clinic_reception.ad_code_norm(p_code), coalesce(m.matched, false), coalesce(m.ambiguous, false),
            m.campaign_id, m.campaign_name, m.ad_id, p_make_lead, me)
    on conflict (appointment_id) do nothing;
  if not found then  -- a retry of the same booking: nothing more to do
    return jsonb_build_object('matched', coalesce(m.matched, false), 'repeat', true);
  end if;
  select exists(select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live') into live;
  if coalesce(m.matched, false) then
    insert into clinic_reception.attributions(appointment_id, workspace_id, source, evidence, campaign_id, ad_id, notes, created_by, snapshot)
      values (p_appointment, p_workspace, 'ad', 'patient', m.campaign_id, m.ad_id,
              'كود إعلان كتبه الاستقبال: ' || left(btrim(p_code), 80) || ' — إفادة استقبال مش تتبع مؤكد', me,
              jsonb_build_object('ad_code', left(btrim(p_code), 80), 'campaign_name', m.campaign_name, 'ambiguous', coalesce(m.ambiguous, false)))
      on conflict (appointment_id) do nothing;
  end if;
  if p_make_lead and live then
    begin
      select p.patient_id as archive_id, p.name, p.phone into rp from clinic_reception.appointments a
        join clinic_reception.patients p on p.id = a.patient_id where a.id = p_appointment;
      ph := public.normalize_phone_eg(rp.phone);
      if ph is not null then
        select x.id into l from public.leads x where x.phone_normalized = ph
           and x.current_status not in ('service_done', 'rejected', 'no_response', 'invalid_number') and x.received_at > now() - interval '30 days'
         order by x.received_at desc limit 1;
      end if;
      if l is not null then
        update public.leads set meta_ad_id = coalesce(meta_ad_id, m.ad_id), meta_campaign_id = coalesce(meta_campaign_id, m.campaign_id),
               acquisition_type = coalesce(acquisition_type, 'ad') where id = l;
      else
        insert into public.leads(customer_name, phone_raw, phone_normalized, source, message_text, received_at, received_by, current_status,
                                 acquisition_type, meta_ad_id, meta_campaign_id, patient_id, patient_type)
          values (coalesce(nullif(btrim(rp.name), ''), 'عميل جديد'), rp.phone, ph, 'clinic', 'اتعمل من حجز بكود إعلان: ' || left(btrim(p_code), 80), now(), me, 'new',
                  'ad', m.ad_id, m.campaign_id, rp.archive_id, case when rp.archive_id is not null then 'existing' end)
          returning id into l;
        lead_new := true;
      end if;
      -- link the booking to the lead (the existing trigger marks the lead «تم الحجز»)
      insert into clinic_reception.attributions(appointment_id, workspace_id, lead_id, source, evidence, campaign_id, ad_id, notes, created_by, snapshot)
        values (p_appointment, p_workspace, l, 'ad', case when coalesce(m.matched, false) then 'patient' else 'unknown' end, m.campaign_id, m.ad_id,
                case when coalesce(m.matched, false) then 'كود إعلان كتبه الاستقبال: ' || left(btrim(p_code), 80) || ' — إفادة استقبال مش تتبع مؤكد'
                     else 'كود غير معروف: ' || left(btrim(p_code), 80) end, me, jsonb_build_object('ad_code', left(btrim(p_code), 80)))
        on conflict (appointment_id) do update set lead_id = excluded.lead_id;
      update clinic_reception.ad_code_bookings set lead_id = l where appointment_id = p_appointment;
    exception when others then
      err := left(sqlerrm, 200);
      update clinic_reception.ad_code_bookings set lead_error = err where appointment_id = p_appointment;  -- the booking is never blocked
      l := null;
    end;
  end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'ad_code_booking', p_appointment, jsonb_build_object('matched', coalesce(m.matched, false), 'ambiguous', coalesce(m.ambiguous, false),
            'lead', l is not null, 'lead_new', lead_new, 'lead_error', err));
  return jsonb_build_object('matched', coalesce(m.matched, false), 'ambiguous', coalesce(m.ambiguous, false), 'campaign_name', m.campaign_name,
                            'lead_id', l, 'lead_new', lead_new, 'lead_error', err);
end $$;
revoke all on function clinic_reception.ad_code_record(uuid, uuid, text, boolean) from public, anon, authenticated;

-- ---------- 4) the command wrapper ----------
alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_ad_source;
alter function public.command_before_ad_source(uuid, text, jsonb, uuid) set schema clinic_reception;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare code text; mk boolean; clean jsonb := p_payload; out jsonb; rec jsonb;
begin
  if p_action in ('book', 'walk_in') and jsonb_typeof(p_payload) = 'object' and (p_payload ? 'ad_code' or p_payload ? 'make_lead' or p_payload->>'source' = 'ad') then
    clean := p_payload - 'ad_code' - 'make_lead';
    if p_payload->>'source' = 'ad' then
      code := nullif(btrim(coalesce(p_payload->>'ad_code', '')), '');
      if code is null then raise exception 'اكتب كود الإعلان — الكود اللي المالك بعته للاستقبال' using hint = 'ad_code_required'; end if;
      if char_length(code) > 80 then raise exception 'كود الإعلان طويل — راجعه'; end if;
      mk := lower(coalesce(p_payload->>'make_lead', '')) in ('on', 'true', '1', 't', 'yes');
    end if;
  end if;
  out := clinic_reception.command_before_ad_source(p_workspace, p_action, clean, p_token);
  if code is not null and jsonb_typeof(out) = 'object' and out ? 'id' then
    begin
      rec := clinic_reception.ad_code_record(p_workspace, (out->>'id')::uuid, code, coalesce(mk, false));
      out := out || jsonb_build_object('ad_code', rec);
    exception when others then null;  -- the booking is already made; recording the code never undoes it
    end;
  end if;
  return out;
end $$;
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.command_before_ad_source(uuid,text,jsonb,uuid)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_command(uuid,text,jsonb,uuid) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.command_before_ad_source(uuid,text,jsonb,uuid) from public, anon, authenticated';
end $$;

-- ---------- 5) READ-ONLY: ad-coded bookings per campaign ----------
create function public.ads_code_bookings(p_from date default null, p_to date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f date := coalesce(p_from, current_date - 30); t date := coalesce(p_to, current_date); r jsonb;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('page_manager') or public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الأرقام دي لموظف الصفحات والمعتمد والمدير العام ومدير النظام' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'total', (select count(*) from clinic_reception.ad_code_bookings b where (b.created_at at time zone 'Africa/Cairo')::date between f and t),
    'unknown', (select count(*) from clinic_reception.ad_code_bookings b where not b.matched and (b.created_at at time zone 'Africa/Cairo')::date between f and t),
    'with_lead', (select count(*) from clinic_reception.ad_code_bookings b where b.lead_id is not null and (b.created_at at time zone 'Africa/Cairo')::date between f and t),
    'campaigns', coalesce((select jsonb_agg(to_jsonb(x) order by x.bookings desc) from (
        select b.campaign_id, max(b.campaign_name) campaign_name, count(*) bookings, count(*) filter (where b.lead_id is not null) with_lead,
               count(*) filter (where a.status in ('arrived', 'completed')) attended
          from clinic_reception.ad_code_bookings b join clinic_reception.appointments a on a.id = b.appointment_id
         where b.matched and (b.created_at at time zone 'Africa/Cairo')::date between f and t group by b.campaign_id) x), '[]'::jsonb),
    'unknown_codes', coalesce((select jsonb_agg(to_jsonb(y) order by y.n desc) from (
        select b.code_typed, count(*) n from clinic_reception.ad_code_bookings b
         where not b.matched and (b.created_at at time zone 'Africa/Cairo')::date between f and t group by b.code_typed limit 20) y), '[]'::jsonb))
  into r;
  return r;
end $$;
revoke all on function public.ads_code_bookings(date, date) from public, anon;
grant execute on function public.ads_code_bookings(date, date) to authenticated;

-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
-- FIXTURE (all inside this rolled-back transaction): the n-th booking slot is on its OWN day (31, 32, … days ahead) so the same patient / service never collides (duplicate-booking guard), so it can never collide with a real booking
-- (same patient / same service / same doctor within minutes); the patient is a throwaway reception patient and the doctor gets a temporary availability window that day
create function pg_temp.slot(nth int) returns timestamptz language sql as $$
  select ((((now() at time zone 'Africa/Cairo')::date + 30 + nth)::timestamp) + interval '10 hours') at time zone 'Africa/Cairo' $$;
grant all on function pg_temp.slot(int) to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; sa_uid uuid; code text; cid text; pat uuid; prov uuid; svc uuid; mins int; g timestamptz; gk timestamptz;
  r jsonb; r2 jsonb; r3 jsonb; r4 jsonb; r5 jsonb; err text; k uuid := gen_random_uuid(); l1 uuid; l2 uuid; sm jsonb; n0 int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into sa_uid from public.admins where active and role = 'super_admin' and user_id is not null order by created_at limit 1;
  if ws is null or rec_uid is null or sa_uid is null then raise exception 'dry-run: no live workspace / plain reception / super admin'; end if;
  select substring(upper(d.campaign_name) from '(?:^|[\s|])([A-Z]{2,4}[0-9](?:-[A-Z])?)(?=$|[\s|])'), d.campaign_id into code, cid
    from public.meta_ads_daily d where d.day >= current_date - 150 and d.campaign_name ~ '(^|[\s|])[A-Z]{2,4}[0-9](-[A-Z])?($|[\s|])' order by d.day desc limit 1;
  if code is null then raise exception 'dry-run: no campaign code in meta_ads_daily'; end if;
  -- a throwaway patient (never a real one) with a test mobile no real lead can have
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'ADT-' || substr(md5(random()::text), 1, 8), 'مريض اختبار تراجع', '01099999991', rec_id) returning id into pat;
  -- a real doctor + service, picked only if the doctor has NO booking around the fixture day
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) into prov, svc, mins
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = a.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at >= pg_temp.slot(1) - interval '1 day' and x.starts_at < pg_temp.slot(6) + interval '1 day')
   order by a.created_at desc limit 1;
  if pat is null or prov is null then raise exception 'dry-run: no free doctor / service for the fixture day'; end if;
  insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at, source)
    select ws, prov, pg_temp.slot(i) - interval '1 hour', pg_temp.slot(i) + interval '8 hours', 'manual' from generate_series(1, 6) i;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  -- X1 no code
  g := pg_temp.slot(1);
  set local role authenticated;
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', g, 'source', 'ad', 'same_day_ok', true), gen_random_uuid()); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('X1 source ad, no code', 'refused «اكتب كود الإعلان»', err, err like 'اكتب كود الإعلان%');

  -- A1 real code, no lead
  g := pg_temp.slot(2);
  set local role authenticated;
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', g, 'source', 'ad', 'ad_code', lower(code) || ' ', 'same_day_ok', true), gen_random_uuid()); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A1 code ' || code || ' no lead', 'booked, matched, attribution has the campaign, no lead',
    coalesce(err, 'ok') || ' / matched=' || coalesce((select matched::text from clinic_reception.ad_code_bookings where appointment_id = (r->>'id')::uuid), 'none')
      || ' / attr_campaign_ok=' || coalesce((select (campaign_id = cid)::text from clinic_reception.attributions where appointment_id = (r->>'id')::uuid), 'none')
      || ' / lead=' || coalesce((select lead_id::text from clinic_reception.ad_code_bookings where appointment_id = (r->>'id')::uuid), 'null'),
    err is null and r ? 'id' and (select matched and lead_id is null from clinic_reception.ad_code_bookings where appointment_id = (r->>'id')::uuid)
      and (select campaign_id = cid from clinic_reception.attributions where appointment_id = (r->>'id')::uuid)
      and (select source from clinic_reception.appointments where id = (r->>'id')::uuid) = 'ad');

  -- A2 make_lead
  g := pg_temp.slot(3); gk := g;  -- A5 retries exactly this call
  set local role authenticated;
  begin r2 := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', g, 'source', 'ad', 'ad_code', code, 'make_lead', 'on', 'same_day_ok', true), k); err := null;
  exception when others then r2 := null; err := sqlerrm; end;
  reset role;
  select lead_id into l1 from clinic_reception.ad_code_bookings where appointment_id = (r2->>'id')::uuid;
  insert into dry values ('A2 make_lead', 'one lead: source clinic, acquisition ad, campaign set, booking linked, lead booked',
    coalesce(err, 'ok') || ' / lead=' || (l1 is not null) || ' / lead_error=' || coalesce((select lead_error from clinic_reception.ad_code_bookings where appointment_id = (r2->>'id')::uuid), 'none'),
    err is null and l1 is not null
      and exists (select 1 from public.leads l where l.id = l1 and l.acquisition_type = 'ad' and l.meta_campaign_id = cid and l.current_status = 'booked_on_system')
      and exists (select 1 from clinic_reception.attributions a where a.appointment_id = (r2->>'id')::uuid and a.lead_id = l1));

  -- A3 second booking, same mobile → same lead
  g := pg_temp.slot(4);
  set local role authenticated;
  begin r3 := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', g, 'source', 'ad', 'ad_code', code, 'make_lead', 'on', 'same_day_ok', true), gen_random_uuid()); err := null;
  exception when others then r3 := null; err := sqlerrm; end;
  reset role;
  select lead_id into l2 from clinic_reception.ad_code_bookings where appointment_id = (r3->>'id')::uuid;
  insert into dry values ('A3 second booking, same mobile', 'the SAME lead, no duplicate', coalesce(err, 'ok') || ' / same=' || coalesce((l1 = l2)::text, 'none'),
    err is null and l1 is not null and l1 = l2);

  -- A4 unknown code never blocks
  g := pg_temp.slot(5);
  set local role authenticated;
  begin r4 := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', g, 'source', 'ad', 'ad_code', 'ZZZ9-Q', 'same_day_ok', true), gen_random_uuid()); err := null;
  exception when others then r4 := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A4 unknown code', 'booked anyway, matched=false', coalesce(err, 'ok') || ' / matched=' || coalesce((select matched::text from clinic_reception.ad_code_bookings where appointment_id = (r4->>'id')::uuid), 'none'),
    err is null and r4 ? 'id' and exists (select 1 from clinic_reception.ad_code_bookings where appointment_id = (r4->>'id')::uuid and not matched));

  -- A5 same token again
  set local role authenticated;
  begin r5 := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', prov, 'service_id', svc, 'starts_at', gk, 'source', 'ad', 'ad_code', code, 'make_lead', 'on', 'same_day_ok', true), k); err := null;
  exception when others then r5 := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A5 retry with the A2 token', 'the same booking, one row', coalesce(err, 'ok') || ' / rows=' || (select count(*) from clinic_reception.ad_code_bookings where appointment_id = (r2->>'id')::uuid),
    err is null and r5->>'id' = r2->>'id' and (select count(*) from clinic_reception.ad_code_bookings where appointment_id = (r2->>'id')::uuid) = 1);

  -- A6 read-only counts as a super admin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  set local role authenticated;
  begin sm := public.ads_code_bookings(current_date - 1, current_date + 1); err := null; exception when others then sm := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A6 ads_code_bookings', 'total >= 4, unknown >= 1, campaign row present', coalesce(err, 'total=' || (sm->>'total') || ' unknown=' || (sm->>'unknown')),
    err is null and (sm->>'total')::int >= 4 and (sm->>'unknown')::int >= 1 and exists (select 1 from jsonb_array_elements(sm->'campaigns') c where c->>'campaign_id' = cid));
end $t$;
select * from dry;
rollback;

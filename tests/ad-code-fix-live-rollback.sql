-- Live dry-run of 20261214320000_ad_code_fix.sql (edit the ad code after booking + add «إعلان»/code to OLD bookings). NEEDS 20261214310000 (ad_booking_source) applied first.
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. ISOLATED FIXTURE: a throwaway doctor + service (copies of real rows with new ids) and throwaway
-- patients created inside the transaction; the test bookings are inserted directly (like the booking screen would) on far-apart days — it never touches a real booking.
-- Every call runs AS the real role (set local role authenticated + jwt sub). Output: ONE table, ids / counts only (no names, no mobiles printed).
--   P1 reception: list shows the last-7-days bookings only; the 40-day-old one is not listed
--   P2 apply without a preview → refused (hint preview_required); preview writes nothing
--   P3 preview + apply of ONE recent booking → source 'ad', ad_code_bookings, attribution; the same call again → skipped (nothing changes); a token works once
--   P4 reception on the 10-day-old booking → skipped «أقدم من 7 أيام»; reception on two bookings → refused (bulk is for the managers)
--   P5 a vezeeta / doctor_referral / cancelled booking → skipped, source untouched
--   P6 a wrong code corrected later → matched false then true, the campaign link follows, history has the rows
--   B1 general manager bulk over the old + 40-day-old bookings (lead mode none) → 2 changed, no lead created
--   B2 lead_mode 'create' over 2 bookings → refused; 'link' with an open lead of the same mobile → linked, lead count unchanged
--   B3 single 'create' for a mobile with no open lead → exactly ONE new lead; editing the code again → no second lead
--   B4 appointments' money / invoice columns are not part of the function (only source changed on the touched bookings)
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.ad_code_bookings') is null then raise exception 'طبّق 20261214310000 (ad_booking_source) الأول'; end if; end $$;
-- >>> BEGIN migration body <<<
-- «تعديل كود الإعلان على الحجوزات + إضافة «إعلان» وكود لحجز قديم» (owner 2026-12-13, typed «موافق» via main chat 9).
-- Builds on 20261214310000 (ad_code_bookings / ad_code_match / ad_code_norm). ONE public function + two private tables; no existing object changes.
--   public.clinic_reception_ad_code_fix(p_workspace uuid, p_action text, p_payload jsonb)  (p_workspace null → the live workspace)
--     'list'    {from?, to?, q?, source?, no_code?, limit?≤500}   → bookings (never cancelled / no-show) with patient / doctor / service / source / typed code / lead
--     'preview' {appointment_ids[], code, lead_mode?}              → what apply WOULD do, per booking, nothing written; returns a one-time token (15 min)
--     'apply'   {appointment_ids[], code, lead_mode?, reason, token} → needs the token of the SAME ids + code + lead_mode from the SAME person (mandatory preview)
--     'history' {appointment_id}                                   → the changes made to one booking
--   Who: reception (book access) — ONE booking at a time and only bookings dated in the last 7 days (Cairo, future days included); general_manager /
--   super_admin — any date and BULK (≤ 200 bookings per apply). Every apply needs a reason (≥ 3 chars) and is logged (clinic_reception.ad_code_changes + audit).
--   What it changes: appointments.source → 'ad' (only that column), clinic_reception.ad_code_bookings (the typed code + the match), clinic_reception.attributions
--   (campaign_id / ad_id; never lead_id of an existing link). Invoices, payments, doctor fees, journals: untouched (same guarantee as «تصحيح المصدر»).
--   Refused per booking (skipped, the rest go on): cancelled / no-show; a source that carries accounting rules (vezeeta / akshef / clinidu / kafaret /
--   doctor_referral / own_patient or any unlisted value → use «تصحيح المصدر»); reception on a booking older than 7 days; the same code already linked.
--   Leads (lead_mode): 'none' (default, also for old bookings) · 'link' (link to an existing OPEN lead with the same normalized mobile received within 30 days
--   before the booking) · 'create' (single booking only: link, else create ONE lead — source clinic, acquisition ad). A booking that already has a lead keeps it
--   (lead_id is never changed; only its EMPTY meta ids are filled). Repeating the same call changes nothing. Editing never creates a second lead.
-- Rollback: supabase/rollbacks/20261214320000_ad_code_fix.rollback.sql   Live dry-run (rolled back): tests/ad-code-fix-live-rollback.sql
do $$ begin
  if to_regclass('clinic_reception.ad_code_bookings') is null or to_regprocedure('clinic_reception.ad_code_match(text)') is null then raise exception 'طبّق 20261214310000 (مصدر الحجز إعلان) الأول'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'clinic_reception.access مش موجودة'; end if;
  if to_regprocedure('public.clinic_reception_ad_code_fix(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.ad_code_changes(
  id bigint generated always as identity primary key,
  appointment_id uuid not null references clinic_reception.appointments(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  old_source text, new_source text, old_code text, new_code text, old_campaign_id text, new_campaign_id text, old_lead_id uuid, new_lead_id uuid,
  matched boolean, lead_mode text, reason text not null, bulk boolean not null default false,
  changed_by uuid references public.admins(id), changed_at timestamptz not null default now());
create index ad_code_changes_appt on clinic_reception.ad_code_changes(appointment_id, changed_at);
alter table clinic_reception.ad_code_changes enable row level security;
revoke all on clinic_reception.ad_code_changes from public, anon, authenticated;
create table clinic_reception.ad_code_previews(token uuid primary key default gen_random_uuid(), admin_id uuid not null, hash text not null, created_at timestamptz not null default now());
alter table clinic_reception.ad_code_previews enable row level security;
revoke all on clinic_reception.ad_code_previews from public, anon, authenticated;

-- why a booking cannot be changed (null = it can)
create function clinic_reception.ad_code_blocker(p_status text, p_source text, p_starts timestamptz, p_manager boolean) returns text
language sql stable as $$
  select case
    when p_status in ('cancelled', 'no_show') then 'الحجز ملغي'
    when coalesce(p_source, 'unknown') not in ('unknown', 'facebook', 'instagram', 'whatsapp', 'phone', 'walk_in', 'referral', 'website', 'ad') then 'مصدره بيأثر على الحسابات — استخدم «تصحيح المصدر»'
    when not p_manager and (p_starts at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date - 7 then 'أقدم من 7 أيام — للمدير العام ومدير النظام'
    else null end $$;

-- one booking: change it (p_write) or only describe what would happen
create function clinic_reception.ad_code_apply(p_workspace uuid, p_appointment uuid, p_code text, p_lead_mode text, p_reason text, p_manager boolean, p_bulk boolean, p_write boolean)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a record; m record; old record; att record; rp record; blk text; l uuid; lead_act text := 'none'; ph text; same boolean; n text := clinic_reception.ad_code_norm(p_code);
begin
  select ap.id, ap.status, ap.source, ap.starts_at, ap.patient_id into a from clinic_reception.appointments ap where ap.id = p_appointment and ap.workspace_id = p_workspace;
  if not found then return jsonb_build_object('id', p_appointment, 'action', 'skip', 'reason', 'الحجز مش موجود'); end if;
  blk := clinic_reception.ad_code_blocker(a.status, a.source, a.starts_at, p_manager);
  if blk is not null then return jsonb_build_object('id', p_appointment, 'action', 'skip', 'reason', blk); end if;
  select * into m from clinic_reception.ad_code_match(p_code);
  select * into old from clinic_reception.ad_code_bookings where appointment_id = p_appointment;
  select * into att from clinic_reception.attributions where appointment_id = p_appointment;
  select p.patient_id as archive_id, p.name, p.phone into rp from clinic_reception.patients p where p.id = a.patient_id;
  l := att.lead_id;
  if l is not null then lead_act := 'keep';
  elsif p_lead_mode in ('link', 'create') then
    ph := public.normalize_phone_eg(rp.phone);
    if ph is not null then
      select x.id into l from public.leads x where x.phone_normalized = ph and x.current_status not in ('service_done', 'rejected', 'no_response', 'invalid_number')
         and x.received_at <= a.starts_at + interval '1 day' and x.received_at >= a.starts_at - interval '30 days' order by x.received_at desc limit 1;
    end if;
    lead_act := case when l is not null then 'link' when p_lead_mode = 'create' then 'create' else 'none' end;
  end if;
  same := a.source = 'ad' and old.appointment_id is not null and old.code_norm = n and coalesce(old.campaign_id, '') = coalesce(m.campaign_id, '') and lead_act in ('none', 'keep');
  if same then return jsonb_build_object('id', p_appointment, 'action', 'skip', 'reason', 'نفس الكود ومربوط بالفعل', 'matched', coalesce(m.matched, false)); end if;
  if not p_write then
    return jsonb_build_object('id', p_appointment, 'action', 'change', 'lead', lead_act, 'matched', coalesce(m.matched, false), 'old_source', a.source, 'old_code', old.code_typed);
  end if;
  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';
  insert into clinic_reception.ad_code_bookings(appointment_id, workspace_id, code_typed, code_norm, matched, ambiguous, campaign_id, campaign_name, ad_id, lead_wanted, created_by)
    values (p_appointment, p_workspace, left(btrim(p_code), 80), n, coalesce(m.matched, false), coalesce(m.ambiguous, false), m.campaign_id, m.campaign_name, m.ad_id, p_lead_mode <> 'none', me)
    on conflict (appointment_id) do update set code_typed = excluded.code_typed, code_norm = excluded.code_norm, matched = excluded.matched, ambiguous = excluded.ambiguous,
      campaign_id = excluded.campaign_id, campaign_name = excluded.campaign_name, ad_id = excluded.ad_id, lead_wanted = clinic_reception.ad_code_bookings.lead_wanted or excluded.lead_wanted, lead_error = null;
  insert into clinic_reception.attributions(appointment_id, workspace_id, source, evidence, campaign_id, ad_id, notes, created_by, snapshot)
    values (p_appointment, p_workspace, 'ad', case when coalesce(m.matched, false) then 'patient' else 'unknown' end, m.campaign_id, m.ad_id,
            case when coalesce(m.matched, false) then 'كود إعلان اتسجّل من الاستقبال: ' || left(btrim(p_code), 80) || ' — إفادة مش تتبع مؤكد' else 'كود غير معروف: ' || left(btrim(p_code), 80) end, me,
            jsonb_build_object('ad_code', left(btrim(p_code), 80), 'edited', true))
    on conflict (appointment_id) do update set source = 'ad', evidence = excluded.evidence, campaign_id = excluded.campaign_id, ad_id = excluded.ad_id, notes = excluded.notes,
      snapshot = coalesce(clinic_reception.attributions.snapshot, '{}'::jsonb) || jsonb_build_object('ad_code', left(btrim(p_code), 80), 'edited', true);
  if lead_act = 'keep' then
    update public.leads set meta_ad_id = coalesce(meta_ad_id, m.ad_id), meta_campaign_id = coalesce(meta_campaign_id, m.campaign_id), acquisition_type = coalesce(acquisition_type, 'ad') where id = l;
  elsif lead_act = 'link' then
    update public.leads set meta_ad_id = coalesce(meta_ad_id, m.ad_id), meta_campaign_id = coalesce(meta_campaign_id, m.campaign_id), acquisition_type = coalesce(acquisition_type, 'ad') where id = l;
    update clinic_reception.attributions set lead_id = l where appointment_id = p_appointment;
  elsif lead_act = 'create' then
    insert into public.leads(customer_name, phone_raw, phone_normalized, source, message_text, received_at, received_by, current_status, acquisition_type, meta_ad_id, meta_campaign_id, patient_id, patient_type)
      values (coalesce(nullif(btrim(rp.name), ''), 'عميل جديد'), rp.phone, public.normalize_phone_eg(rp.phone), 'clinic', 'اتعمل من تعديل كود إعلان على حجز: ' || left(btrim(p_code), 80), now(), me, 'new', 'ad', m.ad_id, m.campaign_id,
              rp.archive_id, case when rp.archive_id is not null then 'existing' end) returning id into l;
    update clinic_reception.attributions set lead_id = l where appointment_id = p_appointment;
  end if;
  if lead_act in ('link', 'create') then update clinic_reception.ad_code_bookings set lead_id = l where appointment_id = p_appointment; end if;
  insert into clinic_reception.ad_code_changes(appointment_id, workspace_id, old_source, new_source, old_code, new_code, old_campaign_id, new_campaign_id, old_lead_id, new_lead_id, matched, lead_mode, reason, bulk, changed_by)
    values (p_appointment, p_workspace, a.source, 'ad', old.code_typed, left(btrim(p_code), 80), old.campaign_id, m.campaign_id, att.lead_id, l, coalesce(m.matched, false), p_lead_mode, p_reason, p_bulk, me);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'ad_code_fix', p_appointment, jsonb_build_object('old_source', a.source, 'old_code', old.code_typed, 'new_code', left(btrim(p_code), 80), 'matched', coalesce(m.matched, false), 'lead', lead_act, 'bulk', p_bulk, 'reason', p_reason));
  return jsonb_build_object('id', p_appointment, 'action', 'change', 'lead', lead_act, 'matched', coalesce(m.matched, false), 'lead_id', l);
end $$;
revoke all on function clinic_reception.ad_code_blocker(text, text, timestamptz, boolean), clinic_reception.ad_code_apply(uuid, uuid, text, text, text, boolean, boolean, boolean) from public, anon, authenticated;

create function public.clinic_reception_ad_code_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); ws uuid := p_workspace; mgr boolean; ids uuid[]; code text; mode text; reason text; tok uuid; h text; m record; r jsonb; rows jsonb := '[]'::jsonb;
  ch int := 0; sk int := 0; lk int := 0; cr int := 0; q text; lim int; f date; t date; today date := (now() at time zone 'Africa/Cairo')::date; res jsonb; pv clinic_reception.ad_code_previews%rowtype;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if jsonb_typeof(p_payload) is distinct from 'object' then p_payload := '{}'::jsonb; end if;
  if ws is null then select id into ws from clinic_reception.workspaces where mode = 'live' limit 1; end if;
  if ws is null then raise exception 'مساحة الحجز المتصلة غير متاحة'; end if;
  mgr := public.has_role('general_manager') or public.has_role('super_admin');
  if not mgr then perform clinic_reception.access(ws, 'book'); end if;   -- raises when the person has no booking access
  if not exists (select 1 from clinic_reception.workspaces w where w.id = ws and w.mode = 'live') then raise exception 'متاح في المساحة الفعلية بس'; end if;

  if p_action = 'list' then
    lim := least(greatest(coalesce(nullif(p_payload->>'limit', '')::int, 200), 1), 500);
    f := coalesce(nullif(p_payload->>'from', '')::date, today - 7); t := coalesce(nullif(p_payload->>'to', '')::date, today + 30);
    if not mgr and f < today - 7 then f := today - 7; end if;
    q := nullif(btrim(coalesce(p_payload->>'q', '')), '');
    if q is not null and char_length(q) < 2 then raise exception 'اكتب حرفين على الأقل في البحث'; end if;
    select coalesce(jsonb_agg(x order by x.starts_at desc), '[]'::jsonb) into rows from (
      select ap.id as appointment_id, ap.starts_at, ap.status, ap.source, b.code_typed, b.matched, b.campaign_name, b.lead_id is not null as has_lead, p.name as patient, p.file_no, pr.name as doctor, sv.name as service,
             clinic_reception.ad_code_blocker(ap.status, ap.source, ap.starts_at, mgr) as blocked
        from clinic_reception.appointments ap join clinic_reception.patients p on p.id = ap.patient_id
        left join clinic_reception.providers pr on pr.id = ap.provider_id left join clinic_reception.services sv on sv.id = ap.service_id
        left join clinic_reception.ad_code_bookings b on b.appointment_id = ap.id
       where ap.workspace_id = ws and ap.status not in ('cancelled', 'no_show') and (ap.starts_at at time zone 'Africa/Cairo')::date between f and t
         and (nullif(p_payload->>'source', '') is null or ap.source = p_payload->>'source')
         and (not coalesce((p_payload->>'no_code')::boolean, false) or b.appointment_id is null or not b.matched)
         and (q is null or p.name ilike '%' || q || '%' or p.file_no ilike '%' || q || '%' or regexp_replace(coalesce(p.phone, ''), '\D', '', 'g') like '%' || regexp_replace(q, '\D', '', 'g') || '%' and regexp_replace(q, '\D', '', 'g') <> '')
       order by ap.starts_at desc limit lim) x;
    return jsonb_build_object('rows', rows, 'manager', mgr, 'from', f, 'to', t, 'limit', lim);
  end if;

  if p_action = 'history' then
    return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('at', c.changed_at, 'by', ad.name, 'old_source', c.old_source, 'old_code', c.old_code, 'new_code', c.new_code, 'matched', c.matched,
        'lead_mode', c.lead_mode, 'reason', c.reason, 'bulk', c.bulk) order by c.changed_at desc) from clinic_reception.ad_code_changes c left join public.admins ad on ad.id = c.changed_by
        where c.appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and c.workspace_id = ws), '[]'::jsonb));
  end if;

  if p_action not in ('preview', 'apply') then raise exception 'إجراء غير معروف'; end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(p_payload->'appointment_ids', '[]'::jsonb)) x;
  code := nullif(btrim(coalesce(p_payload->>'code', '')), '');
  mode := coalesce(nullif(p_payload->>'lead_mode', ''), 'none');
  if code is null then raise exception 'اكتب كود الإعلان'; end if;
  if char_length(code) > 80 then raise exception 'كود الإعلان طويل — راجعه'; end if;
  if mode not in ('none', 'link', 'create') then raise exception 'اختيار الليد غير صالح'; end if;
  if coalesce(array_length(ids, 1), 0) = 0 then raise exception 'اختار حجز واحد على الأقل'; end if;
  if array_length(ids, 1) > 200 then raise exception 'أقصى عدد 200 حجز في المرة'; end if;
  if array_length(ids, 1) > 1 and not mgr then raise exception 'التعديل على أكتر من حجز للمدير العام ومدير النظام بس' using errcode = '42501'; end if;
  if mode = 'create' and array_length(ids, 1) > 1 then raise exception 'عمل ليد جديد لحجز واحد بس — في الأكتر من حجز اختار «اربط بليد موجود»'; end if;
  h := md5(array_to_string((select array_agg(i::text order by i::text) from unnest(ids) i), ',') || '|' || clinic_reception.ad_code_norm(code) || '|' || mode);

  if p_action = 'preview' then
    delete from clinic_reception.ad_code_previews where created_at < now() - interval '1 day';
    select * into m from clinic_reception.ad_code_match(code);
    for r in select clinic_reception.ad_code_apply(ws, i, code, mode, 'preview', mgr, array_length(ids, 1) > 1, false) from unnest(ids) i loop
      rows := rows || jsonb_build_array(r);
    end loop;
    select count(*) filter (where e->>'action' = 'change'), count(*) filter (where e->>'action' = 'skip'), count(*) filter (where e->>'lead' = 'link' or e->>'lead' = 'keep'), count(*) filter (where e->>'lead' = 'create')
      into ch, sk, lk, cr from jsonb_array_elements(rows) e;
    insert into clinic_reception.ad_code_previews(admin_id, hash) values (me, h) returning token into tok;
    return jsonb_build_object('token', tok, 'matched', coalesce(m.matched, false), 'ambiguous', coalesce(m.ambiguous, false), 'campaign_name', m.campaign_name, 'rows', rows,
      'counts', jsonb_build_object('change', ch, 'skip', sk, 'lead_link', lk, 'lead_create', cr));
  end if;

  -- apply: the mandatory preview
  reason := nullif(btrim(coalesce(p_payload->>'reason', '')), '');
  if reason is null or char_length(reason) < 3 then raise exception 'اكتب السبب (3 حروف على الأقل)'; end if;
  begin tok := nullif(p_payload->>'token', '')::uuid; exception when others then tok := null; end;
  select * into pv from clinic_reception.ad_code_previews where token = tok and admin_id = me and hash = h and created_at > now() - interval '15 minutes';
  if not found then raise exception 'اعمل المعاينة الأول (نفس الحجوزات ونفس الكود) وبعدين نفّذ' using hint = 'preview_required'; end if;
  delete from clinic_reception.ad_code_previews where token = tok;
  for r in select clinic_reception.ad_code_apply(ws, i, code, mode, reason, mgr, array_length(ids, 1) > 1, true) from unnest(ids) i loop
    rows := rows || jsonb_build_array(r);
  end loop;
  select count(*) filter (where e->>'action' = 'change'), count(*) filter (where e->>'action' = 'skip'), count(*) filter (where e->>'lead' in ('link', 'keep')), count(*) filter (where e->>'lead' = 'create')
    into ch, sk, lk, cr from jsonb_array_elements(rows) e;
  return jsonb_build_object('rows', rows, 'counts', jsonb_build_object('change', ch, 'skip', sk, 'lead_link', lk, 'lead_create', cr));
end $$;
revoke all on function public.clinic_reception_ad_code_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_ad_code_fix(uuid, text, jsonb) to authenticated;

-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; gm_uid uuid; code text; cid text; prov uuid := gen_random_uuid(); svc uuid := gen_random_uuid(); pat uuid; pat2 uuid; ph text := '01099999971'; ph2 text := '01099999972';
  a_recent uuid; a_old uuid; a_old2 uuid; a_plat uuid; a_ref uuid; a_canc uuid; a_far uuid; r jsonb; p jsonb; err text; n_leads int; n_leads2 int; lid uuid; d0 timestamptz := date_trunc('day', now()) + interval '10 hours';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select user_id into gm_uid from public.admins where active and role in ('general_manager', 'super_admin') and user_id is not null order by created_at limit 1;
  if ws is null or rec_uid is null or gm_uid is null then raise exception 'dry-run: no live workspace / plain reception / manager'; end if;
  select substring(upper(d.campaign_name) from '(?:^|[\s|])([A-Z]{2,4}[0-9](?:-[A-Z])?)(?=$|[\s|])'), d.campaign_id into code, cid
    from public.meta_ads_daily d where d.day >= current_date - 150 and d.campaign_name ~ '(^|[\s|])[A-Z]{2,4}[0-9](-[A-Z])?($|[\s|])' order by d.day desc limit 1;
  if code is null then raise exception 'dry-run: no campaign code in meta_ads_daily'; end if;
  -- FIXTURE: throwaway doctor / service (copies of real rows, new ids) + two throwaway patients
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(x) || jsonb_build_object('id', prov, 'name', 'د. اختبار حي ADFIX'))).* from clinic_reception.providers x where x.workspace_id = ws limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(x) || jsonb_build_object('id', svc, 'code', 'ADFIX-' || substr(md5(random()::text), 1, 6), 'name', 'خدمة اختبار ADFIX'))).* from clinic_reception.services x where x.workspace_id = ws limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ADF-' || substr(md5(random()::text), 1, 8), 'مريض اختبار تراجع', ph, rec_id) returning id into pat;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ADF-' || substr(md5(random()::text), 1, 8), 'مريض اختبار تراجع 2', ph2, rec_id) returning id into pat2;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat, prov, svc, d0 - interval '2 days', d0 - interval '2 days' + interval '15 minutes', 'unknown', rec_id) returning id into a_recent;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat, prov, svc, d0 - interval '10 days', d0 - interval '10 days' + interval '15 minutes', 'phone', rec_id) returning id into a_old;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat, prov, svc, d0 - interval '40 days', d0 - interval '40 days' + interval '15 minutes', 'unknown', rec_id) returning id into a_old2;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat, prov, svc, d0 - interval '3 days', d0 - interval '3 days' + interval '15 minutes', 'vezeeta', rec_id) returning id into a_plat;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat, prov, svc, d0 - interval '4 days', d0 - interval '4 days' + interval '15 minutes', 'doctor_referral', rec_id) returning id into a_ref;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by) values (ws, pat, prov, svc, d0 - interval '5 days', d0 - interval '5 days' + interval '15 minutes', 'unknown', 'cancelled', rec_id) returning id into a_canc;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, created_by) values (ws, pat2, prov, svc, d0 - interval '1 day', d0 - interval '1 day' + interval '15 minutes', 'unknown', rec_id) returning id into a_far;
  select count(*) into n_leads from public.leads where phone_normalized in (public.normalize_phone_eg(ph), public.normalize_phone_eg(ph2)) and current_status not in ('service_done','rejected','no_response','invalid_number');
  if n_leads > 0 then raise exception 'dry-run: a real open lead already has the test mobiles — change ph / ph2'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  -- P1
  set local role authenticated;
  begin r := public.clinic_reception_ad_code_fix(ws, 'list', jsonb_build_object('q', 'ADF-')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('P1 reception list', 'recent listed, 40-day-old and cancelled not', coalesce(err, 'rows=' || jsonb_array_length(r->'rows')),
    err is null and exists (select 1 from jsonb_array_elements(r->'rows') e where e->>'appointment_id' = a_recent::text) and not exists (select 1 from jsonb_array_elements(r->'rows') e where e->>'appointment_id' in (a_old2::text, a_canc::text)));
  -- P2
  set local role authenticated;
  begin r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'reason', 'اختبار')); err := 'accepted'; exception when others then err := sqlerrm; end;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code)); exception when others then p := null; end;
  reset role;
  insert into dry values ('P2 apply without preview / preview writes nothing', 'refused; source still unknown', err || ' / source=' || (select source from clinic_reception.appointments where id = a_recent),
    err like '%المعاينة%' and p is not null and (select source from clinic_reception.appointments where id = a_recent) = 'unknown');
  -- P3
  set local role authenticated;
  begin r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'reason', 'المريض قال من الإعلان', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('P3 apply one recent booking', 'source ad, matched, campaign set, no lead', coalesce(err, 'source=' || (select source from clinic_reception.appointments where id = a_recent) || ' matched=' || coalesce((select matched::text from clinic_reception.ad_code_bookings where appointment_id = a_recent), 'none')),
    err is null and (select source from clinic_reception.appointments where id = a_recent) = 'ad' and (select matched and campaign_id = cid and lead_id is null from clinic_reception.ad_code_bookings where appointment_id = a_recent));
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'reason', 'تاني', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  begin perform public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'reason', 'تاني', 'token', p->>'token')); exception when others then err := coalesce(err, '') || ' / reuse: ' || sqlerrm; end;
  reset role;
  insert into dry values ('P3b same call again / token reuse', 'skipped (nothing changes); token works once', coalesce(err, 'none') || ' / skip=' || coalesce(r->'counts'->>'skip', '?'), r is not null and (r->'counts'->>'skip')::int = 1 and err like '%المعاينة%');
  -- P4
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_old), 'code', code)); exception when others then p := null; end;
  begin perform public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent, a_far), 'code', code)); err := 'accepted'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('P4 reception: 10-day-old / two bookings', 'old skipped (أقدم من 7), bulk refused', coalesce(p->'rows'->0->>'reason', 'none') || ' / ' || err, p->'rows'->0->>'reason' like '%أقدم من 7%' and err like '%للمدير العام%');
  -- P5
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_plat), 'code', code)); exception when others then p := null; end;
  begin r := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_ref), 'code', code)); exception when others then r := null; end;
  reset role;
  insert into dry values ('P5 vezeeta / doctor_referral skipped', 'both skipped', coalesce(p->'rows'->0->>'action', 'none') || '/' || coalesce(r->'rows'->0->>'action', 'none'), p->'rows'->0->>'action' = 'skip' and r->'rows'->0->>'action' = 'skip');
  -- P6: wrong code, then corrected
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', 'ZZZ9-NOPE'));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', 'ZZZ9-NOPE', 'reason', 'غلطة كتابة', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('P6a wrong code saved as unknown', 'matched false, campaign cleared', coalesce(err, 'matched=' || (select matched::text from clinic_reception.ad_code_bookings where appointment_id = a_recent)),
    err is null and (select not matched from clinic_reception.ad_code_bookings where appointment_id = a_recent) and (select campaign_id is null from clinic_reception.attributions where appointment_id = a_recent));
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'reason', 'تصحيح الكود', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('P6b corrected', 'matched true + history ≥ 2 rows', coalesce(err, 'history=' || (select count(*) from clinic_reception.ad_code_changes where appointment_id = a_recent)),
    err is null and (select matched and campaign_id = cid from clinic_reception.ad_code_bookings where appointment_id = a_recent) and (select count(*) from clinic_reception.ad_code_changes where appointment_id = a_recent) >= 2);

  -- manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm_uid::text, true);
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_old, a_old2), 'code', code));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_old, a_old2), 'code', code, 'reason', 'ربط الحجوزات القديمة', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B1 manager bulk, old bookings', '2 changed, no lead', coalesce(err, 'change=' || (r->'counts'->>'change') || ' leads=' || (select count(*) from public.leads where phone_normalized = public.normalize_phone_eg(ph))),
    err is null and (r->'counts'->>'change')::int = 2 and (select count(*) from public.leads where phone_normalized = public.normalize_phone_eg(ph)) = 0);
  set local role authenticated;
  begin perform public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent, a_far), 'code', code, 'lead_mode', 'create')); err := 'accepted'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('B2a create over 2 bookings', 'refused', err, err like '%لحجز واحد%');
  -- an OPEN lead of the same mobile received 3 days before a_far's booking → linked, not duplicated
  insert into public.leads(customer_name, phone_raw, phone_normalized, source, received_at, current_status) values ('ليد اختبار تراجع', ph2, public.normalize_phone_eg(ph2), 'whatsapp', d0 - interval '4 days', 'new') returning id into lid;
  select count(*) into n_leads from public.leads;
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_far), 'code', code, 'lead_mode', 'link'));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_far), 'code', code, 'lead_mode', 'link', 'reason', 'ربط بالليد الموجود', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B2b link to the existing lead', 'linked to the open lead, lead count unchanged', coalesce(err, 'lead_link=' || (r->'counts'->>'lead_link') || ' leads=' || (select count(*) from public.leads)),
    err is null and (select lead_id = lid from clinic_reception.attributions where appointment_id = a_far) and (select count(*) from public.leads) = n_leads);
  -- B3: a mobile with no open lead → ONE lead on 'create', none more on a second edit
  select count(*) into n_leads from public.leads;
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'lead_mode', 'create'));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', code, 'lead_mode', 'create', 'reason', 'عمل ليد', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  select count(*) into n_leads2 from public.leads;
  insert into dry values ('B3a create exactly one lead', 'one new lead (clinic / ad)', coalesce(err, 'new leads=' || (n_leads2 - n_leads)), err is null and n_leads2 = n_leads + 1
    and exists (select 1 from public.leads l join clinic_reception.attributions t on t.lead_id = l.id where t.appointment_id = a_recent and l.source = 'clinic' and l.acquisition_type = 'ad'));
  set local role authenticated;
  begin p := public.clinic_reception_ad_code_fix(ws, 'preview', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', 'ZZZ9-NOPE', 'lead_mode', 'create'));
        r := public.clinic_reception_ad_code_fix(ws, 'apply', jsonb_build_object('appointment_ids', jsonb_build_array(a_recent), 'code', 'ZZZ9-NOPE', 'lead_mode', 'create', 'reason', 'تعديل تاني', 'token', p->>'token')); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('B3b edit again', 'no second lead', coalesce(err, 'leads=' || (select count(*) from public.leads)), err is null and (select count(*) from public.leads) = n_leads2);
  -- B4: only appointments.source changed on a touched booking (money / invoices are not part of the function)
  insert into dry values ('B4 platform booking untouched', 'vezeeta still vezeeta', (select source from clinic_reception.appointments where id = a_plat), (select source from clinic_reception.appointments where id = a_plat) = 'vezeeta');
end $t$;
select * from dry;
rollback;

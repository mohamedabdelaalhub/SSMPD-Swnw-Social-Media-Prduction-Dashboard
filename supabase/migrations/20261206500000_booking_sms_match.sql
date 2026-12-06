-- «مطابقة رسايل الحجز مع ماسا» (owner 2026-12-06: «طبّق رسايل اكشف وكلينيدو وموافق على مطابقة الرسايل»; decision
-- docs/owner-decisions/02-work-and-accounts/2026-12-06-booking-sms-match-masa.md). Masa is the ONLY creator of these bookings; an SMS
-- never books. Built on the owner's 3 real samples (names / phones replaced in tests):
--   اكشف    «إكشف: لديك حجز جديد: <name> - 015… - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور <doctor>, <branch>»
--   فيزيتا  «حجز جديد: <name> - ٠١٥… - اليوم ١٢/٣ - ٨:٠٥ م - <branch> - دكتورة <doctor>»   (Arabic digits)
--   كلينيدو «حجزجديد على عيادة عيادة الدكتور <doctor>, 2026-12-03  من الساعه 08:00 م - 11:59 م, <name>, +2011…»
-- 1. clinic_reception.bsms_parse(source, body, received_at) → {kind:'booking', patient_name, phone (01xxxxxxxxx), day, time_from,
--    time_to, doctor, branch} or null. Arabic digits → 0-9. A d/m date (no year) is read BOTH ways and the one that fits the weekday
--    (when given) and is closest to the day the SMS came is kept (فيزيتا ١٢/٣ = 3 Dec, اكشف 7/12 = 7 Dec). The platform comes from
--    ?src= (column source); its pattern is tried first, then the others. Not readable → kind 'other', match_state 'unread' (never fails).
-- 2. The match (clinic_reception.bsms_match): same phone (normalized) + same Cairo day + the doctor (tolerant name match:
--    أ/ا, ى/ي, ة/ه, «د.»/«دكتور»/«دكتورة», the shorter name's words all in the longer), on the live workspace's bookings
--    (booked / arrived / completed; the patient's phone or the Masa sync's phone). One → «موجود في ماسا ✓»: status done,
--    appointment_id set, and the booking's source becomes the platform ONLY when it is still 'unknown' (a source a person chose
--    stays); the «حجز جديد» notice of that booking (public.booking_notices, when it exists) shows the platform — no second notice.
--    More than one → 'ambiguous' (reception picks). None → 'pending'; after 30 minutes → 'unmatched' («مش لاقيه في ماسا — راجعه»).
-- 3. Runs on: a new SMS (AFTER INSERT), a new booking (deferred AFTER INSERT on appointments — a late Masa sync), and
--    public.booking_sms_sweep(workspace) that the reception card calls before it lists (re-reads unread rows, re-matches, ages
--    pending > 30 min to unmatched). No cron needed.
-- 4. the 5-argument ingest tells the insert its platform (bsms.source) so the row is born with it.
-- 5. vezeeta_sms: + match_state / match_note / appointment_id / matched_at; the list returns them.
-- 6. «تغيير ميعاد» and «إلغاء» (main chat 7 + owner 2026-12-06: «يغير المعاد بالتفاصيل الجديدة ويبعت اشعار للموظف»,
--    «يلغيه لوحده ويبعت إشعار للموظف»). Samples (names made up in tests):
--      فيزيتا  «تغير حجز <name> من غدا ١١/٢٧ إلى غدا ١١/٢٨ - <branch> - دكتور <doctor> فى عيادات عيادات …»   (m/d)
--      فيزيتا  «ألغى <name> موعد غدا ١١/٢٣ - <branch> - دكتور <doctor>»                                     (m/d)
--      كلينيدو «قام المريض <name> بإلغاء موعده في عيادة عيادة الدكتور <doctor> بتاريخ 03-12-2026»            (d-m-y)
--    → {kind:'change', old_day, new_day} / {kind:'cancel', day}, + patient_name, doctor, branch. No phone and no hour, so the match is
--    name (tolerant words) + doctor + the (old) day. «غدا»/«اليوم» are ignored; the m/d year is the nearest to the time the SMS came.
--    ONE sure booking, status 'booked', no check-in (visit) and no advance paid → done BY ITSELF through the normal reception
--    command chain (reschedule to the new day at the same hour and doctor / cancel with reason «إلغاء من <المنصة> (رسالة)»), as the
--    auto-booking system account (like auto_book_one: same guards, audit), then a corner card for reception (public.booking_notices
--    event moved / cancelled: «تم تغيير موعد … من … إلى …» / «تم إلغاء حجز … من …»). Anything else (more than one, none, a check-in
--    or money, a closed day / no schedule / any refusal) → nothing changes and reception sees «… — راجعه». Re-checked every sweep.
--    Masa sync never undoes it: a Masa re-queue of that booking (time / doctor edited while Masa still has the old day, or a re-book
--    of the cancelled one) is held on clinic_reception.external_bookings (trg_bsms_hold_masa) and the SMS row says «ماسا لسه على
--    الميعاد القديم — حدّث ماسا»; a cancel from Masa still passes.
-- Nothing is ever BOOKED by an SMS; a move / cancel only as in 6. Rollback: supabase/rollbacks/20261206500000_booking_sms_match.rollback.sql
-- Live dry-run (rolled back): tests/booking-sms-match-live-rollback.sql
begin;

do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'source') then
    raise exception 'طبّق 20261206450000 الأول'; end if;
  if to_regclass('public.booking_notices') is null or to_regclass('clinic_reception.external_bookings') is null then
    raise exception 'طبّق إشعار الحجز (20261206110000) والحجز التلقائي الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'match_state') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.vezeeta_sms
  add column match_state text not null default 'pending' check (match_state in ('pending', 'matched', 'ambiguous', 'unmatched', 'unread')),
  add column match_note text check (match_note is null or length(match_note) <= 300),
  add column appointment_id uuid,
  add column matched_at timestamptz,
  add column sms_action text check (sms_action is null or sms_action in ('moved', 'cancelled'));

-- the corner cards: a booking moved / cancelled by an SMS is a card too (same table, same visibility / Realtime / ✕)
alter table public.booking_notices
  add column event text not null default 'new' check (event in ('new', 'moved', 'cancelled')),
  add column old_starts_at timestamptz,
  add column sms_id uuid;
alter table public.booking_notices drop constraint booking_notices_appointment_id_key;
create unique index booking_notices_new_once on public.booking_notices (appointment_id) where event = 'new';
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
      on conflict (appointment_id) where event = 'new' do nothing;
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
              b.starts_at, (b.starts_at at time zone 'Africa/Cairo')::date as day, b.created_at, b.event, b.old_starts_at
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

create function clinic_reception.bsms_digits(t text) returns text language sql immutable as $$
  select translate(coalesce(t, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789')
$$;
create function clinic_reception.bsms_ar(t text) returns text language sql immutable as $$
  select btrim(regexp_replace(regexp_replace(translate(lower(coalesce(t, '')), 'أإآىةـ', 'ااايه'),
         '[' || chr(1611) || '-' || chr(1618) || ']', '', 'g'), '\s+', ' ', 'g'))
$$;
create function clinic_reception.bsms_phone(t text) returns text language plpgsql immutable as $$
declare d text := regexp_replace(clinic_reception.bsms_digits(t), '[^0-9]', '', 'g');
begin
  if d like '0020%' then d := substr(d, 3); end if;
  if d like '20%' and length(d) = 12 then d := '0' || substr(d, 3); end if;
  if d like '1%' and length(d) = 10 then d := '0' || d; end if;
  return case when d ~ '^01[0-9]{9}$' then d end;
end $$;
create function clinic_reception.bsms_hm(h int, m int, ampm text) returns text language plpgsql immutable as $$
declare pm boolean := coalesce(ampm, '') ~ '^(م|مساء)'; am boolean := coalesce(ampm, '') ~ '^(ص|صباح)';
begin
  if h is null or m is null or h > 23 or m > 59 then return null; end if;
  if pm and h < 12 then h := h + 12; end if;
  if am and h = 12 then h := 0; end if;
  return lpad(h::text, 2, '0') || ':' || lpad(m::text, 2, '0');
end $$;
-- a day/month (or month/day) with no year: both readings, the weekday (when given) must fit, the closest to the SMS day wins
create function clinic_reception.bsms_day(a int, b int, weekday text, ref timestamptz) returns date language plpgsql stable as $$
declare r date := (coalesce(ref, now()) at time zone 'Africa/Cairo')::date; best date; c date; y int; pair int[]; dow int;
  w text := clinic_reception.bsms_ar(weekday);
begin
  dow := case when w ~ 'احد' then 0 when w ~ 'اثنين' then 1 when w ~ 'ثلاثا' then 2 when w ~ 'اربعا' then 3 when w ~ 'خميس' then 4
              when w ~ 'جمع' then 5 when w ~ 'سبت' then 6 end;
  foreach pair slice 1 in array array[[a, b], [b, a]] loop   -- [day, month]
    foreach y in array array[extract(year from r)::int - 1, extract(year from r)::int, extract(year from r)::int + 1] loop
      begin c := make_date(y, pair[2], pair[1]); exception when others then continue; end;
      if c < r - 14 or c > r + 200 then continue; end if;
      if dow is not null and extract(dow from c)::int <> dow then continue; end if;
      if best is null or abs(c - r) < abs(best - r) then best := c; end if;
    end loop;
  end loop;
  return best;
end $$;
-- a month/day with no year (فيزيتا writes m/d): the nearest year to the day the SMS came, within [-60, +200] days
create function clinic_reception.bsms_day_md(mo int, dd int, ref timestamptz) returns date language plpgsql stable as $$
declare r date := (coalesce(ref, now()) at time zone 'Africa/Cairo')::date; best date; c date; y int;
begin
  foreach y in array array[extract(year from r)::int - 1, extract(year from r)::int, extract(year from r)::int + 1] loop
    begin c := make_date(y, mo, dd); exception when others then continue; end;
    if c < r - 60 or c > r + 200 then continue; end if;
    if best is null or abs(c - r) < abs(best - r) then best := c; end if;
  end loop;
  return best;
end $$;
create function clinic_reception.bsms_parse(p_source text, p_body text, p_ref timestamptz) returns jsonb language plpgsql stable as $$
declare t text := regexp_replace(clinic_reception.bsms_digits(p_body), '\s+', ' ', 'g'); m text[]; src text; d date;
  order_ text[] := array[coalesce(p_source, 'vezeeta')] || array['akshef', 'vezeeta', 'clinidu'];
  d2 date;
begin
  -- «تغيير ميعاد» (فيزيتا): name + old m/d + new m/d + branch + doctor; no phone, no hour
  m := regexp_match(t, 'تغ[يى]ي?ر\s*(ال)?حجز\s*:?\s*(.+)\s+من\s+(\S+\s+)?([0-9]{1,2})/([0-9]{1,2})\s+[إاأ]ل[ىي]\s+(\S+\s+)?([0-9]{1,2})/([0-9]{1,2})\s*-\s*([^-]+)-\s*(د\.?|دكتور[ةه]?)\s*(.+)$');
  if m is not null then
    d := clinic_reception.bsms_day_md(m[4]::int, m[5]::int, p_ref);
    d2 := clinic_reception.bsms_day_md(m[7]::int, m[8]::int, coalesce(d::timestamptz, p_ref));
    if d is not null and d2 is not null then return jsonb_build_object('kind', 'change', 'format', 'vezeeta_change', 'patient_name', btrim(m[2]),
      'phone', null, 'day', d, 'old_day', d, 'new_day', d2, 'doctor', btrim(regexp_replace(m[11], '\s+ف[ىي]\s.*$', '')), 'branch', btrim(m[9])); end if;
  end if;
  -- «إلغاء» (فيزيتا): «ألغى <name> موعد غدا m/d - <branch> - دكتور <doctor>»
  m := regexp_match(t, '[أاإ]لغ[ىي]\s+(.+)\s+موعد[هة]?\s+(\S+\s+)?([0-9]{1,2})/([0-9]{1,2})\s*-\s*([^-]+)-\s*(د\.?|دكتور[ةه]?)\s*(.+)$');
  if m is not null then
    d := clinic_reception.bsms_day_md(m[3]::int, m[4]::int, p_ref);
    if d is not null then return jsonb_build_object('kind', 'cancel', 'format', 'vezeeta_cancel', 'patient_name', btrim(m[1]), 'phone', null, 'day', d,
      'doctor', btrim(regexp_replace(m[7], '\s+ف[ىي]\s.*$', '')), 'branch', btrim(m[5])); end if;
  end if;
  -- «إلغاء» (كلينيدو): «قام المريض <name> بإلغاء موعده في عيادة عيادة الدكتور <doctor> بتاريخ dd-mm-yyyy»
  m := regexp_match(t, 'قام\s+المريض[ةه]?\s+(.+)\s+ب[إا]لغاء\s+موعد[هة]?\s+ف[يى]\s+(عياد[ةه]\s*)+(ال)?(دكتور[ةه]?\s*)?(.+)\s+بتاريخ\s*([0-9]{1,2})-([0-9]{1,2})-([0-9]{4})');
  if m is not null then
    begin d := make_date(m[8]::int, m[7]::int, m[6]::int); exception when others then d := null; end;
    if d is not null then return jsonb_build_object('kind', 'cancel', 'format', 'clinidu_cancel', 'patient_name', btrim(m[1]), 'phone', null, 'day', d,
      'doctor', btrim(m[5]), 'branch', null); end if;
  end if;
  foreach src in array order_ loop
    if src = 'akshef' then
      m := regexp_match(t, 'لديك حجز جديد:\s*([^-]+)-\s*([+0-9 ]+)-\s*الميعاد:\s*(\S+)\s+([0-9]{1,2})/([0-9]{1,2})\s*من:\s*([0-9]{1,2}):([0-9]{2})\s*(صباح|مساء)\S*\s*-\s*ال[ىي]:\s*([0-9]{1,2}):([0-9]{2})\s*(صباح|مساء)\S*\s*دكتور[ةه]?\s*([^,،]+)[,،]?\s*(.*)$');
      if m is not null then
        d := clinic_reception.bsms_day(m[4]::int, m[5]::int, m[3], p_ref);
        if d is not null then return jsonb_build_object('kind', 'booking', 'format', 'akshef', 'patient_name', btrim(m[1]), 'phone', clinic_reception.bsms_phone(m[2]),
          'day', d, 'time_from', clinic_reception.bsms_hm(m[6]::int, m[7]::int, m[8]), 'time_to', clinic_reception.bsms_hm(m[9]::int, m[10]::int, m[11]),
          'doctor', btrim(m[12]), 'branch', nullif(btrim(m[13]), '')); end if;
      end if;
    elsif src = 'vezeeta' then
      m := regexp_match(t, 'حجز جديد:\s*([^-]+)-\s*([+0-9 ]+)-\s*اليوم\s*([0-9]{1,2})/([0-9]{1,2})\s*-\s*([0-9]{1,2}):([0-9]{2})\s*(ص|م)\S*\s*-\s*([^-]+)-\s*(د\.?|دكتور[ةه]?)\s*([^,،]+)');
      if m is not null then
        d := clinic_reception.bsms_day(m[3]::int, m[4]::int, null, p_ref);
        if d is not null then return jsonb_build_object('kind', 'booking', 'format', 'vezeeta', 'patient_name', btrim(m[1]), 'phone', clinic_reception.bsms_phone(m[2]),
          'day', d, 'time_from', clinic_reception.bsms_hm(m[5]::int, m[6]::int, m[7]), 'time_to', null, 'doctor', btrim(m[10]), 'branch', btrim(m[8])); end if;
      end if;
    elsif src = 'clinidu' then
      m := regexp_match(t, 'حجز\s*جديد\s*على\s*(عياد[ةه]\s*)+(ال)?(دكتور[ةه]?\s*)?([^,،]+)[,،]\s*([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})\s*من\s*الساع[ةه]\s*([0-9]{1,2}):([0-9]{2})\s*(ص|م)\S*\s*-\s*([0-9]{1,2}):([0-9]{2})\s*(ص|م)\S*\s*[,،]\s*([^,،]+)[,،]\s*([+0-9 ]+)');
      if m is not null then
        begin d := make_date(m[5]::int, m[6]::int, m[7]::int); exception when others then d := null; end;
        if d is not null then return jsonb_build_object('kind', 'booking', 'format', 'clinidu', 'patient_name', btrim(m[14]), 'phone', clinic_reception.bsms_phone(m[15]),
          'day', d, 'time_from', clinic_reception.bsms_hm(m[8]::int, m[9]::int, m[10]), 'time_to', clinic_reception.bsms_hm(m[11]::int, m[12]::int, m[13]),
          'doctor', btrim(m[4]), 'branch', null); end if;
      end if;
    end if;
  end loop;
  return null;
end $$;
-- the doctor: the shorter name's words are all in the longer one (after «د.» / «دكتور» / «الدكتور» are dropped)
create function clinic_reception.bsms_doctor_words(t text) returns text[] language sql immutable as $$
  select coalesce(array_agg(w) filter (where w <> '' and w not in ('د', 'د.', 'دكتور', 'دكتوره', 'الدكتور', 'الدكتوره', 'dr', 'dr.')), '{}')
    from unnest(string_to_array(regexp_replace(clinic_reception.bsms_ar(t), '[.,،]', ' ', 'g'), ' ')) w
$$;
create function clinic_reception.bsms_same_doctor(a text, b text) returns boolean language plpgsql immutable as $$
declare x text[] := clinic_reception.bsms_doctor_words(a); y text[] := clinic_reception.bsms_doctor_words(b);
begin
  if cardinality(x) = 0 or cardinality(y) = 0 then return false; end if;
  if cardinality(x) > cardinality(y) then return x @> y and (cardinality(y) >= 2 or cardinality(x) = 1); end if;
  return y @> x and (cardinality(x) >= 2 or cardinality(y) = 1);
end $$;

-- «تغيير ميعاد» / «إلغاء» (no phone, no hour in these SMS): the booking by name + doctor + day
create function clinic_reception.bsms_change_find(ws uuid, nm text, doc text, dy date, sts text[] default array['booked', 'arrived', 'completed']) returns uuid[]
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(distinct a.id), '{}')
    from clinic_reception.appointments a
    join clinic_reception.patients rp on rp.id = a.patient_id
   where a.workspace_id = ws and a.status = any (sts) and dy is not null
     and (a.starts_at at time zone 'Africa/Cairo')::date = dy
     and clinic_reception.bsms_same_doctor(rp.name, nm)
     and exists (select 1 from clinic_reception.providers p where p.id = a.provider_id and doc is not null and clinic_reception.bsms_same_doctor(p.name, doc))
$$;
revoke all on function clinic_reception.bsms_change_find(uuid, text, text, date, text[]) from public, anon, authenticated;
create function clinic_reception.bsms_label(s text) returns text language sql immutable as $$
  select case s when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' else 'فيزيتا' end
$$;
-- may an SMS move / cancel this booking by itself? only 'booked', no check-in (no visit), no advance paid on its agent booking
create function clinic_reception.bsms_free(p_appt uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; f boolean;
begin
  select * into a from clinic_reception.appointments where id = p_appt;
  if not found or a.status <> 'booked' then return false; end if;
  if exists (select 1 from clinic_reception.visits x where x.appointment_id = p_appt) then return false; end if;
  if to_regclass('clinic_finance.advances') is not null and to_regclass('clinic_reception.agent_booking_links') is not null then
    execute 'select exists (select 1 from clinic_reception.agent_booking_links l join clinic_finance.advances v on v.booking_id = l.customer_booking_id
              where l.appointment_id = $1 and v.status <> ''rejected'')' into f using p_appt;
    if f then return false; end if;
  end if;
  return true;
end $$;
revoke all on function clinic_reception.bsms_free(uuid) from public, anon, authenticated;
-- one reception command as the auto-booking system account (the same account, command chain, guards and audit as auto_book_one)
create function clinic_reception.bsms_command(p_ws uuid, p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare sys uuid; oc text := current_setting('request.jwt.claims', true); os text := current_setting('request.jwt.claim.sub', true); r jsonb;
begin
  if to_regclass('clinic_reception.auto_book_settings') is not null then
    execute 'select a.user_id from clinic_reception.auto_book_settings s join public.admins a on a.id = s.system_admin_id and a.active where s.id limit 1' into sys;
  end if;
  if sys is null then raise exception 'حساب الحجز التلقائي مش متظبط'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sys, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sys::text, true);
  begin
    r := public.clinic_reception_command(p_ws, p_action, p_payload, gen_random_uuid());
  exception when others then
    perform set_config('request.jwt.claims', coalesce(oc, ''), true); perform set_config('request.jwt.claim.sub', coalesce(os, ''), true);
    raise;
  end;
  perform set_config('request.jwt.claims', coalesce(oc, ''), true); perform set_config('request.jwt.claim.sub', coalesce(os, ''), true);
  return r;
end $$;
revoke all on function clinic_reception.bsms_command(uuid, text, jsonb) from public, anon, authenticated;
-- the corner card for reception (public.booking_notices, event moved / cancelled)
create function clinic_reception.bsms_notice(p_event text, p_appt uuid, p_old timestamptz, p_source text, p_sms uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; pv record; sv text; pn text;
begin
  select * into a from clinic_reception.appointments where id = p_appt;
  select p.name, p.doctor_key, p.department into pv from clinic_reception.providers p where p.id = a.provider_id;
  select s.name into sv from clinic_reception.services s where s.id = a.service_id;
  select rp.name into pn from clinic_reception.patients rp where rp.id = a.patient_id;
  insert into public.booking_notices (appointment_id, workspace_id, source_key, source_label, patient_name, provider_id, doctor_key, provider_name,
                                      department, service_name, starts_at, created_by, event, old_starts_at, sms_id)
    values (a.id, a.workspace_id, p_source, clinic_reception.bsms_label(p_source), pn, a.provider_id, pv.doctor_key, pv.name, pv.department, sv,
            a.starts_at, null, p_event, p_old, p_sms);
end $$;
revoke all on function clinic_reception.bsms_notice(text, uuid, timestamptz, text, uuid) from public, anon, authenticated;
-- owner 2026-12-06: «يغير المعاد بالتفاصيل الجديدة ويبعت اشعار للموظف» / «يلغيه لوحده ويبعت إشعار للموظف»
create function clinic_reception.bsms_act(v public.vezeeta_sms) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ws uuid; nm text := v.parsed->>'patient_name'; doc text := v.parsed->>'doctor'; k text := v.parsed->>'kind';
  dy date := (v.parsed->>'day')::date; nd date := (v.parsed->>'new_day')::date; ids uuid[]; nw uuid[]; st text; err text;
  a clinic_reception.appointments%rowtype; ns timestamptz; what text := case v.parsed->>'kind' when 'cancel' then 'إلغاء من ' else 'تغيير ميعاد من ' end || clinic_reception.bsms_label(v.source);
begin
  if v.status <> 'new' then return v.match_state; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null or nm is null or dy is null or (k = 'change' and nd is null) then return v.match_state; end if;
  ids := clinic_reception.bsms_change_find(ws, nm, doc, dy);
  if cardinality(ids) = 0 then
    -- already done on Masa / by hand: moved to the new day, or cancelled
    nw := case when k = 'change' and nd <> dy then clinic_reception.bsms_change_find(ws, nm, doc, nd)
               when k = 'cancel' then clinic_reception.bsms_change_find(ws, nm, doc, dy, array['cancelled']) else '{}' end;
    if cardinality(nw) = 1 then
      update public.vezeeta_sms set match_state = 'matched', appointment_id = nw[1], matched_at = now(), status = 'done', reviewed_at = coalesce(reviewed_at, now()),
        match_note = case k when 'cancel' then 'الحجز ملغي خلاص ✓' else 'الميعاد الجديد متسجّل خلاص ✓' end where id = v.id;
      return 'matched';
    end if;
  end if;
  if cardinality(ids) = 1 then
    select * into a from clinic_reception.appointments where id = ids[1];
    if not clinic_reception.bsms_free(a.id) then
      update public.vezeeta_sms set match_state = 'matched', appointment_id = a.id, matched_at = coalesce(matched_at, now()),
        match_note = what || ' — الحجز ده عليه حضور أو فلوس، راجعه بنفسك' where id = v.id;
      return 'matched';
    end if;
    begin
      if k = 'change' then
        ns := (nd + (a.starts_at at time zone 'Africa/Cairo')::time) at time zone 'Africa/Cairo';
        perform clinic_reception.bsms_command(ws, 'reschedule', jsonb_build_object('id', a.id, 'patient_id', a.patient_id, 'provider_id', a.provider_id,
          'service_id', a.service_id, 'starts_at', ns, 'minutes', greatest(1, ceil(extract(epoch from a.ends_at - a.starts_at) / 60)::int)));
      else
        perform clinic_reception.bsms_command(ws, 'cancel', jsonb_build_object('id', a.id, 'reason', 'إلغاء من ' || clinic_reception.bsms_label(v.source) || ' (رسالة)'));
      end if;
    exception when others then
      err := sqlerrm;
      update public.vezeeta_sms set match_state = 'matched', appointment_id = a.id, matched_at = coalesce(matched_at, now()),
        match_note = left(what || ' — مقدرتش ' || case k when 'cancel' then 'ألغيه' else 'أنقله' end || ' لوحدي (' || err || ')، راجعه', 300) where id = v.id;
      return 'matched';
    end;
    update public.vezeeta_sms set match_state = 'matched', appointment_id = a.id, matched_at = now(), status = 'done', reviewed_at = coalesce(reviewed_at, now()),
      sms_action = case k when 'cancel' then 'cancelled' else 'moved' end,
      match_note = case k when 'cancel' then 'اتلغى تلقائي ✓' else 'اتنقل تلقائي ✓' end where id = v.id;
    perform clinic_reception.bsms_notice(case k when 'cancel' then 'cancelled' else 'moved' end, a.id, a.starts_at, v.source, v.id);
    return 'matched';
  end if;
  st := case when cardinality(ids) > 1 then 'ambiguous' when v.created_at < now() - interval '30 minutes' then 'unmatched' else 'pending' end;
  update public.vezeeta_sms set match_state = st, appointment_id = null, matched_at = null,
    match_note = what || case st when 'ambiguous' then ' — فيه أكتر من حجز ممكن، راجعه' when 'unmatched' then ' — مش لاقي الحجز في ماسا، راجعه'
                                 else ' — بيدوّر على الحجز…' end
   where id = v.id;
  return st;
end $$;
revoke all on function clinic_reception.bsms_act(public.vezeeta_sms) from public, anon, authenticated;

create function clinic_reception.bsms_match(p_id uuid) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v public.vezeeta_sms%rowtype; ws uuid; ph text; dy date; doc text; provs uuid[]; ids uuid[]; aid uuid; lbl text; st text;
begin
  select * into v from public.vezeeta_sms where id = p_id for update;
  if not found then return null; end if;
  if v.parsed->>'kind' in ('change', 'cancel') then return clinic_reception.bsms_act(v); end if;
  if v.match_state = 'matched' then return v.match_state; end if;
  if v.parsed is null or v.parsed->>'kind' is distinct from 'booking' then
    update public.vezeeta_sms set match_state = 'unread', match_note = 'مش مقروءة — راجعها بنفسك' where id = p_id and match_state <> 'unread';
    return 'unread';
  end if;
  ph := v.parsed->>'phone'; dy := (v.parsed->>'day')::date; doc := v.parsed->>'doctor';
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null or ph is null or dy is null then return v.match_state; end if;
  select coalesce(array_agg(p.id), '{}') into provs from clinic_reception.providers p
   where p.workspace_id = ws and doc is not null and clinic_reception.bsms_same_doctor(p.name, doc);
  select coalesce(array_agg(distinct a.id), '{}') into ids
    from clinic_reception.appointments a
    join clinic_reception.patients rp on rp.id = a.patient_id
    left join clinic_reception.external_bookings x on x.appointment_id = a.id
   where a.workspace_id = ws and a.status in ('booked', 'arrived', 'completed')
     and (a.starts_at at time zone 'Africa/Cairo')::date = dy
     and (clinic_reception.bsms_phone(rp.phone) = ph or clinic_reception.bsms_phone(x.phone) = ph)
     and (cardinality(provs) = 0 or a.provider_id = any (provs));
  if cardinality(ids) = 1 then
    aid := ids[1];
    lbl := case v.source when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' else 'فيزيتا' end;
    update public.vezeeta_sms set match_state = 'matched', appointment_id = aid, matched_at = now(), status = 'done', reviewed_at = coalesce(reviewed_at, now()),
      match_note = 'موجود في ماسا ✓' where id = p_id;
    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';
    if to_regclass('public.booking_notices') is not null then
      execute 'update public.booking_notices set source_key = $1, source_label = $2 where appointment_id = $3 and event = ''new'' and source_key in (''masa'', ''whatsapp'', ''website'', ''social'')'
        using v.source, lbl, aid;
    end if;
    return 'matched';
  end if;
  st := case when cardinality(ids) > 1 then 'ambiguous' when v.created_at < now() - interval '30 minutes' then 'unmatched' else 'pending' end;
  update public.vezeeta_sms set match_state = st,
    match_note = case st when 'ambiguous' then 'فيه أكتر من حجز ممكن في ماسا — اختار الصح'
                         when 'unmatched' then 'مش لاقيه في ماسا — راجعه'
                         else 'بيدوّر عليه في ماسا…' end
   where id = p_id;
  return st;
end $$;
revoke all on function clinic_reception.bsms_match(uuid) from public, anon, authenticated;

-- the platform is known before the row exists (the 5-argument ingest sets bsms.source), so the match labels it right
create function clinic_reception.bsms_set_source() returns trigger language plpgsql as $$
declare s text := nullif(current_setting('bsms.source', true), '');
begin
  if s in ('vezeeta', 'akshef', 'clinidu') then new.source := s; end if;
  return new;
end $$;
create trigger trg_bsms_source before insert on public.vezeeta_sms for each row execute function clinic_reception.bsms_set_source();
create or replace function public.vezeeta_sms_ingest(p_key text, p_sender text, p_body text, p_sent_at timestamptz, p_source text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; src text := coalesce(nullif(btrim(lower(coalesce(p_source, ''))), ''), 'vezeeta');
begin
  if src not in ('vezeeta', 'akshef', 'clinidu') then return jsonb_build_object('ok', false, 'error', 'invalid_source'); end if;
  perform set_config('bsms.source', src, true);   -- read by trg_bsms_source, so the row is born with its platform (20261206500000)
  r := public.vezeeta_sms_ingest(p_key, p_sender, p_body, p_sent_at);
  perform set_config('bsms.source', '', true);
  if (r->>'ok')::boolean and (r->>'created')::boolean then
    update public.vezeeta_sms set source = src where id = (r->>'id')::uuid;
  end if;
  return r || jsonb_build_object('source', src);
end $$;
revoke all on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) to service_role;

-- a new SMS: read it, then look for its Masa booking (never blocks the insert)
create function clinic_reception.bsms_on_insert() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb;
begin
  begin
    p := clinic_reception.bsms_parse(new.source, new.body, coalesce(new.sent_at, new.received_at));
    update public.vezeeta_sms set parsed = p, kind = coalesce(p->>'kind', 'other'),
      match_state = case when p is null then 'unread' else 'pending' end where id = new.id;
    perform clinic_reception.bsms_match(new.id);
  exception when others then raise warning 'bsms_on_insert skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.bsms_on_insert() from public, anon, authenticated;
create trigger trg_bsms_on_insert after insert on public.vezeeta_sms for each row execute function clinic_reception.bsms_on_insert();

-- a new booking (e.g. a late Masa sync): re-match the SMS of that day still waiting
create function clinic_reception.bsms_on_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record;
begin
  begin
    for r in select id from public.vezeeta_sms
              where (match_state in ('pending', 'unmatched') or (kind in ('change', 'cancel') and status = 'new'))
                and ((new.starts_at at time zone 'Africa/Cairo')::date)::text in (parsed->>'day', parsed->>'new_day') loop
      perform clinic_reception.bsms_match(r.id);
    end loop;
  exception when others then raise warning 'bsms_on_booking skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.bsms_on_booking() from public, anon, authenticated;
create constraint trigger trg_bsms_on_booking after insert on clinic_reception.appointments deferrable initially deferred
  for each row execute function clinic_reception.bsms_on_booking();

-- Masa sync never undoes an SMS move / cancel: a re-queue to 'pending' that would put the booking back on the old day or re-book the
-- cancelled one is held (the row keeps its state); the SMS row tells reception. A cancel from Masa (ext_status 'cancelled') passes.
create function clinic_reception.bsms_hold_masa() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare s record; a clinic_reception.appointments%rowtype;
begin
  begin
    if new.state = 'pending' and old.state in ('booked', 'merged') and coalesce(new.ext_status, 'active') <> 'cancelled' and old.appointment_id is not null then
      select v.id, v.sms_action into s from public.vezeeta_sms v where v.appointment_id = old.appointment_id and v.sms_action is not null
       order by v.matched_at desc nulls last limit 1;
      if s.id is not null then
        select * into a from clinic_reception.appointments where id = old.appointment_id;
        if s.sms_action = 'cancelled' or (a.id is not null and (new.starts_at at time zone 'Africa/Cairo')::date is distinct from (a.starts_at at time zone 'Africa/Cairo')::date) then
          new.state := old.state; new.review_kind := old.review_kind; new.reason := old.reason;
          update public.vezeeta_sms set match_note = case s.sms_action when 'cancelled' then 'اتلغى تلقائي ✓ — بس ماسا لسه شايل الحجز، ألغيه في ماسا'
                                                     else 'اتنقل تلقائي ✓ — بس ماسا لسه على الميعاد القديم، حدّث ماسا' end where id = s.id;
        end if;
      end if;
    end if;
  exception when others then raise warning 'bsms_hold_masa skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.bsms_hold_masa() from public, anon, authenticated;
create trigger trg_bsms_hold_masa before update on clinic_reception.external_bookings for each row execute function clinic_reception.bsms_hold_masa();

-- the card calls this before it lists: read unread rows again, re-match, age pending > 30 min
create function public.booking_sms_sweep(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); r record; n int := 0; p jsonb;
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  for r in select id, source, body, sent_at, received_at, parsed from public.vezeeta_sms
            where (match_state in ('pending', 'unread', 'ambiguous') or kind in ('change', 'cancel')) and status = 'new' and created_at > now() - interval '14 days' loop
    if r.parsed is null then
      p := clinic_reception.bsms_parse(r.source, r.body, coalesce(r.sent_at, r.received_at));
      if p is not null then update public.vezeeta_sms set parsed = p, kind = p->>'kind', match_state = 'pending' where id = r.id; end if;
    end if;
    perform clinic_reception.bsms_match(r.id); n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'checked', n);
end $$;
revoke all on function public.booking_sms_sweep(uuid) from public, anon;
grant execute on function public.booking_sms_sweep(uuid) to authenticated;

create or replace function public.vezeeta_sms_list(p_workspace uuid, p_status text default null, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.received_at desc) from (
    select v.id, v.source, v.sender, v.body, v.match_state, v.match_note, v.appointment_id, v.matched_at, v.sent_at, v.received_at, v.kind, v.parsed, v.status, v.note, v.reviewed_at,
           (select a.name from public.admins a where a.id = v.reviewed_by) as reviewed_by_name
      from public.vezeeta_sms v
     where p_status is null or v.status = p_status
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;
revoke all on function public.vezeeta_sms_list(uuid, text, integer) from public, anon;
grant execute on function public.vezeeta_sms_list(uuid, text, integer) to authenticated;

commit;

-- Live dry-run (rolled back) of 20261206500000_booking_sms_match.sql: the migration body verbatim, then on the live workspace:
--   1. the parser on the 3 sample FORMATS (made-up names / phones) → day, time, doctor, phone read;
--   2. a made-up SMS for a real booking's doctor + day + a made-up phone put on that booking's patient (rolled back) → «موجود في ماسا ✓»;
--   2b. a made-up «تغيير ميعاد» SMS with that booking's patient name + doctor + day → «تغيير ميعاد من فيزيتا — حدّث ماسا/الحجز», stays new, booking not moved.
--   3. a PLAIN reception account runs booking_sms_sweep + lists with match_state; a plain designer is refused (or skipped);
-- Nothing stays: ROLLBACK at the end.
begin;

do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'source') then
    raise exception 'طبّق 20261206450000 الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'match_state') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.vezeeta_sms
  add column match_state text not null default 'pending' check (match_state in ('pending', 'matched', 'ambiguous', 'unmatched', 'unread')),
  add column match_note text check (match_note is null or length(match_note) <= 300),
  add column appointment_id uuid,
  add column matched_at timestamptz;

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

-- «تغيير ميعاد»: name + doctor on the old day (or already on the new day); never moves the booking
create function clinic_reception.bsms_change_find(ws uuid, nm text, doc text, dy date) returns uuid[]
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(distinct a.id), '{}')
    from clinic_reception.appointments a
    join clinic_reception.patients rp on rp.id = a.patient_id
   where a.workspace_id = ws and a.status in ('booked', 'arrived', 'completed') and dy is not null
     and (a.starts_at at time zone 'Africa/Cairo')::date = dy
     and clinic_reception.bsms_same_doctor(rp.name, nm)
     and exists (select 1 from clinic_reception.providers p where p.id = a.provider_id and doc is not null and clinic_reception.bsms_same_doctor(p.name, doc))
$$;
revoke all on function clinic_reception.bsms_change_find(uuid, text, text, date) from public, anon, authenticated;
create function clinic_reception.bsms_match_change(v public.vezeeta_sms) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ws uuid; nm text := v.parsed->>'patient_name'; doc text := v.parsed->>'doctor'; ids uuid[]; nw uuid[]; st text;
begin
  if v.status <> 'new' then return v.match_state; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if ws is null or nm is null then return v.match_state; end if;
  ids := clinic_reception.bsms_change_find(ws, nm, doc, (v.parsed->>'old_day')::date);
  nw := clinic_reception.bsms_change_find(ws, nm, doc, (v.parsed->>'new_day')::date);
  -- Masa already moved it: nothing left on the old day, exactly one on the new day
  if cardinality(ids) = 0 and cardinality(nw) = 1 and (v.parsed->>'old_day') <> (v.parsed->>'new_day') then
    ids := nw;
    update public.vezeeta_sms set match_state = 'matched', appointment_id = ids[1], matched_at = now(), status = 'done', reviewed_at = coalesce(reviewed_at, now()),
      match_note = 'الميعاد الجديد متسجّل في ماسا ✓' where id = v.id;
    return 'matched';
  end if;
  if cardinality(ids) = 1 then
    update public.vezeeta_sms set match_state = 'matched', appointment_id = ids[1], matched_at = coalesce(matched_at, now()),
      match_note = 'تغيير ميعاد من فيزيتا — حدّث ماسا/الحجز' where id = v.id
      and (match_state, appointment_id, match_note) is distinct from ('matched', ids[1], 'تغيير ميعاد من فيزيتا — حدّث ماسا/الحجز');
    return 'matched';
  end if;
  st := case when cardinality(ids) > 1 then 'ambiguous' when v.created_at < now() - interval '30 minutes' then 'unmatched' else 'pending' end;
  update public.vezeeta_sms set match_state = st, appointment_id = null, matched_at = null,
    match_note = case st when 'ambiguous' then 'تغيير ميعاد — فيه أكتر من حجز ممكن في ماسا، اختار الصح وحدّثه'
                         when 'unmatched' then 'تغيير ميعاد — مش لاقي الحجز القديم في ماسا، راجعه'
                         else 'تغيير ميعاد — بيدوّر على الحجز القديم في ماسا…' end
   where id = v.id;
  return st;
end $$;
revoke all on function clinic_reception.bsms_match_change(public.vezeeta_sms) from public, anon, authenticated;

create function clinic_reception.bsms_match(p_id uuid) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v public.vezeeta_sms%rowtype; ws uuid; ph text; dy date; doc text; provs uuid[]; ids uuid[]; aid uuid; lbl text; st text;
begin
  select * into v from public.vezeeta_sms where id = p_id for update;
  if not found then return null; end if;
  if v.parsed->>'kind' = 'change' then return clinic_reception.bsms_match_change(v); end if;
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
      execute 'update public.booking_notices set source_key = $1, source_label = $2 where appointment_id = $3 and source_key in (''masa'', ''whatsapp'', ''website'', ''social'')'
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
              where (match_state in ('pending', 'unmatched') or (kind = 'change' and status = 'new'))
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

-- the card calls this before it lists: read unread rows again, re-match, age pending > 30 min
create function public.booking_sms_sweep(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); r record; n int := 0; p jsonb;
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  for r in select id, source, body, sent_at, received_at, parsed from public.vezeeta_sms
            where (match_state in ('pending', 'unread', 'ambiguous') or kind = 'change') and status = 'new' and created_at > now() - interval '14 days' loop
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


create temp table bmv(step text, ok boolean, detail text) on commit drop;
grant all on bmv to authenticated, service_role;
do $$
declare rec_admin uuid; rec_uid uuid; dz_admin uuid; dz uuid; ws uuid; ap clinic_reception.appointments%rowtype; doc text; p1 jsonb; p2 jsonb; p3 jsonb;
  r jsonb; v public.vezeeta_sms%rowtype; dy date; l jsonb; sw jsonb; p4 jsonb; pn text; st0 timestamptz;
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
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  p1 := clinic_reception.bsms_parse('akshef', 'إكشف: لديك حجز جديد: مريض تجريبي - 01500000001 - الميعاد: الإثنين 7/12 من: 6:00 مساءً - الى:9:00 مساءً دكتور عمر خالد احمد, حدائق الاهرام', '2026-12-06T10:00:00Z');
  p2 := clinic_reception.bsms_parse('vezeeta', 'حجز جديد: مريض تجريبي - ٠١٥٠٠٠٠٠٠٠١ - اليوم ١٢/٣ - ٨:٠٥ م - حدائق الأهرام - دكتورة دينا حسنى', '2026-12-03T08:00:00Z');
  p3 := clinic_reception.bsms_parse('clinidu', 'حجزجديد على عيادة عيادة الدكتور دينا حسني, 2026-12-03  من الساعه 08:00 م - 11:59 م, مريض تجريبي, +201100000001', '2026-12-03T08:00:00Z');
  insert into bmv values ('1 parser', p1->>'day' = '2026-12-07' and p1->>'time_from' = '18:00' and p2->>'day' = '2026-12-03' and p2->>'time_from' = '20:05'
    and p2->>'phone' = '01500000001' and p3->>'phone' = '01100000001' and p3->>'time_to' = '23:59', p1::text || ' | ' || p2::text || ' | ' || p3::text);
  p4 := clinic_reception.bsms_parse('vezeeta', 'تغير حجز مريض تجريبي من غدا ١١/٢٧ إلى غدا ١١/٢٨ - حدائق الأهرام - دكتور أحمد سمير فى عيادات عيادات سونو التخصصية', '2026-11-26T18:00:00Z');
  insert into bmv values ('1b change parser', p4->>'kind' = 'change' and p4->>'old_day' = '2026-11-27' and p4->>'new_day' = '2026-11-28' and p4->>'doctor' = 'أحمد سمير', p4::text);
  select a.* into ap from clinic_reception.appointments a where a.workspace_id = ws and a.status = 'booked' and a.starts_at > now() order by a.starts_at limit 1;
  if ap.id is null then insert into bmv values ('2 match a real booking', true, 'no future booking — skipped');
  else
    select p.name into doc from clinic_reception.providers p where p.id = ap.provider_id;
    dy := (ap.starts_at at time zone 'Africa/Cairo')::date;
    update clinic_reception.patients set phone = '01500000099' where id = ap.patient_id;
    execute 'set local role service_role';
    r := public.vezeeta_sms_ingest(repeat('e', 64), 'Clinido', 'حجزجديد على عيادة الدكتور ' || regexp_replace(doc, '^(د\.\s*|د\s+|دكتور[ةه]?\s+)', '') || ', ' || dy || '  من الساعه 08:00 م - 11:59 م, مريض تجريبي, +201500000099', now(), 'clinidu');
    execute 'reset role';
    select * into v from public.vezeeta_sms where id = (r->>'id')::uuid;
    insert into bmv values ('2 match a real booking', v.match_state in ('matched', 'ambiguous') and (v.match_state <> 'matched' or v.appointment_id = ap.id),
      'state ' || v.match_state || ' · ' || coalesce(v.match_note, '-') || ' · doctor ' || doc);
    select rp.name into pn from clinic_reception.patients rp where rp.id = ap.patient_id; st0 := ap.starts_at;
    execute 'set local role service_role';
    r := public.vezeeta_sms_ingest(repeat('d', 64), 'Vezeeta', 'تغير حجز ' || pn || ' من غدا ' || extract(month from dy) || '/' || extract(day from dy) || ' إلى غدا '
      || extract(month from dy + 1) || '/' || extract(day from dy + 1) || ' - حدائق الأهرام - دكتور ' || regexp_replace(doc, '^(د\.\s*|د\s+|دكتور[ةه]?\s+)', '') || ' فى عيادات سونو', now(), 'vezeeta');
    execute 'reset role';
    select * into v from public.vezeeta_sms where id = (r->>'id')::uuid;
    insert into bmv values ('2b change SMS', v.kind = 'change' and v.status = 'new' and v.match_state in ('matched', 'ambiguous')
      and (v.match_state <> 'matched' or (v.appointment_id = ap.id and v.match_note = 'تغيير ميعاد من فيزيتا — حدّث ماسا/الحجز'))
      and (select starts_at from clinic_reception.appointments where id = ap.id) = st0,
      'state ' || v.match_state || ' · ' || coalesce(v.match_note, '-'));
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  sw := public.booking_sms_sweep(ws);
  l := public.vezeeta_sms_list(ws, null, 20);
  execute 'reset role';
  insert into bmv values ('3 reception sweep + list', (sw->>'ok')::boolean and (jsonb_array_length(l) = 0 or (l->0) ? 'match_state'), sw::text);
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
    begin
      execute 'set local role authenticated'; sw := public.booking_sms_sweep(ws); execute 'reset role';
      insert into bmv values ('4 designer refused', false, 'NOT refused');
    exception when others then execute 'reset role'; insert into bmv values ('4 designer refused', true, sqlerrm);
    end;
  else insert into bmv values ('4 designer refused', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from bmv order by step;
do $$ begin if exists (select 1 from bmv where not ok) then raise exception 'booking_sms_match live check failed'; end if; end $$;
rollback;

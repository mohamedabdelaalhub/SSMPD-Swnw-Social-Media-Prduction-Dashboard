-- Live dry-run (rolled back) of 20261206520000_booking_sms_samples.sql: the migration body verbatim, then:
--   1. the real sample FORMATS (made-up names / phones) read right: فيزيتا «غدا ١٢/٦» + Latin name, اكشف «اليوم 6/12 … دكتورة …،», كلينيدو
--      doctor of several words, and the older new / change / cancel samples;
--   2. a made-up اكشف bill ingested → «مش حجز» (ignored), no card, not in reception's list (a PLAIN reception account lists).
-- Nothing stays: ROLLBACK at the end.
begin;

do $$ begin
  if to_regprocedure('clinic_reception.bsms_day_md(integer,integer,timestamp with time zone)') is null then
    raise exception 'طبّق 20261206500000 الأول'; end if;
end $$;

create or replace function clinic_reception.bsms_parse(p_source text, p_body text, p_ref timestamptz) returns jsonb language plpgsql stable as $$
declare t text := regexp_replace(clinic_reception.bsms_digits(p_body), '\s+', ' ', 'g'); m text[]; src text; d date;
  order_ text[] := array[coalesce(p_source, 'vezeeta')] || array['akshef', 'vezeeta', 'clinidu'];
  d2 date;
begin
  -- a bill / invoice from the platform (اكشف «تم اصدار فاتورة شهر … بقيمة … ج.م …») is never a booking
  if t ~ 'فاتور[ةه]' and t !~ 'حجز' then return jsonb_build_object('kind', 'invoice', 'format', 'invoice'); end if;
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
      m := regexp_match(t, 'حجز جديد:\s*([^-]+)-\s*([+0-9 ]+)-\s*(اليوم|غد[اًا]+|بكر[ةه])?\s*([0-9]{1,2})/([0-9]{1,2})\s*-\s*([0-9]{1,2}):([0-9]{2})\s*(ص|م)\S*\s*-\s*([^-]+)-\s*(د\.?|دكتور[ةه]?)\s*([^,،]+)');
      if m is not null then
        d := clinic_reception.bsms_day_md(m[4]::int, m[5]::int, p_ref);   -- فيزيتا writes month/day (١٢/٣ = 3 Dec)
        if d is not null then return jsonb_build_object('kind', 'booking', 'format', 'vezeeta', 'patient_name', btrim(m[1]), 'phone', clinic_reception.bsms_phone(m[2]),
          'day', d, 'time_from', clinic_reception.bsms_hm(m[6]::int, m[7]::int, m[8]), 'time_to', null, 'doctor', btrim(m[11]), 'branch', btrim(m[9])); end if;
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

create or replace function clinic_reception.bsms_on_insert() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb;
begin
  begin
    p := clinic_reception.bsms_parse(new.source, new.body, coalesce(new.sent_at, new.received_at));
    if p->>'kind' = 'invoice' then   -- not a booking: kept as it came, «مش حجز», out of reception's list, no card
      update public.vezeeta_sms set parsed = p, kind = 'other', status = 'ignored', match_state = 'unread',
        match_note = 'فاتورة من ' || clinic_reception.bsms_label(new.source) || ' — مش حجز' where id = new.id;
      return new;
    end if;
    update public.vezeeta_sms set parsed = p, kind = coalesce(p->>'kind', 'other'),
      match_state = case when p is null then 'unread' else 'pending' end where id = new.id;
    perform clinic_reception.bsms_match(new.id);
  exception when others then raise warning 'bsms_on_insert skipped: %', sqlerrm;
  end;
  return new;
end $$;

create or replace function public.booking_sms_sweep(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); r record; n int := 0; p jsonb;
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  for r in select id, source, body, sent_at, received_at, parsed from public.vezeeta_sms
            where (match_state in ('pending', 'unread', 'ambiguous') or kind in ('change', 'cancel')) and status = 'new' and created_at > now() - interval '14 days' loop
    if r.parsed is null then
      p := clinic_reception.bsms_parse(r.source, r.body, coalesce(r.sent_at, r.received_at));
      if p->>'kind' = 'invoice' then
        update public.vezeeta_sms set parsed = p, kind = 'other', status = 'ignored', match_note = 'فاتورة من ' || clinic_reception.bsms_label(r.source) || ' — مش حجز' where id = r.id;
        continue;
      end if;
      if p is not null then update public.vezeeta_sms set parsed = p, kind = p->>'kind', match_state = 'pending' where id = r.id; end if;
    end if;
    perform clinic_reception.bsms_match(r.id); n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'checked', n);
end $$;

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
     where (p_status is null or v.status = p_status) and v.parsed->>'kind' is distinct from 'invoice'
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;

-- an invoice that came before this file: «مش حجز»
update public.vezeeta_sms set parsed = jsonb_build_object('kind', 'invoice', 'format', 'invoice'), kind = 'other', status = 'ignored',
       match_note = 'فاتورة من ' || clinic_reception.bsms_label(source) || ' — مش حجز'
 where status = 'new' and parsed is null and body ~ 'فاتور[ةه]' and body !~ 'حجز';

create temp table bsv(step text, ok boolean, detail text) on commit drop;
grant all on bsv to authenticated, service_role;
do $$
declare p1 jsonb; p2 jsonb; p3 jsonb; p4 jsonb; p5 jsonb; p6 jsonb; r jsonb; v public.vezeeta_sms%rowtype; ws uuid; rec_admin uuid; rec_uid uuid; l jsonb;
begin
  p1 := clinic_reception.bsms_parse('akshef', 'إكشف: لديك حجز جديد: مريض تجريبي - 01100000001 - الميعاد: اليوم 6/12 من: 8:00 مساءً - الى:11:45 مساءً دكتورة دينا حسني، حدائق الاهرام', '2026-12-06T10:00:00Z');
  p2 := clinic_reception.bsms_parse('vezeeta', 'حجز جديد: Test Patient - ٠١٠٠٠٠٠٠٠٠١ - غدا ١٢/٦ - ٨:٠٠ م - حدائق الأهرام - دكتورة دينا حسني', '2026-12-05T10:00:00Z');
  p3 := clinic_reception.bsms_parse('vezeeta', 'حجز جديد: مريض تجريبي - ٠١٠٠٠٠٠٠٠٠١ - اليوم ١٢/٥ - ٨:٠٠ م - حدائق الأهرام - دكتورة الهام قدري', '2026-12-05T10:00:00Z');
  p4 := clinic_reception.bsms_parse('clinidu', 'حجزجديد على عيادة عيادة الدكتور آيه مفتاح شعبان, 2026-12-04 من الساعه 06:00 م - 10:00 م, مريض تجريبي, +201100000001', '2026-12-04T08:00:00Z');
  p5 := clinic_reception.bsms_parse('vezeeta', 'تغير حجز مريض تجريبي من غدا ١١/٢٧ إلى غدا ١١/٢٨ - حدائق الأهرام - دكتور أحمد سمير فى عيادات', '2026-11-26T18:00:00Z');
  p6 := clinic_reception.bsms_parse('clinidu', 'قام المريض مريض تجريبي بإلغاء موعده في عيادة عيادة الدكتور دينا حسني بتاريخ 03-12-2026', '2026-12-02T18:00:00Z');
  insert into bsv values ('1 samples', p1->>'day' = '2026-12-06' and p1->>'doctor' = 'دينا حسني' and p1->>'time_to' = '23:45'
    and p2->>'day' = '2026-12-06' and p2->>'patient_name' = 'Test Patient' and p2->>'phone' = '01000000001'
    and p3->>'day' = '2026-12-05' and p3->>'doctor' = 'الهام قدري' and p4->>'doctor' = 'آيه مفتاح شعبان' and p4->>'time_from' = '18:00'
    and p5->>'kind' = 'change' and p6->>'kind' = 'cancel', p1::text || ' | ' || p2::text || ' | ' || p3::text || ' | ' || p4::text);
  execute 'set local role service_role';
  r := public.vezeeta_sms_ingest(repeat('f', 64), 'ekshef', 'تم اصدار فاتورة شهر نوفمبر بقيمة 1 ج.م الدفع والتفاصيل من هنا: https://ekshef.com/payment.php?x=test', now(), 'akshef');
  execute 'reset role';
  select * into v from public.vezeeta_sms where id = (r->>'id')::uuid;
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
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  perform public.booking_sms_sweep(ws);
  l := public.vezeeta_sms_list(ws, null, 500);
  execute 'reset role';
  insert into bsv values ('2 bill = «مش حجز», hidden, no card', v.status = 'ignored' and v.kind = 'other' and v.parsed->>'kind' = 'invoice'
    and not exists (select 1 from jsonb_array_elements(l) e where e->>'id' = v.id::text)
    and not exists (select 1 from public.booking_notices b where b.created_at >= now() and b.source_key = 'akshef'),
    coalesce(v.match_note, '-') || ' · list ' || jsonb_array_length(l));
end $$;
select step, ok, detail from bsv order by step;
do $$ begin if exists (select 1 from bsv where not ok) then raise exception 'booking_sms_samples live check failed'; end if; end $$;
rollback;

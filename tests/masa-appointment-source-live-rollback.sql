-- Live dry-run for 20261202200000_masa_appointment_source.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept.
-- Output: ONE table (step, value) — counts only, no patient data.
--  1) BEFORE: appointment sources (last 30 days), Masa bookings with a method (is the agent sending booking_method_id?)
--  2) the migration body (between the markers, without begin / commit) — its backfill runs here
--  3) AFTER: sources (last 30 days), audit rows written, completed/cancelled left for «تصحيح المصدر»
--  4) forward check: one booked 'unknown' Masa-linked appointment whose Masa row has NO method gets method 6 (Vezeeta) → source vezeeta
--  5) P1: builds two new Vezeeta bookings (manual with the required source / from Masa method 6) → arrived → executed by a reception
--     user → doctor fee after the platform cut (platform_doctor_fee)
begin;
set local lock_timeout = '5s';
create temp table mas_live(n serial, step text, value text);
insert into mas_live(step, value)
  select 'before · source ' || source, count(*)::text from clinic_reception.appointments where created_at > now() - interval '30 days' group by source;
insert into mas_live(step, value)
  select 'before · masa_bookings 30d total / with method id / with kind / clinido rows',
    count(*) || ' / ' || count(booking_method_id) || ' / ' || count(source_kind) || ' / ' || count(*) filter (where source_kind = 'clinido')
  from clinic_reception.masa_bookings where created_at > now() - interval '30 days';
insert into mas_live(step, value)
  select 'before · unknown appts linked to Masa (status ' || a.status || ') · masa group ' ||
         coalesce(clinic_reception.masa_source_group(m.booking_method_id, m.source_kind), 'no masa row'), count(*)::text
    from clinic_reception.external_bookings e join clinic_reception.appointments a on a.id = e.appointment_id
    left join clinic_reception.masa_bookings m on m.official_booking_id = coalesce(nullif(e.official_booking_id, ''), case when e.source = 'masa' then e.external_id end)
   where a.source = 'unknown' and a.created_at > now() - interval '30 days' group by 1;
-- >>> BEGIN migration body <<<
-- «مصدر الحجز من ماسا يوصل للحجز نفسه» (owner 2026-12-02: 407 of ~500 appointments in 30 days were source 'unknown', so the
-- month-end platform claims — clinic_finance.month_end_parties vezeeta / clinidu / akshef / kafaret, platform_cut, finance claims —
-- missed most platform bookings).
-- Cause (code): clinic_reception.auto_book_one books every Masa booking with
--   src := case b.source when 'masa' then 'unknown' ...                (20261120130000, line 353)
-- and auto_book_place_day_only / set_time send 'source','unknown'     (20261122330000). 20261201250000 stores Masa's booking method
-- on clinic_reception.masa_bookings only; nothing ever copied it to clinic_reception.appointments.source. Masa id 11 was also mapped
-- to 'clinido' while finance uses 'clinidu'.
-- This file (no booking function body is patched — the fix sits beside them, so every existing booking rule still applies):
--   * clinic_reception.masa_source_kind(11) = 'clinidu'; masa_bookings.source_kind check accepts 'clinidu' (old 'clinido' rows are
--     renamed); masa_import accepts an agent 'clinido' and stores 'clinidu'. Previous definitions saved in auto_time_saved_defs.
--   * clinic_reception.masa_appointment_source(group) — Masa group → reception booking source:
--       vezeeta→vezeeta · akshef→akshef · clinidu→clinidu · facebook→facebook · social→facebook · whatsapp→whatsapp · phone→phone ·
--       website→website · doctor_referral (id 3 or a doctor 14-56)→referral · clinic→walk_in · anything else → null (left as is).
--   * clinic_reception.masa_apply_source(external_booking, include_done): copies that source onto the linked appointment ONLY when
--     the appointment's source is still 'unknown' (a source staff chose is never overwritten), and — unless include_done — only while
--     the appointment is booked / arrived (an executed visit's doctor fee was already computed; those go through «تصحيح المصدر»).
--     source_evidence is NOT touched ('tracked' is reserved for ad tracking). Money, fees, invoices: untouched.
--     Every change → clinic_reception.audit 'masa_source_applied' {from, to, masa id, method id/text, via}, actor = the auto-booking
--     system account.
--   * triggers: external_bookings (appointment linked / re-linked) and masa_bookings (method arrives / changes later) call it, inside
--     an exception block — a source write never blocks a booking or an import.
--   * one-time backfill at apply: every unknown booked / arrived appointment linked to a Masa booking that has a known method.
--     Completed / cancelled ones are only COUNTED (notice) — they belong to the «تصحيح المصدر» list (request → finance approval).
-- Rollback: supabase/rollbacks/20261202200000_masa_appointment_source.rollback.sql
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.masa_source_kind(int)') is null or to_regprocedure('clinic_reception.masa_source_group(int,text)') is null
     or to_regprocedure('clinic_reception.fallback_api_before_source(text,jsonb)') is null
     or to_regclass('clinic_reception.auto_time_saved_defs') is null or to_regclass('clinic_reception.auto_book_settings') is null then
    raise exception 'طبّق 20261201250000 (مصدر حجوزات ماسا) الأول';
  end if;
  if to_regprocedure('clinic_reception.masa_apply_source(uuid,boolean)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  insert into clinic_reception.auto_time_saved_defs values
    ('masa_source_kind_before_appt_source', pg_get_functiondef('clinic_reception.masa_source_kind(int)'::regprocedure)),
    ('fallback_api_before_appt_source', pg_get_functiondef('public.clinic_reception_fallback_api(text,jsonb)'::regprocedure));
end $$;

-- 1) clinido → clinidu (one spelling across the system)
do $$ declare c text; begin
  for c in select conname from pg_constraint where conrelid = 'clinic_reception.masa_bookings'::regclass and contype = 'c'
      and pg_get_constraintdef(oid) like '%source_kind%' loop
    execute format('alter table clinic_reception.masa_bookings drop constraint %I', c);
  end loop;
end $$;
update clinic_reception.masa_bookings set source_kind = 'clinidu' where source_kind = 'clinido';
alter table clinic_reception.masa_bookings add constraint masa_bookings_source_kind_check check (source_kind in
  ('facebook','doctor_referral','phone','vezeeta','whatsapp','clinic','clinidu','akshef','website','social'));

create or replace function clinic_reception.masa_source_kind(p_id int) returns text language sql immutable as $$
  select case p_id when 1 then 'facebook' when 3 then 'doctor_referral' when 5 then 'phone' when 6 then 'vezeeta' when 7 then 'whatsapp'
    when 8 then 'clinic' when 11 then 'clinidu' when 12 then 'akshef' when 13 then 'website' when 43 then 'social' end $$;
revoke all on function clinic_reception.masa_source_kind(int) from public, anon;

create or replace function public.clinic_reception_fallback_api(p_op text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; it jsonb; oid text; v_id int; v_m text; v_k text; v_ak text;
begin
  r := clinic_reception.fallback_api_before_source(p_op, p_payload);
  if p_op = 'masa_import' and coalesce((r->>'ok')::boolean, true) and jsonb_typeof(p_payload->'items') = 'array' then
    for it in select value from jsonb_array_elements(p_payload->'items') loop
      if jsonb_typeof(it) <> 'object' or not (it ? 'booking_method_id' or it ? 'booking_method' or it ? 'source_kind') then continue; end if;
      oid := left(nullif(trim(it->>'official_booking_id'), ''), 80);
      if oid is null then continue; end if;
      v_id := case when coalesce(it->>'booking_method_id', '') ~ '^[0-9]{1,6}$' then (it->>'booking_method_id')::int end;
      v_m := left(nullif(trim(it->>'booking_method'), ''), 60);
      v_ak := case when it->>'source_kind' = 'clinido' then 'clinidu' else it->>'source_kind' end;
      v_k := coalesce(clinic_reception.masa_source_kind(v_id),
               case when v_id is null and v_ak in ('facebook','doctor_referral','phone','vezeeta','whatsapp','clinic','clinidu','akshef','website','social')
                    then v_ak end);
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

-- 2) Masa group → reception booking source (the keys the booking form and finance use)
create function clinic_reception.masa_appointment_source(p_group text) returns text language sql immutable as $$
  select case p_group when 'vezeeta' then 'vezeeta' when 'akshef' then 'akshef' when 'clinidu' then 'clinidu' when 'clinido' then 'clinidu'
    when 'facebook' then 'facebook' when 'social' then 'facebook' when 'whatsapp' then 'whatsapp' when 'phone' then 'phone'
    when 'website' then 'website' when 'doctor_referral' then 'referral' when 'clinic' then 'walk_in' end $$;
revoke all on function clinic_reception.masa_appointment_source(text) from public, anon, authenticated;

-- 3) copy the source onto the linked appointment (only an 'unknown' one)
create function clinic_reception.masa_apply_source(p_external uuid, p_include_done boolean default false) returns text
language plpgsql security definer set search_path = pg_catalog, public as $$
declare e clinic_reception.external_bookings%rowtype; m clinic_reception.masa_bookings%rowtype; a clinic_reception.appointments%rowtype;
        off text; src text; actor uuid;
begin
  select * into e from clinic_reception.external_bookings where id = p_external;
  if not found or e.appointment_id is null then return 'no_appointment'; end if;
  off := coalesce(nullif(e.official_booking_id, ''), case when e.source = 'masa' then e.external_id end);
  if off is null then return 'no_masa'; end if;
  select * into m from clinic_reception.masa_bookings where official_booking_id = off;
  if not found then return 'no_masa'; end if;
  src := clinic_reception.masa_appointment_source(clinic_reception.masa_source_group(m.booking_method_id, m.source_kind));
  if src is null then return 'no_source'; end if;
  select * into a from clinic_reception.appointments where id = e.appointment_id for update;
  if not found then return 'no_appointment'; end if;
  if m.workspace_id is not null and a.workspace_id <> m.workspace_id then return 'other_workspace'; end if;
  if coalesce(a.source, 'unknown') <> 'unknown' then return 'kept'; end if;
  if not p_include_done and a.status not in ('booked', 'arrived') then return 'done'; end if;
  update clinic_reception.appointments set source = src where id = a.id;
  select ad.id into actor from clinic_reception.auto_book_settings s join public.admins ad on ad.id = s.system_admin_id where s.id limit 1;
  if actor is not null then
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (a.workspace_id, actor, 'masa_source_applied', a.id, jsonb_build_object('from', 'unknown', 'to', src, 'status', a.status,
        'masa_id', off, 'method_id', m.booking_method_id, 'method', m.booking_method, 'kind', m.source_kind, 'external_booking_id', e.id,
        'via', case when p_include_done then 'backfill_done' when current_setting('ssmpd.masa_backfill', true) = '1' then 'backfill' else 'auto' end));
  end if;
  return 'applied';
end $$;
revoke all on function clinic_reception.masa_apply_source(uuid, boolean) from public, anon, authenticated;

create function clinic_reception.masa_source_ext_trg() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.appointment_id is not null then
    begin
      perform clinic_reception.masa_apply_source(new.id);
    exception when others then raise warning 'masa source skipped: %', sqlerrm;  -- never block the booking
    end;
  end if;
  return null;
end $$;
revoke all on function clinic_reception.masa_source_ext_trg() from public, anon, authenticated;
create trigger masa_source_to_appointment after insert or update of appointment_id on clinic_reception.external_bookings
  for each row execute function clinic_reception.masa_source_ext_trg();

create function clinic_reception.masa_source_masa_trg() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x uuid;
begin
  if new.booking_method_id is null and new.source_kind is null then return null; end if;
  for x in select e.id from clinic_reception.external_bookings e
      where e.appointment_id is not null
        and ((e.source = 'masa' and e.external_id = new.official_booking_id) or e.official_booking_id = new.official_booking_id) loop
    begin
      perform clinic_reception.masa_apply_source(x);
    exception when others then raise warning 'masa source skipped: %', sqlerrm;  -- never block the import
    end;
  end loop;
  return null;
end $$;
revoke all on function clinic_reception.masa_source_masa_trg() from public, anon, authenticated;
create trigger masa_source_to_appointment after insert or update of booking_method_id, source_kind on clinic_reception.masa_bookings
  for each row execute function clinic_reception.masa_source_masa_trg();

-- 4) one-time backfill (booked / arrived only); completed / cancelled ones are counted for «تصحيح المصدر»
do $$ declare x uuid; res text; n jsonb := '{}'; done_n int; begin
  perform set_config('ssmpd.masa_backfill', '1', true);
  for x in select e.id from clinic_reception.external_bookings e join clinic_reception.appointments a on a.id = e.appointment_id
      where coalesce(a.source, 'unknown') = 'unknown' and a.status in ('booked', 'arrived') order by a.starts_at loop
    begin
      res := clinic_reception.masa_apply_source(x);
    exception when others then res := 'error'; raise warning 'masa backfill %: %', x, sqlerrm;
    end;
    n := jsonb_set(n, array[res], to_jsonb(coalesce((n->>res)::int, 0) + 1));
  end loop;
  perform set_config('ssmpd.masa_backfill', '', true);
  select count(*) into done_n from clinic_reception.external_bookings e join clinic_reception.appointments a on a.id = e.appointment_id
    join clinic_reception.masa_bookings m on m.official_booking_id = coalesce(nullif(e.official_booking_id, ''), case when e.source = 'masa' then e.external_id end)
   where coalesce(a.source, 'unknown') = 'unknown' and a.status not in ('booked', 'arrived')
     and clinic_reception.masa_appointment_source(clinic_reception.masa_source_group(m.booking_method_id, m.source_kind)) is not null;
  raise notice 'masa source backfill (booked/arrived): %  — completed/cancelled still unknown with a known Masa source (for «تصحيح المصدر»): %', n, done_n;
end $$;
-- >>> END migration body <<<
insert into mas_live(step, value)
  select 'after · source ' || source, count(*)::text from clinic_reception.appointments where created_at > now() - interval '30 days' group by source;
insert into mas_live(step, value)
  select 'after · audit masa_source_applied via ' || (detail->>'via') || ' → ' || (detail->>'to'), count(*)::text
    from clinic_reception.audit where action = 'masa_source_applied' group by 1;
insert into mas_live(step, value) select 'after · masa_source_kind(11)', clinic_reception.masa_source_kind(11);
do $$ declare e uuid; m text; a uuid; s text; begin
  select x.id, coalesce(nullif(x.official_booking_id, ''), x.external_id), x.appointment_id into e, m, a
    from clinic_reception.external_bookings x join clinic_reception.appointments ap on ap.id = x.appointment_id
    join clinic_reception.masa_bookings mb on mb.official_booking_id = coalesce(nullif(x.official_booking_id, ''), case when x.source = 'masa' then x.external_id end)
   where ap.source = 'unknown' and ap.status = 'booked' and mb.booking_method_id is null and mb.source_kind is null limit 1;
  if e is null then insert into mas_live(step, value) values ('forward check', 'skipped — no candidate'); return; end if;
  update clinic_reception.masa_bookings set booking_method_id = 6, booking_method = 'Vezeeta (dry-run)', source_kind = 'vezeeta' where official_booking_id = m;
  select source into s from clinic_reception.appointments where id = a;
  insert into mas_live(step, value) values ('forward check · method arrives later → appointment source (expect vezeeta)', s);
end $$;
-- P1 (owner 2026-12-02 «المهم انها تشتغل صح في اللي جاي»): builds its own case inside this transaction (all rolled back):
--    the doctor + كشف/استشارة service of the latest live order that was executed with an agreement (no material deduction, no BOM),
--    a live patient, and a REAL reception user (Mazen if present). Two new bookings of that service:
--      a) MANUAL — Mazen books with source 'vezeeta' (the required source) through clinic_reception_command('book');
--      b) MASA   — an 'unknown' booking linked to a Masa booking whose method is 6 (Vezeeta) → the trigger sets the source.
--         (official id ZZ-DRY-FEE-B-<epoch>; the existing enqueue trigger's external_bookings row is linked, not inserted twice)
--    Each is arrived (visit + order rows as postgres, like the other fee dry-runs), then executed by the reception user, and the doctor
--    fee is compared with (net − Vezeeta's month_end_parties percent) × agreement rate. The unrelated shift guard is stubbed in this
--    transaction only if the reception user has no open shift.
do $$ declare rec uuid; rec_name text; me uuid; ws uuid; base record; pat uuid; svc record; slot timestamptz; r jsonb; err text;
  ap_a uuid; ap_b uuid; v uuid; o uuid; off text := 'ZZ-DRY-FEE-B-' || floor(extract(epoch from clock_timestamp()))::bigint; md int; pct numeric; g jsonb; x record; fee numeric; rate numeric; exp numeric; net numeric; src text;
begin
  select a.user_id, a.name, a.id into rec, rec_name, me from public.admins a where a.active and a.user_id is not null and coalesce(a.name, '') <> 'Admin Test'
     and public.has_role_for(a.id, 'reception') order by (a.name like '%مازن%') desc, a.id limit 1;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select o0.provider_id, o0.service_id into base
    from clinic_reception.orders o0 join clinic_reception.doctor_agreements g0 on g0.id = o0.agreement_id and not g0.deduct_material_cost
    join clinic_reception.services s on s.id = o0.service_id and s.active and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
    join clinic_reception.providers p on p.id = o0.provider_id and p.active
   where o0.workspace_id = ws and o0.status = 'completed' and coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S')
   order by o0.completed_at desc nulls last limit 1;
  select id, name, price, minutes into svc from clinic_reception.services where id = base.service_id;
  select id into pat from clinic_reception.patients where workspace_id = ws order by created_at desc limit 1;
  select percent into pct from clinic_finance.month_end_parties where key = 'vezeeta';
  select masa_doctor_id into md from clinic_reception.masa_doctor_links order by masa_doctor_id limit 1;
  if rec is null or base.provider_id is null or pat is null then
    insert into mas_live(step, value) values ('P1 fixture', 'skipped — ' || case when rec is null then 'no reception login' when pat is null then 'no patient'
      else 'no executed كشف with an agreement' end); return; end if;
  insert into mas_live(step, value) values ('P1 fixture', 'service ' || svc.name || ' · price ' || svc.price || ' · Vezeeta ' || coalesce(pct::text, 'NO PERCENT') || '%');
  -- a) Mazen books with source vezeeta at a free start in the doctor's hours
  select t into slot from clinic_reception.availability av
   cross join lateral generate_series(greatest(av.starts_at, date_trunc('hour', now()) + interval '1 hour'), av.ends_at - interval '30 minutes', interval '5 minutes') t
   where av.provider_id = base.provider_id and av.ends_at > now() + interval '2 hours' and av.starts_at < now() + interval '8 days'
     and not exists (select 1 from clinic_reception.appointments a where a.provider_id = base.provider_id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at < t + interval '40 minutes' and a.ends_at > t - interval '10 minutes')
   order by t limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec::text, true);
  begin r := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', base.provider_id, 'service_id', svc.id,
      'starts_at', slot, 'source', 'vezeeta', 'payer_kind', 'cash', 'same_day_ok', true), gen_random_uuid()); ap_a := (r->>'id')::uuid; err := 'ok';
  exception when others then err := sqlerrm; end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if ap_a is null then   -- a booking gate unrelated to the source (slot / Masa grid): the same row as postgres so the fee part still runs
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
      values (ws, pat, base.provider_id, svc.id, coalesce(slot, now() + interval '1 day'), coalesce(slot, now() + interval '1 day') + make_interval(mins => greatest(coalesce(svc.minutes, 15), 5)),
              'booked', 'vezeeta', me) returning id into ap_a;
  end if;
  insert into mas_live(step, value) values ('P1a Mazen books source vezeeta', err || ' · stored source ' || (select source from clinic_reception.appointments where id = ap_a));
  -- b) an unknown booking + a Masa booking with method 6 linked to it
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (ws, pat, base.provider_id, svc.id, coalesce(slot, now() + interval '1 day') + interval '3 hours', coalesce(slot, now() + interval '1 day') + interval '3 hours 15 minutes', 'booked', me)
    returning id into ap_b;
  insert into clinic_reception.masa_bookings(official_booking_id, workspace_id, masa_doctor_id, provider_id, starts_at, ends_at, booking_method_id, booking_method, source_kind)
    select off, ws, md, base.provider_id, a.starts_at, a.ends_at, 6, 'Vezeeta (dry-run)', 'vezeeta' from clinic_reception.appointments a where a.id = ap_b;
  -- the existing masa_bookings enqueue trigger may already have made the external_bookings row (source masa, external_id = off): link it
  insert into clinic_reception.external_bookings(source, external_id, official_booking_id, provider_id, day, starts_at, ends_at, state, appointment_id)
    select 'masa', off, off, base.provider_id, clinic_reception.cairo_day(a.starts_at), a.starts_at, a.ends_at, 'booked', a.id
      from clinic_reception.appointments a where a.id = ap_b
  on conflict (source, external_id) do update set appointment_id = excluded.appointment_id, state = 'booked', review_kind = null, reason = null, updated_at = now();
  insert into mas_live(step, value) values ('P1b Masa method 6 linked → stored source (expect vezeeta)', (select source from clinic_reception.appointments where id = ap_b));
  -- arrive both (visit + order rows as postgres) and execute as the reception user
  g := clinic_reception.shift_guard_state();
  if coalesce((g->>'locked')::boolean, false) then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
  end if;
  for x in select * from (values (ap_a, 'P1c manual vezeeta'), (ap_b, 'P1d Masa vezeeta')) t(ap, label) loop
    update clinic_reception.appointments set status = 'arrived', arrived_at = now() where id = x.ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, opened_by) values (ws, x.ap, pat, me) returning id into v;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by)
      select ws, v, s.id, base.provider_id, 1, s.price, to_jsonb(s), me from clinic_reception.services s where s.id = svc.id returning id into o;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec::text, true);
    begin r := public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o, 'provider_id', base.provider_id), gen_random_uuid()); err := 'ok';
    exception when others then err := sqlerrm; end;
    perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    select z.doctor_fee, g0.rate, round(z.price * z.quantity, 2) - round(z.price * z.quantity * z.discount / 100, 2), a.source
      into fee, rate, net, src
      from clinic_reception.orders z left join clinic_reception.doctor_agreements g0 on g0.id = z.agreement_id
      join clinic_reception.visits vv on vv.id = z.visit_id join clinic_reception.appointments a on a.id = vv.appointment_id where z.id = o;
    exp := round(greatest(0, net - round(net * coalesce(pct, 0) / 100, 2)) * rate / 100, 2);
    insert into mas_live(step, value) values (x.label || ' executed by ' || case when rec_name like '%مازن%' then 'Mazen' else 'a reception user' end,
      err || ' · source ' || coalesce(src, '?') || ' · net ' || coalesce(net::text, '?') || ' · rate ' || coalesce(rate::text, '?') || '% · fee ' || coalesce(fee::text, 'null') ||
      ' (expect ' || coalesce(exp::text, '?') || ')' || case when err = 'ok' and fee = exp and coalesce(pct, 0) > 0 then ' ✓ after the platform cut' else ' ✗' end);
  end loop;
end $$;
select step, value from mas_live order by n;
rollback;

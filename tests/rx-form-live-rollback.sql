-- Live dry-run of 20261222310000_rx_form_context.sql (the doctor's prescription form). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Needs 20261222300000_rx_portal_doses on the server (before that: tests/rx-form-with-doses-live-rollback.sql). Only invented rows made here are written; no real patient or
-- doctor is read out (the doctors' list is counted, never printed). «Today's case» is answered for the invented patient only, inside this transaction.
-- Output: ONE table, FAILURES FIRST. tests/rx-form-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint rx_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.patient_rx_items') is null or to_regprocedure('public.rx_item_doses(uuid)') is null then raise exception 'طبّق 20261222300000_rx_portal_doses أولًا'; end if;
  if to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('public.report_my_doctor_keys()') is null
     or to_regprocedure('public.patient_in_scope(uuid)') is null or to_regprocedure('public.instinct_not_ai()') is null
     or to_regclass('clinic_reception.visit_triage') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create or replace function public.rx_form_context(p_patient uuid, p_rx uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); is_full boolean; is_case boolean; is_author boolean; d jsonb; src text; docs jsonb; r public.patient_prescriptions; rx jsonb;
  lo timestamptz := public.staff_bd_lo(clinic_reception.business_day(now())); hi timestamptz := public.staff_bd_lo(clinic_reception.business_day(now()) + 1);
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_full := public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient);
  is_case := public.doctor_day_case_patient(p_patient);
  is_author := exists (select 1 from public.patient_prescriptions x where x.id = p_rx and x.patient_id = p_patient and x.created_by = me)
    and (is_case or public.has_archive_review_access() or public.can_access_leads());   -- wrote it and can still read it
  if not coalesce(is_full or is_case or is_author, false) or not public.instinct_not_ai()
     or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك كتابة روشتة لهذا المريض' using errcode = '42501'; end if;

  -- one doctor, or nobody
  select jsonb_agg(x), 'case' into d, src from (select distinct on (pr.doctor_key) pr.name, pr.department specialty from clinic_reception.appointments a
      join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id
     where rp.patient_id = p_patient and clinic_reception.doctor_day_own(a.id) order by pr.doctor_key, a.starts_at) x;
  if d is null then
    select jsonb_agg(x), 'account' into d, src from (select distinct on (btrim(p.doctor_key)) p.name, p.department specialty from clinic_reception.providers p
        join clinic_reception.workspaces w on w.id = p.workspace_id
       where w.mode = 'live' and p.active and btrim(p.doctor_key) in (select btrim(k) from public.report_my_doctor_keys() k) order by btrim(p.doctor_key), p.name) x;
  end if;
  if d is null then
    select jsonb_agg(x), 'visit' into d, src from (select distinct pr.name, pr.department specialty from clinic_reception.appointments a
        join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id join clinic_reception.workspaces w on w.id = a.workspace_id
       where rp.patient_id = p_patient and w.mode = 'live' and a.starts_at >= lo and a.starts_at < hi
         and a.status not in ('cancelled', 'no_show') and coalesce(a.source, '') <> 'sandbox') x;
  end if;
  if jsonb_array_length(coalesce(d, '[]'::jsonb)) = 1 then d := d->0 || jsonb_build_object('source', src); else d := null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('name', x.name, 'specialty', x.department) order by x.name), '[]'::jsonb) into docs
    from (select distinct on (btrim(p.doctor_key)) p.name, p.department from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
           where w.mode = 'live' and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null order by btrim(p.doctor_key), p.name) x;

  if p_rx is not null then
    select * into r from public.patient_prescriptions where id = p_rx and patient_id = p_patient;
    if r.id is null then raise exception 'الروشتة غير موجودة' using errcode = 'P0002'; end if;
    rx := jsonb_build_object('can_edit', coalesce(is_full or is_author, false),
      'portal_status', (select v.portal_status from public.patient_portal_visibility v where v.entity_type = 'prescription' and v.entity_id = r.id),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('line_id', i.line_id, 'kind', i.kind, 'per_day', i.per_day, 'left', z.n, 'next', to_char(z.a, 'YYYY-MM-DD"T"HH24:MI'))), '[]'::jsonb)
                  from public.patient_rx_items i cross join lateral (select count(*) n, min(q.at) a from public.rx_item_doses(i.id) q where q.at > v_now) z
                 where i.prescription_id = r.id and i.dose_until is null));
  end if;

  return jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'), 'doctor', d, 'doctors', docs, 'rx', rx,
    'allergies', (select coalesce(jsonb_agg(jsonb_build_object('text', z.t, 'from', z.f)), '[]'::jsonb) from (
        select coalesce(nullif(btrim(x->>'medication'), ''), 'مسجَّلة بلا تفاصيل') t, 'file' f from public.patient_medical_profile mp,
               jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]'::jsonb end) x
         where mp.patient_id = p_patient and x->>'name' = 'drug_allergies' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم')
        union all
        (select btrim(t.allergies), 'triage' from clinic_reception.visit_triage t join clinic_reception.patients rp on rp.id = t.patient_id
           join clinic_reception.workspaces w on w.id = t.workspace_id
          where rp.patient_id = p_patient and w.mode = 'live' and nullif(btrim(t.allergies), '') is not null order by t.updated_at desc limit 1)) z),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', (select jsonb_build_object('date', n.visit_date, 'name', n.template_name_snapshot, 'meals', n.meals) from public.patient_nutrition_visits n
        where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0 order by n.visit_date desc, n.id limit 1));
end $$;
revoke all on function public.rx_form_context(uuid, uuid) from public, anon;
grant execute on function public.rx_form_context(uuid, uuid) to authenticated;

create or replace function public.rx_author() returns trigger language plpgsql set search_path = pg_catalog, public as $$
begin
  if auth.uid() is not null then
    if tg_op = 'INSERT' then new.created_by := public.my_admin_id(); else new.created_by := old.created_by; end if;
  end if;
  return new;
end $$;
revoke all on function public.rx_author() from public, anon, authenticated;
drop trigger if exists rx_author on public.patient_prescriptions;
create trigger rx_author before insert or update on public.patient_prescriptions for each row execute function public.rx_author();

drop policy if exists "author update" on public.patient_prescriptions;
create policy "author update" on public.patient_prescriptions for update to authenticated
  using (created_by = public.my_admin_id() and (public.doctor_day_case_patient(patient_id) or public.has_archive_access() or public.has_archive_review_access()
         or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id)))
  with check (created_by = public.my_admin_id() and (public.doctor_day_case_patient(patient_id) or public.has_archive_access() or public.has_archive_review_access()
         or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id)));

-- >>> END migration body <<<
insert into dry select 'A1 anon cannot run it, staff can', 'false true', x, x = 'false true' from (select has_function_privilege('anon', 'public.rx_form_context(uuid,uuid)', 'execute')::text || ' ' || has_function_privilege('authenticated', 'public.rx_form_context(uuid,uuid)', 'execute')::text x) z;
insert into dry select 'A2 the restrictive policies are still on prescriptions', '2', count(*)::text, count(*) = 2 from pg_policies where schemaname = 'public' and tablename = 'patient_prescriptions' and permissive = 'RESTRICTIVE' and policyname in ('instinct_ai_block', 'patients_branch_scope');
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
-- An invented patient the way the live guards want it: a name of letters only, an age, and a phone nobody has («019» is no operator's prefix). The branch is given
-- here because it can never change afterwards.
create function pg_temp.patient(p_name text, p_branch uuid) returns uuid language plpgsql as $$ declare ph text; r uuid; begin
  loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients p where psychcare.phone(p.phone) = psychcare.phone(ph)); end loop;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values (p_name, ph, 30, p_branch, public.my_admin_id()) returning id into r; return r; end $$;
create or replace function public.doctor_day_case_patient(p_patient uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_patient is not null and p_patient = nullif(current_setting('t.case', true), '')::uuid and auth.uid() = nullif(current_setting('t.doc', true), '')::uuid $$;
do $$
declare boss uuid; boss_admin uuid; doc uuid; doc_admin uuid; sup uuid; p1 uuid; p2 uuid; mine uuid; other uuid; ln uuid := gen_random_uuid(); js jsonb; x text; n int; br uuid[]; home uuid; today text := to_char(public.rx_now(), 'YYYY-MM-DD');
begin
  select xr_a.id, xr_a.user_id into boss_admin, boss from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if boss is null then raise exception 'no super_admin account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role, no archive access of his own
  select xr_a.id, xr_a.user_id into doc_admin, doc from public.admins xr_a
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null and not coalesce(xr_a.has_archive_access, false)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if doc is null then insert into dry values ('D0 a plain doctor account', 'one', 'none: the doctor steps were not run', false); end if;
  -- the patients belong to the doctor's branch; a manager who is looking at another branch sees all of them for this transaction only
  perform pg_temp.act(doc); br := case when doc is not null then public.patient_branch_ids() end; home := coalesce(br[1], public.default_branch_id());
  perform pg_temp.act(boss); if public.patient_branch_ids() is not null and not (home = any(public.patient_branch_ids())) then delete from public.admin_active_branch where admin_id = boss_admin; end if;
  p1 := pg_temp.patient('مريض اختبار تراجع نموذج أول', home); p2 := pg_temp.patient('مريض اختبار تراجع نموذج ثان', home);
  js := jsonb_build_array(jsonb_build_object('id', ln, 'kind', 'drug', 'name', 'Demo Drug A', 'freq', 'd1', 'days', 5, 'start', public.rx_now()::date + 1, 'times', '["09:00"]'::jsonb));
  insert into public.patient_medical_profile(patient_id, chronic_conditions) values (p1, '[{"name":"drug_allergies","has":true,"medication":"دواء تجريبي د"}]');

  set local role authenticated;
  insert into public.patient_prescriptions(patient_id, created_by, lines) values (p1, boss_admin, js) returning id into other;
  js := public.rx_form_context(p1, other); reset role;
  insert into dry values ('C1 manager: the clock, no guessed doctor, may edit', today || ' null true', left(js->>'now', 10) || ' ' || (js->'doctor')::text || ' ' || (js#>>'{rx,can_edit}'), left(js->>'now', 10) = today and js->'doctor' = 'null' and (js#>>'{rx,can_edit}')::boolean);
  insert into dry values ('C2 allergy text as written, no portal account', 'دواء تجريبي د false', js#>>'{allergies,0,text}' || ' ' || (js->>'portal_active'), js#>>'{allergies,0,text}' = 'دواء تجريبي د' and js->>'portal_active' = 'false');
  insert into dry values ('C3 doses left, visible', '5 approved', (js#>>'{rx,items,0,left}') || ' ' || (js#>>'{rx,portal_status}'), js#>>'{rx,items,0,left}' = '5' and js#>>'{rx,portal_status}' = 'approved');
  insert into dry values ('C4 the center''s doctors are offered', '1 or more', jsonb_array_length(js->'doctors')::text, jsonb_array_length(js->'doctors') > 0);
  if doc is not null then
    perform pg_temp.act(doc); set local role authenticated;
    x := pg_temp.no(format('select public.rx_form_context(%L)', p2)); reset role; insert into dry values ('D1 a doctor, a patient who is not his', '42501', x, x like '42501%');
    perform set_config('t.case', p1::text, true); perform set_config('t.doc', doc::text, true); set local role authenticated;
    js := public.rx_form_context(p1); reset role; insert into dry values ('D2 the doctor of today''s case opens the form', 'opens', coalesce(js->>'now', 'null'), js ? 'now');
    set local role authenticated;
    insert into public.patient_prescriptions(patient_id, created_by, lines) values (p1, doc_admin, jsonb_build_array(jsonb_build_object('id', ln, 'kind', 'drug', 'name', 'Demo Drug B', 'freq', 'd1', 'days', 5, 'start', public.rx_now()::date + 1, 'times', '["09:00"]'::jsonb))) returning id into mine;
    update public.patient_prescriptions set lines = jsonb_set(lines, '{0,stopped}', 'true') where id = mine; get diagnostics n = row_count;
    insert into dry values ('D3 he stops a medicine in his own prescription', '1', n::text, n = 1);
    update public.patient_prescriptions set diagnosis = 'x' where id = other; get diagnostics n = row_count;
    insert into dry values ('D4 not in a prescription somebody else wrote', '0', n::text, n = 0);
    x := pg_temp.no(format('update public.patient_prescriptions set patient_id = %L where id = %L', p2, mine)); insert into dry values ('D5 he cannot move it to another patient', 'refused', x, x <> 'ALLOWED');
    update public.patient_prescriptions set created_by = boss_admin where id = mine; reset role;
    insert into dry select 'D6 the author never changes', 'same', case when created_by = doc_admin then 'same' else 'changed' end, created_by = doc_admin from public.patient_prescriptions where id = mine;
    set local role authenticated; insert into public.patient_prescriptions(patient_id, created_by, rx_text) values (p1, boss_admin, 'نص تجريبي') returning id into other; reset role;
    insert into dry select 'D7 nor claimed for somebody else on insert', 'the signed-in doctor', case when created_by = doc_admin then 'the signed-in doctor' else 'another' end, created_by = doc_admin from public.patient_prescriptions where id = other;
    set local role authenticated; delete from public.patient_prescriptions where id = mine; get diagnostics n = row_count;
    insert into dry values ('D8 no delete right', '0', n::text, n = 0);
    perform set_config('t.case', '', true); update public.patient_prescriptions set diagnosis = 'x' where id = mine; get diagnostics n = row_count; reset role;
    insert into dry values ('D9 he can no longer read this patient, so he cannot edit', '0', n::text, n = 0);
  end if;
  select xr_a.user_id into sup from public.admins xr_a where xr_a.active and xr_a.role = 'system_supervisor' and xr_a.user_id is not null
    and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner')) order by xr_a.created_at, xr_a.id limit 1;
  if sup is null then insert into dry values ('S1 read-only supervisor', 'no write', 'no such account (not tested)', true);
  else perform pg_temp.act(sup); set local role authenticated; n := 0;
    x := pg_temp.no(format('do $d$ declare k int; begin update public.patient_prescriptions set diagnosis = ''x'' where id = %L; get diagnostics k = row_count; if k = 0 then raise exception ''0 rows''; end if; end $d$', other)); reset role;
    insert into dry values ('S1 read-only supervisor', 'no write', x, x <> 'ALLOWED'); end if;
  perform pg_temp.act(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
drop policy if exists "author update" on public.patient_prescriptions;
drop trigger if exists rx_author on public.patient_prescriptions;
drop function if exists public.rx_author();
drop function if exists public.rx_form_context(uuid, uuid);
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: function and policy are gone', '0 0', x, x = '0 0' from (select (select count(*) from pg_proc where proname = 'rx_form_context') || ' ' || (select count(*) from pg_policies where tablename = 'patient_prescriptions' and policyname = 'author update') x) z;
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by coalesce(ok, false), step;
rollback;

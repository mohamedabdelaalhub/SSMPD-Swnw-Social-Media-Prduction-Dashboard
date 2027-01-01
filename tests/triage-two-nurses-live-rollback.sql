-- Live dry-run of 20261231950000_triage_two_nurses.sql: two nurses on one pre-examination check. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Invented only: two nurse accounts, one reception account, a patient, a doctor, a service and bookings made here. No real person or check is read or printed.
-- Works whether or not 20270101100000 (no empty check) is on the server. tests/triage-two-nurses-live-sql.cjs fails if the two bodies below differ from the files.
begin;
set local statement_timeout = '120s';
savepoint triage_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n int generated always as identity, step text, ok boolean, actual text);
create temp table defs as select p.oid, p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) h, p.proacl::text acl, p.proowner from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f';
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.triage_merge(uuid,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.nursing_before_cost(uuid,text,jsonb)') is null
     or md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> 'b6fc2858a954d60e7c4c44cca7d4d797' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;

-- one shape for a form, a row and a saved version, so that they can be compared. «اتقاس» with no number is no reading.
create function clinic_reception.triage_norm(p jsonb) returns jsonb
language sql immutable set search_path = pg_catalog as $$
  select jsonb_build_object(
    'vitals', (select jsonb_object_agg(k, case when s.st->>k = 'measured' and jsonb_path_exists(v.n, '$[*] ? (@ != null)') then jsonb_build_object('s', 'measured', 'v', v.n)
                                               when s.st->>k = 'refused' then '{"s": "refused"}' else '{"s": "not_done"}' end)
                 from unnest(clinic_reception.vital_keys()) k,
                      lateral (select jsonb_agg(nullif(p->>f, '')::numeric order by o) n from unnest(clinic_reception.vital_fields(k)) with ordinality x(f, o)) v),
    'text', (select jsonb_object_agg(f, nullif(btrim(p->>f), '')) from unnest(array['allergies', 'chief_complaint', 'chronic_other', 'chronic_meds', 'surgery_note', 'nursing_note']) f),
    'ans', jsonb_build_object('on_chronic_meds', (p->>'on_chronic_meds')::boolean, 'recent_surgery', (p->>'recent_surgery')::boolean),
    'dis', coalesce((select jsonb_agg(distinct left(btrim(x), 60)) from jsonb_array_elements_text(case when jsonb_typeof(p->'chronic_diseases') = 'array' then p->'chronic_diseases' else '[]' end) x
                      where btrim(x) <> ''), '[]'))
  from (select clinic_reception.vital_states_of(p) st) s
$$;

-- a saved version of the check, as it was after that save
create function clinic_reception.triage_at(p_appointment uuid, p_revision int) returns jsonb
language sql stable security definer set search_path = pg_catalog as $$
  select clinic_reception.triage_norm(coalesce((select l.snapshot - 'vital_states' from clinic_reception.visit_triage_log l
      where l.appointment_id = p_appointment and l.revision = p_revision and l.action in ('record', 'save_draft') order by l.id desc limit 1), '{}')
    || coalesce((select jsonb_build_object('vital_states', l.snapshot->'states') from clinic_reception.visit_triage_log l
      where l.appointment_id = p_appointment and l.revision = p_revision and l.action = 'vitals_kit' order by l.id desc limit 1), '{}'))
$$;

create function clinic_reception.triage_say(p_vital text, v jsonb) returns text
language sql immutable set search_path = pg_catalog as $$
  select case when v->>'s' = 'refused' then 'رفض المريض القياس' when v->>'s' <> 'measured' then 'لم يُقَس'
    when p_vital <> 'bp' then v->'v'->>0
    when v->'v'->>1 is null then 'الانقباضي ' || (v->'v'->>0) || ' فقط' when v->'v'->>0 is null then 'الانبساطي ' || (v->'v'->>1) || ' فقط'
    else (v->'v'->>0) || '/' || (v->'v'->>1) end
$$;

-- who recorded the value a vital has now, looking at the saves after p_base; the caller herself = another open form of hers, never «a colleague»
create function clinic_reception.triage_by(p_appointment uuid, p_base int, p_vital text, p_now jsonb) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  with r as (select l.revision, l.actor_id, clinic_reception.triage_at(p_appointment, l.revision)->'vitals'->p_vital = p_now same
               from clinic_reception.visit_triage_log l where l.appointment_id = p_appointment and l.revision > p_base and l.action in ('record', 'save_draft'))
  select case when r.actor_id = public.my_admin_id() then ' من نموذج آخر مفتوح بحسابك'
              else ' بواسطة ' || coalesce((select nullif(btrim(a.name), '') from public.admins a where a.id = r.actor_id), 'أحد أفراد التمريض') end
    from r where r.same and r.revision > coalesce((select max(x.revision) from r x where not x.same), p_base) order by r.revision limit 1
$$;

-- the payload to save: this nurse's form with everything recorded since she opened it put back; or 'refused' = the answer to send instead of saving
create function clinic_reception.triage_merge(p_workspace uuid, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := p_payload - array['kept', 'kept_values', 'form', 'refused']; ap uuid := (p_payload->>'appointment_id')::uuid; me uuid := public.my_admin_id();
  base_rev int := nullif(p_payload->>'base_revision', '')::int; t clinic_reception.visit_triage; own record;
  h jsonb; c jsonb; b jsonb; l jsonb; k jsonb; seen jsonb := '{}'; theirs jsonb := '{}'; x jsonb; y jsonb; f text; i int; moved boolean; covers boolean; within boolean;
  kept text[] := '{}'; vals jsonb := '{}'; clash text[] := '{}'; states jsonb; dis jsonb; line text; s text; o text; was text;
  names constant jsonb := '{"bp": "ضغط الدم", "pulse": "النبض", "temp": "الحرارة", "spo2": "نسبة الأكسجين", "weight": "الوزن", "sugar": "سكر الدم"}';
  texts constant jsonb := '{"allergies": "الحساسية", "chief_complaint": "الشكوى الرئيسية", "chronic_other": "أمراض أخرى", "chronic_meds": "الأدوية المستمرة", "surgery_note": "العمليات", "nursing_note": "ملاحظات التمريض"}';
  sizes constant jsonb := '{"allergies": 300, "chief_complaint": 800, "chronic_other": 300, "chronic_meds": 500, "surgery_note": 500, "nursing_note": 800}';
begin
  -- who may not save is refused by the save itself, and is told nothing about the check here
  if ap is null or not (coalesce(clinic_reception.is_nurse(me) or clinic_reception.is_doctor_assistant(me), false) or public.has_role('super_admin') or public.has_role('general_manager')) then return p; end if;
  perform pg_advisory_xact_lock(hashtextextended('visit_triage:' || ap, 0));   -- two saves at the same moment: the second one sees the first
  h := clinic_reception.triage_norm(p);
  select * into t from clinic_reception.visit_triage where appointment_id = ap and workspace_id = p_workspace;
  if found and base_rev is null then   -- a page opened before this release
    if h <> clinic_reception.triage_norm(to_jsonb(t)) then
      raise exception 'لم يُحفظ الفحص: هذه الصفحة مفتوحة من قبل التحديث، ويوجد فحص محفوظ لهذا المريض ببيانات مختلفة. انقل ما كتبته، ثم حدّث الصفحة وافتح الفحص من جديد.'; end if;
    return case when t.status = 'recorded' then p || '{"status": "recorded"}' else p end;
  end if;
  if t.appointment_id is null or base_rev = t.revision then
    return p || jsonb_build_object('form', jsonb_build_object('key', p->'form_key', 'base', base_rev, 'sent', h, 'theirs', '{}'::jsonb)); end if;

  -- c = the check now, b = as she opened it, l = after the last save of this same form (or b), k = what this form last sent (or b),
  -- seen = what others had recorded when this same form was saved last
  c := clinic_reception.triage_norm(to_jsonb(t)); b := clinic_reception.triage_at(ap, base_rev); l := b; k := b;
  select g.revision, g.snapshot->'form' form into own from clinic_reception.visit_triage_log g
   where g.appointment_id = ap and g.action = 'vitals_kit' and g.actor_id = me and g.revision > base_rev
     and g.snapshot->'form'->>'base' = base_rev::text and g.snapshot->'form'->>'key' is not distinct from p->>'form_key' order by g.id desc limit 1;
  if found then l := clinic_reception.triage_at(ap, own.revision); k := own.form->'sent'; seen := own.form->'theirs'; end if;

  states := clinic_reception.vital_states_of(p);
  foreach f in array clinic_reception.vital_keys() loop
    x := h->'vitals'->f; y := c->'vitals'->f; moved := y <> l->'vitals'->f;
    continue when not (moved or seen ? f);                                       -- nobody else touched it: hers, a cleared box included
    if x = y then
      if y ? 'v' then theirs := theirs || jsonb_build_object(f, true); end if;
      continue;
    end if;
    if x <> (case when moved then k->'vitals'->f else b->'vitals'->f end) then   -- she wrote something in it
      if y ? 'v' and x ? 'v' then
        select bool_and(y->'v'->>n is null or y->'v'->n = x->'v'->n), bool_and(x->'v'->>n is null or y->'v'->n = x->'v'->n) into covers, within
          from generate_series(0, jsonb_array_length(y->'v') - 1) n;
        if covers then theirs := theirs || jsonb_build_object(f, true); continue; end if;   -- she completed the pressure her colleague had begun
        if not within then
          clash := clash || ((names->>f) || ': المسجّل ' || clinic_reception.triage_say(f, y) || coalesce(clinic_reception.triage_by(ap, base_rev, f, y), '')
            || '، والمكتوب في نموذجك ' || clinic_reception.triage_say(f, x));
          continue;
        end if;
      elsif x ? 'v' or not (y ? 'v' or y->>'s' = 'refused') then continue;       -- her reading replaces «رفض» / «متعملش»
      end if;
    end if;
    kept := kept || f; vals := vals || jsonb_build_object(f, clinic_reception.triage_say(f, y)); theirs := theirs || jsonb_build_object(f, true);
    states := states || jsonb_build_object(f, y->'s');
    for i in 1 .. cardinality(clinic_reception.vital_fields(f)) loop p := p || jsonb_build_object((clinic_reception.vital_fields(f))[i], y->'v'->(i - 1)); end loop;
  end loop;
  if t.status = 'recorded' then p := p || '{"status": "recorded"}'; end if;

  foreach f in array array['on_chronic_meds', 'recent_surgery'] loop              -- «نعم» stays when the two answers differ
    moved := c->'ans'->f <> l->'ans'->f;
    continue when not (moved or seen ? f);
    x := h->'ans'->f; y := case when moved then c->'ans'->f else seen->f end;
    if x <> y and x <> 'null' and x <> (case when moved then k->'ans'->f else b->'ans'->f end) then
      continue when y = 'null';
      y := 'true';
    end if;
    theirs := theirs || jsonb_build_object(f, case when moved then c->'ans'->f else seen->f end);
    if x <> y then kept := kept || f; p := p || jsonb_build_object(f, y); end if;
  end loop;

  for f in select jsonb_object_keys(texts) loop
    moved := c->'text'->f <> l->'text'->f;
    continue when not (moved or seen ? f);
    s := h->'text'->>f; o := case when moved then c->'text'->>f else seen->>f end; was := case when moved then k->'text'->>f else b->'text'->>f end;
    continue when o is null and s is not null and s is distinct from was;         -- emptied by the colleague, written again by her
    theirs := theirs || jsonb_build_object(f, o);
    continue when s is not distinct from o;
    kept := kept || f;
    p := p || jsonb_build_object(f, case when s is null or s is not distinct from was then o else o || '، ' || s end);
  end loop;
  if nullif(btrim(p->>'chronic_meds'), '') is not null then p := p || '{"on_chronic_meds": true}'; end if;
  if nullif(btrim(p->>'surgery_note'), '') is not null then p := p || '{"recent_surgery": true}'; end if;

  select coalesce(jsonb_agg(d order by d), '[]') into dis from (
    select d from jsonb_array_elements_text(c->'dis') d where h->'dis' ? d or not k->'dis' ? d or coalesce(seen->'dis', '[]') ? d
    union select d from jsonb_array_elements_text(h->'dis') d where c->'dis' ? d or not k->'dis' ? d) q;
  if not (dis <@ (h->'dis') and (h->'dis') <@ dis) then kept := kept || 'chronic_diseases'::text; end if;
  theirs := theirs || jsonb_build_object('dis', (select coalesce(jsonb_agg(d), '[]') from jsonb_array_elements_text(dis) d
    where coalesce(seen->'dis', '[]') ? d or (c->'dis' ? d and not b->'dis' ? d and not k->'dis' ? d)));
  p := p || jsonb_build_object('chronic_diseases', dis);

  -- half a pressure kept from a colleague's draft cannot be told to the doctor as a reading: it goes to the notes as it was written, never dropped
  if cardinality(clash) = 0 and p->>'status' is distinct from 'draft' and 'bp' = any(kept) and (p->>'bp_sys' is null) <> (p->>'bp_dia' is null) then
    line := 'ضغط الدم: ' || (vals->>'bp') || '، قياس غير مكتمل' || coalesce(clinic_reception.triage_by(ap, base_rev, 'bp', c->'vitals'->'bp'), '');
    s := nullif(btrim(p->>'nursing_note'), '');
    theirs := theirs || jsonb_build_object('nursing_note', concat_ws('، ', case when h->'text'->'nursing_note' = b->'text'->'nursing_note' then s else theirs->>'nursing_note' end, line));
    p := p || jsonb_build_object('bp_sys', null, 'bp_dia', null, 'nursing_note', concat_ws('، ', s, line));
    states := states || jsonb_build_object('bp', h->'vitals'->'bp'->'s');
    vals := vals || jsonb_build_object('bp', (vals->>'bp') || '، في ملاحظات التمريض');
  end if;
  p := p || jsonb_build_object('vital_states', states);

  for f in select jsonb_object_keys(texts) loop
    if length(p->>f) > (sizes->>f)::int then clash := clash || ((texts->>f) || ': النصان معًا أطول من ' || (sizes->>f) || ' حرفًا، فاختصر النص'); end if;
  end loop;
  if cardinality(clash) > 0 then
    return jsonb_build_object('refused', jsonb_build_object('ok', false, 'conflict', true, 'revision', t.revision, 'kept', to_jsonb(kept), 'kept_values', vals,
      'triage', p - array['base_revision', 'form_key', 'appointment_id', 'kit_location_id'],
      'message', 'لم يُحفظ الفحص، فقد سُجّلت بيانات أحدث بعد فتحك للنموذج. ' || array_to_string(clash, '. ') || '. النموذج الآن محدّث وما كتبته باقٍ في مكانه: راجعه ثم احفظ.'));
  end if;
  return p || jsonb_build_object('kept', to_jsonb(kept), 'kept_values', vals, 'form', jsonb_build_object('key', p->'form_key', 'base', base_rev, 'sent', h, 'theirs', theirs));
end $$;
revoke all on function clinic_reception.triage_norm(jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.triage_at(uuid, int) from public, anon, authenticated;
revoke all on function clinic_reception.triage_say(text, jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.triage_by(uuid, int, text, jsonb) from public, anon, authenticated;
revoke all on function clinic_reception.triage_merge(uuid, jsonb) from public, anon, authenticated;

-- the same function: merge first (or answer with the two readings), keep what the form sent in the log, and hand back what was kept
do $$ declare d text := pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure); begin
  d := replace(d, '    states := clinic_reception.vital_states_of(p);', E'    p := clinic_reception.triage_merge(p_workspace, p);\n    if p ? ''refused'' then return p->''refused''; end if;\n    states := clinic_reception.vital_states_of(p);');
  d := replace(d, '(res->>''revision'')::int, jsonb_build_object(''states'', states) || rec);', '(res->>''revision'')::int, jsonb_build_object(''states'', states, ''form'', p->''form'') || rec);');
  d := replace(d, '    return res || jsonb_build_object(''vitals'', ', '    return res || jsonb_build_object(''kept'', coalesce(p->''kept'', ''[]''), ''kept_values'', coalesce(p->''kept_values'', ''{}''), ''vitals'', ');
  execute d;
  if md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> '1382174df39a02cf69d3580fdff72c7d' then
    raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- <<< body <<<
insert into dry(step, ok, actual) select '01 one function changed; its owner and rights as before', count(*) = 1 and bool_and(d.acl is not distinct from p.proacl::text and d.proowner = p.proowner), string_agg(d.f, ', ')
  from defs d join pg_proc p on p.oid = d.oid where d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '02 the new functions are closed to users', count(*) = 5 and not bool_or(has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')), count(*)::text
  from pg_proc p where p.pronamespace = 'clinic_reception'::regnamespace and p.proname in ('triage_norm', 'triage_at', 'triage_say', 'triage_by', 'triage_merge');

create function pg_temp.act_as(p_user uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
end $f$;
-- a save through the door the screen uses; a refusal comes back as {"error": …}
create function pg_temp.save(p_ws uuid, p_user uuid, p_ap uuid, p_base int, p_form jsonb) returns jsonb language plpgsql as $f$ begin
  perform pg_temp.act_as(p_user);
  return public.clinic_reception_nursing(p_ws, 'triage_save', '{"status": "recorded", "chronic_diseases": []}'::jsonb || p_form || jsonb_build_object('appointment_id', p_ap)
    || case when p_base is null then '{}' else jsonb_build_object('base_revision', p_base, 'form_key', p_user::text || p_base) end);
exception when others then return jsonb_build_object('error', sqlerrm);
end $f$;

do $$
declare at text := 'fixture'; ws uuid; u1 uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid(); a1 uuid; a2 uuid; a3 uuid; pat uuid := gen_random_uuid(); prov uuid := gen_random_uuid(); svc uuid := gen_random_uuid();
  ap uuid[] := '{}'; g uuid; i int; r jsonb; r2 jsonb; c clinic_reception.visit_triage;
begin
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  if ws is null then raise exception 'no live workspace'; end if;
  insert into auth.users(id, aud, role, email, created_at, updated_at) select x, 'authenticated', 'authenticated', 'tri-' || left(x::text, 8) || '@invalid.test', now(), now() from unnest(array[u1, u2, u3]) x;
  insert into public.admins(user_id, email, name, role, active) values (u1, 'tri-' || left(u1::text, 8) || '@invalid.test', 'ممرضة تجربة أولى', 'nursing', true) returning id into a1;
  insert into public.admins(user_id, email, name, role, active) values (u2, 'tri-' || left(u2::text, 8) || '@invalid.test', 'ممرضة تجربة ثانية', 'nursing', true) returning id into a2;
  insert into public.admins(user_id, email, name, role, active) values (u3, 'tri-' || left(u3::text, 8) || '@invalid.test', 'استقبال تجربة', 'reception', true) returning id into a3;
  -- the patient, the doctor, the service and the bookings: without their triggers, so that no message is prepared and no opening hour stops the run
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pat, ws, 'ZZ-TRI-' || left(pat::text, 8), 'مريض تجربة فحص', '', a3);
  insert into clinic_reception.providers select (jsonb_populate_record(null::clinic_reception.providers, to_jsonb(y) || jsonb_build_object('id', prov, 'name', 'طبيب تجربة فحص', 'doctor_key', null, 'department', 'قسم تجربة'))).*
    from clinic_reception.providers y where y.workspace_id = ws order by y.id limit 1;
  insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', svc, 'code', 'ZZ-TRI-' || left(svc::text, 8), 'name', 'خدمة تجربة فحص', 'department', 'قسم تجربة'))).*
    from clinic_reception.services y where y.workspace_id = ws order by y.id limit 1;
  for i in 1 .. 9 loop
    g := gen_random_uuid(); ap := ap || g;
    insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (g, ws, pat, prov, svc, now() + make_interval(mins => 30 * i), now() + make_interval(mins => 30 * i + 20), 'arrived', a3);
  end loop;
  execute 'set local session_replication_role = origin';

  at := '10 a colleague''s reading stays';
  r := pg_temp.save(ws, u1, ap[1], 0, '{"bp_sys": 180, "bp_dia": 110, "allergies": "مادة أ", "chronic_diseases": ["ضغط"]}');
  insert into dry(step, ok, actual) values ('10 the first check is saved', coalesce((r->>'ok')::boolean and (r->>'revision')::int = 1, false), r->>'error');
  r := pg_temp.save(ws, u2, ap[1], 0, '{"weight_kg": 71, "vital_states": {"bp": "refused"}}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[1];
  insert into dry(step, ok, actual) values ('11 an older form with «رفض» and empty boxes: the pressure, the allergy and the disease stay, the weight is added',
    (c.bp_sys, c.bp_dia, c.weight_kg, c.allergies, c.chronic_diseases, c.vital_states->>'bp') is not distinct from (180::smallint, 110::smallint, 71::numeric, 'مادة أ', array['ضغط'], 'measured'), coalesce(r->>'error', c.bp_sys || '/' || c.bp_dia));
  insert into dry(step, ok, actual) values ('12 the answer names what stayed', coalesce(r->'kept' @> '["bp", "allergies", "chronic_diseases"]' and r->'kept_values'->>'bp' = '180/110', false), r->>'kept');

  at := '20 two readings';
  r := pg_temp.save(ws, u1, ap[2], 0, '{"bp_sys": 180, "bp_dia": 110, "pulse": 88}'); r := pg_temp.save(ws, u2, ap[2], 0, '{"bp_sys": 150, "bp_dia": 90}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[2];
  insert into dry(step, ok, actual) values ('20 two different readings: nothing saved, both named with the colleague', coalesce(not (r->>'ok')::boolean and r->>'message' like '%180/110 بواسطة ممرضة تجربة أولى%150/90%' and c.bp_sys = 180 and c.revision = 1, false), coalesce(r->>'error', r->>'message'));
  insert into dry(step, ok, actual) values ('21 the current check comes back with her reading in the box', coalesce(r->'triage'->>'bp_sys' = '150' and r->'triage'->>'pulse' = '88', false), r->'triage'->>'pulse');
  r2 := pg_temp.save(ws, u2, ap[2], (r->>'revision')::int, r->'triage'); select * into c from clinic_reception.visit_triage where appointment_id = ap[2];
  insert into dry(step, ok, actual) values ('22 her next save on it goes through', coalesce((r2->>'ok')::boolean and c.bp_sys = 150 and c.pulse = 88, false), coalesce(r2->>'error', c.bp_sys::text));

  at := '30 two texts';
  r := pg_temp.save(ws, u1, ap[3], 0, '{"allergies": "بنسلين"}'); r := pg_temp.save(ws, u2, ap[3], 0, '{"allergies": "مفيش حساسية من بنسلين"}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[3];
  insert into dry(step, ok, actual) values ('30 two different allergy texts: both stay', c.allergies is not distinct from 'بنسلين، مفيش حساسية من بنسلين', coalesce(r->>'error', c.allergies));

  at := '40 the same form twice';
  r := pg_temp.save(ws, u1, ap[4], 0, '{"bp_sys": 180, "bp_dia": 110, "pulse": 80, "allergies": "مادة أ"}'); r := pg_temp.save(ws, u1, ap[4], 0, '{"bp_sys": 150, "bp_dia": 90}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[4];
  insert into dry(step, ok, actual) values ('40 the same form saved again wins, cleared boxes included, and nothing is blamed on a colleague', coalesce((r->>'ok')::boolean and r->'kept' = '[]' and c.bp_sys = 150 and c.pulse is null and c.allergies is null, false), coalesce(r->>'error', r->>'kept'));

  at := '50 a page opened before the release';
  r := pg_temp.save(ws, u1, ap[5], null, '{"bp_sys": 180, "bp_dia": 110}');
  insert into dry(step, ok, actual) values ('50 no revision, no check yet: saved', coalesce((r->>'ok')::boolean, false), r->>'error');
  r := pg_temp.save(ws, u2, ap[5], null, '{"weight_kg": 71}'); select * into c from clinic_reception.visit_triage where appointment_id = ap[5];
  insert into dry(step, ok, actual) values ('51 no revision, other content: refused with «حدّث الصفحة», nothing changed', coalesce(r->>'error' like '%حدّث الصفحة%' and c.bp_sys = 180 and c.revision = 1, false), coalesce(r->>'error', 'saved'));
  r := pg_temp.save(ws, u2, ap[5], null, '{"bp_sys": 180, "bp_dia": 110}');
  insert into dry(step, ok, actual) values ('52 no revision, the same content: saved', coalesce((r->>'ok')::boolean, false), r->>'error');

  at := '60 the up-to-date form';
  r := pg_temp.save(ws, u1, ap[6], 0, '{"bp_sys": 180, "bp_dia": 110, "allergies": "مادة أ", "pulse": 70}'); r := pg_temp.save(ws, u2, ap[6], 1, '{"pulse": 75}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[6];
  insert into dry(step, ok, actual) values ('60 a nurse who saw it all clears and corrects', coalesce((r->>'ok')::boolean and c.bp_sys is null and c.allergies is null and c.pulse = 75, false), coalesce(r->>'error', c.pulse::text));

  at := '70 half a pressure in a draft';
  r := pg_temp.save(ws, u1, ap[7], 0, '{"status": "draft", "bp_sys": 180}'); r := pg_temp.save(ws, u2, ap[7], 0, '{"weight_kg": 71}');
  select * into c from clinic_reception.visit_triage where appointment_id = ap[7];
  insert into dry(step, ok, actual) values ('70 a colleague''s half pressure does not stop her save, and its number is in the notes' || case when to_regprocedure('clinic_reception.triage_must_say(jsonb)') is null then '' else ' (with «no empty check»)' end,
    coalesce((r->>'ok')::boolean and c.status = 'recorded' and c.weight_kg = 71 and c.nursing_note like '%180 فقط%', false), coalesce(r->>'error', c.nursing_note));

  at := '80 who may save';
  r := pg_temp.save(ws, u1, ap[8], 0, '{"bp_sys": 180, "bp_dia": 110}'); r := pg_temp.save(ws, u3, ap[8], 0, '{"bp_sys": 150, "bp_dia": 90}');
  insert into dry(step, ok, actual) values ('80 reception is refused as before and is told no reading', coalesce(r ? 'error' and r->>'error' not like '%180%', false), coalesce(r->>'error', 'saved'));
  at := '81 the log';
  insert into dry(step, ok, actual) select '81 every saved version is in the log, the refused one is not', count(*) = 2, count(*)::text from clinic_reception.visit_triage_log lg where lg.appointment_id = ap[2] and lg.action = 'record';
exception when others then
  insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end;
  execute 'set local session_replication_role = origin';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure); begin
  if md5(d) <> '1382174df39a02cf69d3580fdff72c7d' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  d := replace(d, E'    p := clinic_reception.triage_merge(p_workspace, p);\n    if p ? ''refused'' then return p->''refused''; end if;\n', '');
  d := replace(d, '''states'', states, ''form'', p->''form'')', '''states'', states)');
  d := replace(d, '''kept'', coalesce(p->''kept'', ''[]''), ''kept_values'', coalesce(p->''kept_values'', ''{}''), ', '');
  execute d;
  if md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> 'b6fc2858a954d60e7c4c44cca7d4d797' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_reception.triage_merge(uuid, jsonb), clinic_reception.triage_by(uuid, int, text, jsonb), clinic_reception.triage_say(text, jsonb), clinic_reception.triage_at(uuid, int), clinic_reception.triage_norm(jsonb);
-- <<< rollback <<<
insert into dry(step, ok, actual) select '90 after the rollback file: every function as it was', count(*) = 0, count(*) || ' different' from defs d left join pg_proc p on p.oid = d.oid where p.oid is null or d.h <> md5(pg_get_functiondef(d.oid));
insert into dry(step, ok, actual) select '91 … and the new ones are gone', count(*) = 0, count(*)::text from pg_proc p where p.pronamespace = 'clinic_reception'::regnamespace and p.proname in ('triage_norm', 'triage_at', 'triage_say', 'triage_by', 'triage_merge');
select step, case when ok then 'PASS' else 'FAIL' end result, actual from dry order by coalesce(ok, false), n;
rollback;

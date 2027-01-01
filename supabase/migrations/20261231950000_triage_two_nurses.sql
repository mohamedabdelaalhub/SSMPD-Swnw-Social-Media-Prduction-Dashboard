-- Pre-examination check («الفحص قبل الكشف»): two nurses on one patient. What a colleague recorded is never lost, and nothing is decided in silence.
-- Before: triage_save wrote every box of the form over the row. A nurse whose form was opened before a colleague saved sent her empty
--   boxes too, so the blood pressure, the allergy, the complaint and the chronic diseases disappeared from the doctor's screen, silently.
-- Now: the form sends the revision it was opened on (base_revision) and a key of its own (form_key). When somebody saved after that revision:
--     a reading recorded meanwhile stays; an empty box, «رفض» or «متعملش» from the older form does not touch it, and the answer lists it («kept»)
--     · two different readings of one vital: NOTHING is saved. The answer (ok = false) names both readings and who recorded the other one, and carries the
--       current check with what this nurse wrote in it, so that her next save is made on the current check
--     · two different texts (allergy, medicines, operation, complaint, notes, other diseases): both stay, joined. No text is judged by its words
--     · chronic diseases are added up, «نعم» stays when the two answers differ, a recorded check does not fall back to a draft
--     · half a blood pressure left by a colleague's draft goes, as written, to the nursing notes when the check is told to the doctor.
--   The same form saved again (its first save landed, the answer was lost) is not a colleague: what she sends now wins, a cleared box included.
--   Same revision = she saw everything, so the save is as before, clearing a box included.
--   No revision = a page opened before this release: the same content is saved; a different one is refused with «حدّث الصفحة».
-- Unchanged: who may save, the log (every version stays in visit_triage_log; its vitals_kit row now also holds what the form sent), the measuring
--   supplies, signature, grants, search_path. No row is changed here.
-- Release: the new nursing-day-ops.js works on the old function too, but an old page is refused on a saved check once this file has run: screen first, or together.
-- Rollback: supabase/rollbacks/20261231950000_triage_two_nurses.rollback.sql — tests: tests/triage-two-nurses-sql.cjs, tests/triage-two-nurses-live-rollback.sql
begin;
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
notify pgrst, 'reload schema';
commit;

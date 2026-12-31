-- Pre-examination check («الفحص قبل الكشف»): the second nurse's save no longer wipes what the first one recorded.
-- Before: triage_save wrote every box of the form over the row. A nurse whose form was opened before a colleague saved sent her empty
--   boxes too, so the blood pressure, the allergy, the complaint and the chronic diseases disappeared from the doctor's screen, silently.
-- Now: the form sends the revision it was opened on (base_revision). When the row has moved on since (or an old open page sends no revision
--   and the last save is a colleague's), only what THIS nurse changed is written and the colleague's values stay:
--     a vital sign she did not touch keeps the colleague's reading · a text both of them wrote keeps both · an allergy is never replaced by «لا يوجد»
--     · chronic diseases are added up · a recorded check does not fall back to a draft. The answer lists what was kept («kept»), for the message.
--   Same revision = she saw everything, so the save is as before, clearing a box included.
-- Unchanged: who may save, the log (every version stays in visit_triage_log), the measuring supplies, signature, grants, search_path. No row is changed here.
-- Rollback: supabase/rollbacks/20261231950000_triage_two_nurses.rollback.sql — test: tests/triage-two-nurses-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.triage_merge(uuid,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.nursing_before_cost(uuid,text,jsonb)') is null
     or md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> 'b6fc2858a954d60e7c4c44cca7d4d797' then
    raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;

-- the payload with the colleague's newer values put back wherever this nurse changed nothing; the payload itself when there is nothing to merge
create function clinic_reception.triage_merge(p_workspace uuid, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := p_payload - 'kept'; ap uuid := (p_payload->>'appointment_id')::uuid; base_rev int := nullif(p_payload->>'base_revision', '')::int;
  t clinic_reception.visit_triage; cur jsonb; base jsonb; bst jsonb; states jsonb; kept text[] := '{}'; k text; f text; h text; b text; c text; touched boolean; dis text[];
begin
  if ap is null then return p; end if;
  perform pg_advisory_xact_lock(hashtextextended('visit_triage:' || ap, 0));   -- two saves at the same moment: the second one sees the first
  select * into t from clinic_reception.visit_triage where appointment_id = ap and workspace_id = p_workspace;
  if not found or base_rev = t.revision or (base_rev is null and t.nurse_id is not distinct from public.my_admin_id()) then return p; end if;
  cur := to_jsonb(t);
  select snapshot into base from clinic_reception.visit_triage_log where appointment_id = ap and revision = base_rev and action in ('record', 'save_draft') order by id desc limit 1;
  select snapshot->'states' into bst from clinic_reception.visit_triage_log where appointment_id = ap and revision = base_rev and action = 'vitals_kit' order by id desc limit 1;
  base := coalesce(base, '{}'); bst := coalesce(bst, '{}');

  states := clinic_reception.vital_states_of(p);
  foreach k in array clinic_reception.vital_keys() loop
    touched := states->>k <> coalesce(bst->>k, 'not_done');
    if states->>k = 'measured' then
      foreach f in array clinic_reception.vital_fields(k) loop touched := touched or nullif(p->>f, '')::numeric is distinct from (base->>f)::numeric; end loop;
    end if;
    continue when touched;
    foreach f in array clinic_reception.vital_fields(k) loop
      if cur->>f is not null and nullif(p->>f, '')::numeric is distinct from (cur->>f)::numeric and not k = any(kept) then kept := kept || k; end if;
      p := p || jsonb_build_object(f, cur->f);
    end loop;
    states := states || jsonb_build_object(k, coalesce(t.vital_states->>k, clinic_reception.vital_states_of(cur)->>k));
  end loop;
  p := p || jsonb_build_object('vital_states', states);

  foreach f in array array['on_chronic_meds', 'recent_surgery'] loop   -- «نعم» wins when the two answers differ
    if (p->>f)::boolean is not distinct from (base->>f)::boolean then p := p || jsonb_build_object(f, cur->f);
    elsif (cur->>f)::boolean is distinct from (base->>f)::boolean then p := p || jsonb_build_object(f, coalesce((p->>f)::boolean, false) or coalesce((cur->>f)::boolean, false)); end if;
  end loop;

  foreach f in array array['allergies', 'chief_complaint', 'chronic_other', 'chronic_meds', 'surgery_note', 'nursing_note'] loop
    h := nullif(btrim(p->>f), ''); b := nullif(btrim(base->>f), ''); c := nullif(btrim(cur->>f), '');
    continue when c is not distinct from h or c is not distinct from b;   -- the same, or the colleague did not touch it
    if h is not distinct from b or h is null then h := c;
    elsif c is null then null;                                            -- the colleague emptied it and she wrote it again
    elsif f = 'allergies' and public.allergy_none(h) then h := c;
    elsif f = 'allergies' and public.allergy_none(c) then continue;
    elsif position(c in h) > 0 then continue;
    elsif position(h in c) > 0 then h := c;
    else h := c || '، ' || h; end if;
    if c is not null then kept := kept || f; end if;
    p := p || jsonb_build_object(f, h);
  end loop;

  select coalesce(array_agg(x order by o), '{}') into dis from (
    select x, min(o) o from (select x, 1 o from unnest(t.chronic_diseases) x
        where not (coalesce(base->'chronic_diseases', '[]') ? x and not coalesce(p->'chronic_diseases', '[]') ? x)
      union all select btrim(x), 2 from jsonb_array_elements_text(coalesce(p->'chronic_diseases', '[]')) x where btrim(x) <> ''
        and not (coalesce(base->'chronic_diseases', '[]') ? x and not x = any(t.chronic_diseases))) y group by x) z;
  if exists (select 1 from unnest(dis) x where not coalesce(p->'chronic_diseases', '[]') ? x) then kept := kept || 'chronic_diseases'::text; end if;
  p := p || jsonb_build_object('chronic_diseases', to_jsonb(dis));
  if t.status = 'recorded' then p := p || jsonb_build_object('status', 'recorded'); end if;
  return p || jsonb_build_object('kept', to_jsonb(kept));
end $$;
revoke all on function clinic_reception.triage_merge(uuid, jsonb) from public, anon, authenticated;

-- the same function, two lines more: merge first, and hand back what was kept
do $$ declare d text := pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure); begin
  d := replace(d, '    states := clinic_reception.vital_states_of(p);', E'    p := clinic_reception.triage_merge(p_workspace, p);\n    states := clinic_reception.vital_states_of(p);');
  d := replace(d, '    return res || jsonb_build_object(''vitals'', ', '    return res || jsonb_build_object(''kept'', coalesce(p->''kept'', ''[]''), ''vitals'', ');
  execute d;
  if md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> '284cf6e97d56db58f29bf7abf2490d36' then
    raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

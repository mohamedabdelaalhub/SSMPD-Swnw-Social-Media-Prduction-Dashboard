-- Pre-examination check («الفحص قبل الكشف»): «حفظ وإبلاغ الدكتور» needs at least one reading or answer, and both numbers of the blood pressure.
-- Before: an empty form was saved as «تم الفحص» (the doctor opened an empty box), and 180 with the second number missing was saved and shown to nobody.
-- Now: a check that is told to the doctor (status recorded) is refused when it holds no reading, no answer and no pressed «رفض» / «متعملش»,
--   when only one of the two pressure numbers is there, and when a vital is marked «اتقاس» with no number.
-- Unchanged: a draft may stay half written, who may save, the ranges, the log, the measuring supplies, signature, grants, search_path. No row is changed here.
-- The rule sits in the innermost layer (clinic_reception.nursing_before_vitals), on one exact anchor: it holds whether or not 20261231950000
--   (two nurses on one check, which patches public.nursing_before_cost) has run, and it then judges the merged check.
-- Rollback: supabase/rollbacks/20270104140000_triage_not_empty.rollback.sql — test: tests/triage-not-empty-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.triage_must_say(jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('clinic_reception.nursing_before_vitals(uuid,text,jsonb)'::regprocedure)) <> '7a804cd2ef5e51e52cea05d3dcb2d73e' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
create function clinic_reception.triage_must_say(p jsonb) returns void
language plpgsql immutable set search_path = pg_catalog as $$
begin
  if (nullif(p->>'bp_sys', '') is null) <> (nullif(p->>'bp_dia', '') is null) or (p->'vital_states'->>'bp' = 'measured' and nullif(p->>'bp_sys', '') is null) then
    raise exception 'اكتب رقمين ضغط الدم، الانقباضي والانبساطي، أو اختار «رفض» أو «متعملش».'; end if;
  if exists (select 1 from (values ('pulse', 'pulse'), ('temp', 'temp_c'), ('spo2', 'spo2'), ('weight', 'weight_kg'), ('sugar', 'sugar_mgdl')) v(k, f)
              where p->'vital_states'->>v.k = 'measured' and nullif(p->>v.f, '') is null) then
    raise exception 'قياس مكتوب عليه «اتقاس» من غير رقم. اكتب الرقم، أو اختار «رفض» أو «متعملش».'; end if;
  if not exists (select 1 from unnest(array['bp_sys', 'pulse', 'temp_c', 'spo2', 'weight_kg', 'sugar_mgdl', 'on_chronic_meds', 'recent_surgery',
                                            'chronic_meds', 'surgery_note', 'allergies', 'chronic_other', 'chief_complaint', 'nursing_note']) f where nullif(btrim(p->>f), '') is not null)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(p->'chronic_diseases') = 'array' then p->'chronic_diseases' else '[]' end) x where btrim(x) <> '')
     and not exists (select 1 from jsonb_each_text(case when jsonb_typeof(p->'vital_states') = 'object' then p->'vital_states' else '{}' end) s where s.value in ('refused', 'not_done')) then
    raise exception 'لسه ما كتبتش أي قياس أو إجابة. اكتب القياسات، أو اختار «رفض» أو «متعملش».'; end if;
end $$;
revoke all on function clinic_reception.triage_must_say(jsonb) from public, anon, authenticated;

do $m$ declare g regprocedure := 'clinic_reception.nursing_before_vitals(uuid,text,jsonb)'; d text := pg_get_functiondef(g);
  a constant text := $a$    st := case when p->>'status' = 'draft' then 'draft' else 'recorded' end;$a$;
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  execute replace(d, a, a || E'\n    if st = \'recorded\' then perform clinic_reception.triage_must_say(p); end if;');
end $m$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

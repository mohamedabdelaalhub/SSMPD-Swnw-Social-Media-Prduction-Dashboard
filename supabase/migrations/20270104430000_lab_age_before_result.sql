-- The age and the sex choose the reference range and the critical limit of a result, so a result is not judged without them (check I-F35, I-F05).
-- Before: an order without an age took «no range» for a potassium of 8.5 and the manager approved it with nobody told; an order with another patient's age was judged by that age.
-- Now: 1. an order without an age or a sex takes them from the patient's file; an age (more than a year away) or a sex that differs from the file is kept only when it is confirmed (age_ok).
--      2. a value of an indicator that has ranges is not entered, and not approved, while the order has no age or no sex: «تصحيح السن أو النوع» is one press away and an estimate is enough.
--      3. the age is known and no range covers it: the manager is told on the screen; a written note is asked for only when the laboratory chose it (lab_rad.settings.range_note_on, off).
-- Unchanged: an indicator with no range at all, text results, the critical notice, who enters and who approves, the results already approved.
-- Rollback: supabase/rollbacks/20270104430000_lab_age_before_result.rollback.sql · PGlite: tests/lab-age-before-result-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
$a$,
       $b$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
  -- 20270104430000: empty = as in his file; different from his file = confirmed by the one who typed it
  if v_age is null and pat.age is not null then v_age := pat.age; v_unit := 'year'; end if;
  if v_sex is null and pat.gender in ('male', 'female') then v_sex := pat.gender; end if;
  if (p->>'age_ok') is distinct from 'true' and (abs(lab_rad.days(v_age, v_unit) / 365.25 - pat.age) > 1 or v_sex <> pat.gender) then
    raise exception 'السن أو النوع المكتوب غير المسجل في ملف المريض. راجع المريض، أو أكّد أن المكتوب هو الصحيح'; end if;
$b$),
      (2, '^public\.lab_rad_result_act$',
       $a$        g := lab_rad.fit(a.id, o); m := substring(v from '^[<>]');$a$,
       $b$        g := lab_rad.fit(a.id, o);
        if g.id is null and (o.age_value is null or o.sex is null) and exists (select 1 from lab_rad.ranges z where z.analyte_id = a.id and z.ended_at is null) then
          raise exception 'اكتب سن المريض ونوعه أولًا من «تصحيح السن أو النوع»، ولو كان السن تقديريًا. حدود «%» تختلف بهما', a.name; end if;
        m := substring(v from '^[<>]');$b$),
      (3, '^public\.lab_rad_result_act$',
       $a$أرجع النتيجة للفني لحفظها من جديد', m; end if;
$a$,
       $b$أرجع النتيجة للفني لحفظها من جديد', m; end if;
      select string_agg(q.name, '، ') into m from lab_rad.result_values z join lab_rad.analytes q on q.id = z.analyte_id where z.result_id = r.id and z.flag = 'none' and exists (select 1 from lab_rad.ranges k where k.analyte_id = q.id and k.ended_at is null);
      if m is not null and (o.age_value is null or o.sex is null) then raise exception 'سن المريض أو نوعه غير مكتوب، فلم تُقارن القيمة بأي حد: %. أرجع النتيجة للفني', m; end if;
      if m is not null and (select range_note_on from lab_rad.settings where branch_id = p_branch) and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'لا يوجد مدى مرجعي لسن المريض أو نوعه: %. راجع القيمة واكتب ملاحظة قبل الاعتماد', m; end if;
$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

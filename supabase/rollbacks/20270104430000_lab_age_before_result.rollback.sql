-- Rollback of 20270104430000_lab_age_before_result: an order keeps any age it is given, and a value without a range is approved without a word, as before. Orders and results recorded meanwhile stay.
begin;
-- >>> rollback >>>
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
$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;

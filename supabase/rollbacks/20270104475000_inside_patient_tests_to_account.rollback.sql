-- Rollback of 20270104475000_inside_patient_tests_to_account: the source and the payer are again what was typed.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb;$a$,
       $b$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb; v_stay inpatient.stays;$b$),
      (2, '^lab_rad\.make_orders$',
       $a$  v_age := lab_rad.num(p->>'age_value',$a$,
       $b$  -- a patient on a bed: his order belongs to his stay, with its payer
  select * into v_stay from inpatient.stays where branch_id = p_branch and patient_id = pat.id and ended_at is null order by started_at desc limit 1;
  if found then p := p || jsonb_build_object('source', case when p->>'source' = 'clinics' then 'inpatient' else p->>'source' end, 'payer', v_stay.payer);
  elsif p->>'source' = 'inpatient' and exists (select 1 from inpatient.settings where branch_id = p_branch and inpatient_on) then raise exception 'المريض ليس على سرير الآن. اختر «العيادات» أو «الطوارئ»'; end if;
  v_age := lab_rad.num(p->>'age_value',$b$),
      (3, '^public\.lab_rad_patients$',
       $a$'age', x.age, 'sex', x.gender)$a$,
       $b$'age', x.age, 'sex', x.gender, 'inside', (select jsonb_build_object('place', hospital.stay_bed(y.id), 'payer', y.payer) from inpatient.stays y where y.branch_id = p_branch and y.patient_id = x.id and y.ended_at is null order by y.started_at desc limit 1))$b$)) v(k, f, a, b) order by k desc loop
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

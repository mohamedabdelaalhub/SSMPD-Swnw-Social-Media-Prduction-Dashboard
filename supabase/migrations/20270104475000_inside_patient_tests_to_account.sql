-- A test ordered for a patient who is on a bed goes to his hospital account, whatever source was pressed (check I-F10).
-- Before: the source and the payer were typed. «العيادات» for a patient inside = the test never reached his bill; «الداخلي» for a person who has no stay = nobody's bill.
-- Now the server looks at the beds: a patient on a bed (a stay or a day case of this branch) who is ordered as «العيادات» is recorded «الداخلي», «الطوارئ» stays what it is, and the payer is the payer of his stay.
--   «الداخلي» for somebody who is not on a bed is refused, where the branch has beds. The search for a patient tells the window that he is inside, and where.
-- Orders made before stay as they are: an order that went to the clinics for a patient who was inside is corrected by the accounts.
-- Rollback: supabase/rollbacks/20270104475000_inside_patient_tests_to_account.rollback.sql · PGlite: tests/inside-patient-tests-to-account-sql.cjs
begin;
-- >>> body >>>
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
       $b$'age', x.age, 'sex', x.gender, 'inside', (select jsonb_build_object('place', hospital.stay_bed(y.id), 'payer', y.payer) from inpatient.stays y where y.branch_id = p_branch and y.patient_id = x.id and y.ended_at is null order by y.started_at desc limit 1))$b$)) v(k, f, a, b) order by k loop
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

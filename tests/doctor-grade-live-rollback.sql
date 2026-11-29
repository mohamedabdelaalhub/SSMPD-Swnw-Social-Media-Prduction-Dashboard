-- Live dry run of 20261129210000_doctor_academic_grade. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129210000_doctor_academic_grade.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129210000_doctor_academic_grade.rollback.sql)" -f tests/doctor-grade-live-rollback.sql
-- As real accounts picked by role: an accountant sets a grade on one live doctor (must succeed), a reception user without manage
-- reads the list (must succeed) and cannot set (must be refused). Counts only — no doctor names. Rollback drops everything.
begin;
:body
create temp table dg_results(step text, who text, ok boolean, note text);
grant all on dg_results to authenticated;
do $$ declare ws uuid; pr uuid; acc uuid; rec uuid; r jsonb; begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select p.id into pr from clinic_reception.providers p where p.workspace_id = ws and p.active order by p.id limit 1;
  select a.user_id into acc from public.admins a where a.active and a.user_id is not null and a.role = 'accountant' order by a.created_at limit 1;
  select a.user_id into rec from public.admins a where a.active and a.user_id is not null and a.role = 'reception' order by a.created_at limit 1;
  insert into dg_results values ('live doctors', '—', true, (select count(*) from clinic_reception.providers where workspace_id = ws and active)::text);
  if acc is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', acc, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', acc::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_reception_set_doctor_grade(ws, pr, 'consultant'); insert into dg_results values ('set grade', 'accountant', r->>'grade' = 'consultant', null);
    exception when others then insert into dg_results values ('set grade', 'accountant', false, sqlerrm); end;
    execute 'reset role';
  end if;
  if rec is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_reception_doctor_grades(ws);
      insert into dg_results values ('read list', 'reception', jsonb_array_length(r->'doctors') > 0, 'can_edit=' || (r->>'can_edit'));
    exception when others then insert into dg_results values ('read list', 'reception', false, sqlerrm); end;
    begin perform public.clinic_reception_set_doctor_grade(ws, pr, 'specialist'); insert into dg_results values ('set grade', 'reception', null, 'allowed — this account has reception manage');
    exception when others then insert into dg_results values ('set grade refused', 'reception', sqlerrm like 'تسجيل الدرجة العلمية%', sqlerrm); end;
    execute 'reset role';
  end if;
end $$;
select * from dg_results;
:rb
select 'after rollback' part, to_regclass('clinic_reception.doctor_grades') is null table_gone,
  to_regprocedure('public.clinic_reception_set_doctor_grade(uuid,uuid,text)') is null fn_gone;
rollback;

-- Live dry run of 20261129210000_doctor_academic_grade. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129210000_doctor_academic_grade.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129210000_doctor_academic_grade.rollback.sql)" -f tests/doctor-grade-live-rollback.sql
-- As real accounts picked by role: an accountant (else financial manager) sets a grade on one live doctor (must succeed); an account
-- with NO editing role and no «manage» on the workspace (reception first, else nursing / page_manager / other) reads the list
-- read-only — or is refused if not a member — and setting is refused. A final table lists every expected step; a step that could not
-- run shows false «did not run». Counts only — no doctor names. Rollback drops everything.
begin;
:body
create temp table dg_results(step text, who text, ok boolean, note text);
grant all on dg_results to authenticated;
do $$ declare ws uuid; pr uuid; fin uuid; fin_role text; ne uuid; ne_role text; r jsonb; begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.providers p where p.workspace_id = w.id and p.active) desc, w.id limit 1;
  select p.id into pr from clinic_reception.providers p where p.workspace_id = ws and p.active order by p.id limit 1;
  insert into dg_results values ('live doctors', '—', pr is not null, (select count(*) from clinic_reception.providers where workspace_id = ws and active)::text);
  -- an editing role from accounts: accountant, else financial manager
  select a.user_id, a.role into fin, fin_role from public.admins a where a.active and a.user_id is not null and a.role in ('accountant', 'financial_manager')
   order by (a.role = 'accountant') desc, a.created_at limit 1;
  -- a NO-edit account: no editing role (primary or extra), no HR access, and not a member with «manage» on this workspace; reception first
  select a.user_id, a.role into ne, ne_role from public.admins a
   where a.active and a.user_id is not null and a.role not in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'ai_assistant')
     and not coalesce(a.has_hr_access, false)
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant'))
     and not exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = a.id and 'manage' = any(m.capabilities))
   order by (a.role = 'reception') desc, (a.role in ('nursing', 'page_manager')) desc, a.created_at limit 1;
  if fin is null then insert into dg_results values ('set grade (accounts)', '—', false, 'did not run: no active accountant / financial manager');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fin, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fin::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_reception_set_doctor_grade(ws, pr, 'consultant'); insert into dg_results values ('set grade (accounts)', fin_role, coalesce(r->>'grade' = 'consultant', false), 'grade=' || coalesce(r->>'grade', 'null'));
    exception when others then insert into dg_results values ('set grade (accounts)', fin_role, false, sqlerrm); end;
    execute 'reset role';
  end if;
  if ne is null then
    insert into dg_results values ('no-edit: read list', '—', false, 'did not run: no account without an editing role');
    insert into dg_results values ('no-edit: set refused', '—', false, 'did not run: no account without an editing role');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', ne, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', ne::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_reception_doctor_grades(ws);
      insert into dg_results values ('no-edit: read list', ne_role, not (r->>'can_edit')::boolean, 'can_edit=' || (r->>'can_edit') || ', doctors=' || jsonb_array_length(r->'doctors'));
    exception when others then insert into dg_results values ('no-edit: read list', ne_role, sqlerrm like '%صلاحية%' or sqlerrm like '%غير مسموح%', 'refused (not a member): ' || sqlerrm); end;
    begin perform public.clinic_reception_set_doctor_grade(ws, pr, 'specialist'); insert into dg_results values ('no-edit: set refused', ne_role, false, 'NOT refused');
    exception when others then insert into dg_results values ('no-edit: set refused', ne_role, sqlerrm like 'تسجيل الدرجة العلمية%', sqlerrm); end;
    execute 'reset role';
  end if;
end $$;
select * from dg_results;
select 'expected steps' part, e.step, coalesce(d.ok, false) ok, coalesce(d.note, 'did not run') note
  from (values (1, 'live doctors'), (2, 'set grade (accounts)'), (3, 'no-edit: read list'), (4, 'no-edit: set refused')) e(n, step)
  left join dg_results d on d.step = e.step order by e.n;
select 'all ok' part, bool_and(coalesce(d.ok, false)) from (values ('live doctors'), ('set grade (accounts)'), ('no-edit: read list'), ('no-edit: set refused')) e(step)
  left join dg_results d on d.step = e.step;
:rb
select 'after rollback' part, to_regclass('clinic_reception.doctor_grades') is null table_gone,
  to_regprocedure('public.clinic_reception_set_doctor_grade(uuid,uuid,text)') is null fn_gone;
rollback;

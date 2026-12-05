-- HR name of EMP-000048 → «د.أحمد محمد أبو طالب» (owner 2026-12-04, relayed by the Finance chat: «أحمد محمد أبو طالب هو نفس الاسم»).
-- From #1135 on, new contracts take the doctor's name from HR, so the HR file must carry the full name.
-- Same effect as an HR «حفظ» of the file: full_name changes, revision + 1, updated_at, and one clinic_people.audit row
-- (action 'person', before / after) with the owner as actor. Nothing else on the file changes. Reception provider names and
-- existing contract doctor_name values are NOT touched here (Finance's script #1146 handles the contracts).
-- Idempotent: already renamed → notice, nothing written. Any other current name → exception (look first).
-- ENDS IN ROLLBACK. To apply: main chat changes the last line to COMMIT.
begin;
select 'before' as step, code, full_name, status, kind, revision from clinic_people.people where code = 'EMP-000048';
do $$
declare p clinic_people.people%rowtype; after_row clinic_people.people%rowtype;
  owner_admin uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; new_name text := 'د.أحمد محمد أبو طالب';
begin
  select * into p from clinic_people.people where code = 'EMP-000048' for update;
  if not found then raise exception 'EMP-000048 مش موجود'; end if;
  if p.full_name = new_name then raise notice 'already renamed — nothing written'; return; end if;
  if regexp_replace(p.full_name, '\s+', '', 'g') <> regexp_replace('د.محمد أبو طالب', '\s+', '', 'g') then
    raise exception 'الاسم الحالي «%» مش «د.محمد أبو طالب» — راجع قبل التغيير', p.full_name; end if;
  if not exists (select 1 from public.admins where id = owner_admin) then raise exception 'حساب المالك مش موجود'; end if;
  update clinic_people.people set full_name = new_name, revision = revision + 1, updated_at = now() where id = p.id returning * into after_row;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (owner_admin, 'person', p.id, to_jsonb(p), to_jsonb(after_row) || jsonb_build_object('reason', 'قرار المالك 2026-12-04: «أحمد محمد أبو طالب هو نفس الاسم»'));
end $$;
select 'after' as step, code, full_name, status, kind, revision from clinic_people.people where code = 'EMP-000048';
select 'check' as step, (select full_name = 'د.أحمد محمد أبو طالب' from clinic_people.people where code = 'EMP-000048') as renamed,
  exists (select 1 from clinic_people.audit a join clinic_people.people p on p.id = a.record_id where p.code = 'EMP-000048' and a.action = 'person'
          and a.after_data->>'full_name' = 'د.أحمد محمد أبو طالب') as audited;
rollback;

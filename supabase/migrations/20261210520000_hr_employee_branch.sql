-- HR branch link — H1: every employee / doctor file gets ONE primary branch (owner 2026-12-10, answers relayed by main chat 8:
-- «مدير الموارد البشرية كمان» — the owners, the financial manager AND the HR manager may move a person between branches, audited;
-- «لو موظف بيشتغل في الفرعين يفضل ليه فرع أساسي واحد ومرتبه كله عليه دلوقتي، وتقسيم المرتب بين الفرعين نعمله بعدين»;
-- «ضرايب وتأمينات زمزم بتتدفع لوحدها باسم زمزم ككيان منفصل»). The base for H2 (finance reads per branch: payroll / tax /
-- insurance months) and H3 (payroll / statutory payments stamped and paid per branch). Schema + 2 new RPCs only; NO existing function
-- body changes, no read changes yet.
--   1) clinic_people.people.branch_id (→ public.inventory_branches). Every existing person = the default branch (Sono), filled by the
--      column default at ADD time — no UPDATE, so no people trigger fires and every other column stays byte-identical. The free-text
--      «branch» column stays as it is (rule 11).
--   2) BEFORE INSERT / UPDATE OF branch_id trigger people_aa_branch_stamp:
--      - insert: the default (Sono) for a person whose branches don't include Sono becomes their own first branch (a Zamzam-only HR
--        manager adds a Zamzam person); an explicit branch they can't see is refused; no signed-in person (service / cron) unlimited;
--      - update: the branch changes ONLY through public.hr_set_employee_branch (a transaction-local flag naming that person) —
--        hr_save_employee and any other path can't move a person by accident.
--   3) clinic_people.people_branch_log: who moved whom, from / to, why, when (no client access; read through the RPC).
--   4) public.hr_employee_branch(p_person) — read: the branch, can_move, the branches the caller may pick, the last 20 moves.
--      public.hr_set_employee_branch(p_person, p_branch, p_reason) — move: super_admin / financial_manager / an active admin with
--      has_hr_access (the HR manager); a person who does not see all branches only between branches they see; reason ≥ 3 letters;
--      target = an active branch of clinic_finance.branch_list; logged.
-- Rollback: supabase/rollbacks/20261210520000_hr_employee_branch.rollback.sql — live dry-run: tests/hr-employee-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id')
     or to_regclass('clinic_people.people_branch_log') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regclass('clinic_finance.branch_list') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'admins' and column_name = 'has_hr_access')
    then raise exception 'عمود صلاحية الموارد البشرية (has_hr_access) مش موجود — راجع'; end if;
end $$;

alter table clinic_people.people add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table clinic_people.people alter column branch_id set default public.default_branch_id();
create index people_branch_idx on clinic_people.people(branch_id);
comment on column clinic_people.people.branch_id is 'الفرع الأساسي للموظف — مرتبه كله عليه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ النقل من hr_set_employee_branch بس';

create table clinic_people.people_branch_log (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references clinic_people.people(id),
  from_branch uuid not null references public.inventory_branches(id),
  to_branch uuid not null references public.inventory_branches(id),
  reason text not null check (length(btrim(reason)) between 3 and 500),
  changed_by uuid not null references public.admins(id),
  changed_at timestamptz not null default now(),
  check (from_branch <> to_branch));
create index people_branch_log_person_idx on clinic_people.people_branch_log(person_id, changed_at desc);
alter table clinic_people.people_branch_log enable row level security;
revoke all on clinic_people.people_branch_log from public, anon, authenticated;

create function clinic_people.people_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id
       and coalesce(current_setting('clinic_people.branch_move', true), '') is distinct from new.id::text then
      raise exception 'فرع الموظف بيتغير من زرار «نقل لفرع تاني» في ملفه بس' using errcode = '42501';
    end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.sees_all_branches() or new.branch_id = any(public.my_branch_ids())) then
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_people.people_branch_stamp() from public, anon, authenticated;
-- «people_aa_…» sorts before zz_nurse_contracts_auto(_upd), so they see the final branch
create trigger people_aa_branch_stamp before insert or update of branch_id on clinic_people.people
  for each row execute function clinic_people.people_branch_stamp();

-- may the signed-in person move people between branches at all (owner: owners, FM, HR manager)
create function clinic_people.branch_mover() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')
    or exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.active and a.has_hr_access)) $$;
revoke all on function clinic_people.branch_mover() from public, anon, authenticated;

create function public.hr_employee_branch(p_person uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pr clinic_people.people%rowtype; mover boolean := clinic_people.branch_mover(); all_ boolean := public.sees_all_branches();
  mine uuid[] := public.my_branch_ids();
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  select * into pr from clinic_people.people where id = p_person;
  if not found or not (mover or clinic_people.manage() or coalesce(pr.admin_id = me, false)) then raise exception 'الموظف غير موجود' using errcode = '42501'; end if;
  return jsonb_build_object('person_id', pr.id, 'branch_id', pr.branch_id,
    'branch_name', (select b.name_ar from clinic_finance.branch_list b where b.id = pr.branch_id),
    'can_move', mover and (all_ or pr.branch_id = any(mine)),
    'branches', case when mover and (all_ or pr.branch_id = any(mine)) then (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb)
        from clinic_finance.branch_list b where b.active and (all_ or b.id = any(mine))) else '[]'::jsonb end,
    'log', (select coalesce(jsonb_agg(jsonb_build_object('from', (select b.name_ar from clinic_finance.branch_list b where b.id = l.from_branch),
        'to', (select b.name_ar from clinic_finance.branch_list b where b.id = l.to_branch), 'reason', l.reason,
        'by', (select a.name from public.admins a where a.id = l.changed_by), 'at', l.changed_at) order by l.changed_at desc), '[]'::jsonb)
      from (select * from clinic_people.people_branch_log where person_id = pr.id order by changed_at desc limit 20) l));
end $$;

create function public.hr_set_employee_branch(p_person uuid, p_branch uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pr clinic_people.people%rowtype; all_ boolean := public.sees_all_branches(); mine uuid[] := public.my_branch_ids();
  lid uuid; v_name text;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_people.branch_mover() then
    raise exception 'نقل الموظف بين الفروع للملاك والمدير المالي ومدير الموارد البشرية بس' using errcode = '42501'; end if;
  select b.name_ar into v_name from clinic_finance.branch_list b where b.id = p_branch and b.active;
  if v_name is null then raise exception 'اختار الفرع'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'اكتب سبب النقل'; end if;
  if length(btrim(p_reason)) > 500 then raise exception 'السبب طويل أوي'; end if;
  select * into pr from clinic_people.people where id = p_person for update;
  if not found then raise exception 'الموظف غير موجود'; end if;
  if not all_ and not (pr.branch_id = any(mine) and p_branch = any(mine)) then raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  if pr.branch_id = p_branch then raise exception 'الموظف على الفرع ده فعلاً'; end if;
  insert into clinic_people.people_branch_log(person_id, from_branch, to_branch, reason, changed_by)
    values (pr.id, pr.branch_id, p_branch, btrim(p_reason), me) returning id into lid;
  perform set_config('clinic_people.branch_move', pr.id::text, true);
  update clinic_people.people set branch_id = p_branch where id = pr.id;
  perform set_config('clinic_people.branch_move', '', true);
  return jsonb_build_object('person_id', pr.id, 'branch_id', p_branch, 'branch_name', v_name, 'log_id', lid);
end $$;

revoke all on function public.hr_employee_branch(uuid), public.hr_set_employee_branch(uuid, uuid, text) from public, anon;
grant execute on function public.hr_employee_branch(uuid), public.hr_set_employee_branch(uuid, uuid, text) to authenticated;
notify pgrst, 'reload schema';
commit;

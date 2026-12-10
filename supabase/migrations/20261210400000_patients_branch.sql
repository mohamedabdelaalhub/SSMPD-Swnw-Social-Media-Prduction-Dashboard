-- Patient archive per branch — step A1 (owner 2026-12-10: «أرشيف المرضى عايز كل فرع ليه أرشيف لوحده، وموظف زمزم ما يشوفش مرضى سونو»,
-- «الارشيف للاتنين الفرعين والملاك», «حاليا نعتبر سونو وزمزم كيانين منفصلين تماما يعني يتسجل من اول وجديد»).
-- Schema only — no read changes yet (A5 scopes the reads: super_admin only across branches, the financial manager none):
--   1) public.patients.branch_id (→ public.inventory_branches). Every existing patient = Sono (the default branch), filled by the
--      column default at ADD time — no UPDATE, so none of the patients triggers (guards / performance) fire and every other column
--      stays byte-identical. The default stays public.default_branch_id(): every insert path that exists today (reception, archive,
--      leads, psychology, portal…) keeps creating Sono patients exactly as before.
--   2) BEFORE INSERT / UPDATE trigger patients_branch_stamp:
--      - insert: only into a branch the person may see (super_admin, or one of my_branch_ids()); the Sono default for someone with
--        no Sono (a future Zamzam-only account) becomes their own branch; no signed-in person (service / cron) is not limited;
--      - a non-default branch with a doc prefix (Zamzam = ZM) prefixes the code: 'ZM-P-2026-000001' — Sono keeps 'P-YYYY-NNNNNN';
--      - the branch of a patient never changes (separate archives: the other branch registers the person from scratch).
--   3) index (branch_id).
-- Rollback: supabase/rollbacks/20261210400000_patients_branch.rollback.sql — live dry-run: tests/patients-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'branch_id')
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.has_role(text)') is null or to_regclass('clinic_finance.branch_list') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
end $$;

alter table public.patients add column branch_id uuid not null default '00000000-0000-4000-8000-000000000002'
  references public.inventory_branches(id);
alter table public.patients alter column branch_id set default public.default_branch_id();
create index patients_branch_idx on public.patients(branch_id);

create function public.patients_branch_stamp() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_prefix text; v_default boolean;
begin
  if tg_op = 'UPDATE' then
    if new.branch_id is distinct from old.branch_id then raise exception 'فرع المريض مايتغيرش — الفرع التاني بيسجّله من أول وجديد' using errcode = '42501'; end if;
    return new;
  end if;
  if new.branch_id is null then new.branch_id := public.default_branch_id(); end if;
  if public.my_admin_id() is not null and not (public.has_role('super_admin') or new.branch_id = any(public.my_branch_ids())) then
    -- the column default (Sono) for a person who has no Sono → their own branch; any other branch they can't see → refused
    if new.branch_id = public.default_branch_id() and cardinality(public.my_branch_ids()) > 0 then new.branch_id := (public.my_branch_ids())[1];
    else raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  end if;
  select b.doc_prefix, b.is_default into v_prefix, v_default from clinic_finance.branch_list b where b.id = new.branch_id;
  if not found then raise exception 'الفرع غير موجود'; end if;
  if not v_default and v_prefix is not null and new.patient_code not like v_prefix || '-%' then new.patient_code := v_prefix || '-' || new.patient_code; end if;
  return new;
end $$;
revoke all on function public.patients_branch_stamp() from public, anon, authenticated;
create trigger patients_branch_stamp before insert or update of branch_id on public.patients for each row execute function public.patients_branch_stamp();

comment on column public.patients.branch_id is 'فرع المريض — كل فرع ليه أرشيفه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';
commit;

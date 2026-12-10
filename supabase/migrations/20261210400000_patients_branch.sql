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
--      - the file code: Sono keeps 'P-YYYY-NNNNNN' from public.patient_code_seq exactly as before; another branch (Zamzam = ZM) gets its
--        OWN counter through public.branch_doc_no → 'ZM-P-2026-000001', 'ZM-P-2026-000002'… (separate entities — Sono's sequence is never
--        consumed by a Zamzam patient). For that the code is made in the trigger: the column default moves into it (same expression for Sono;
--        the previous default is saved in public.patients_branch_saved for the exact rollback);
--      - the branch of a patient never changes (separate archives: the other branch registers the person from scratch).
--   3) index (branch_id).
-- Rollback: supabase/rollbacks/20261210400000_patients_branch.rollback.sql — live dry-run: tests/patients-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'patients' and column_name = 'branch_id')
     or to_regclass('public.patients_branch_saved') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.has_role(text)') is null or to_regclass('clinic_finance.branch_list') is null
    then raise exception 'مكونات الفروع مش موجودة'; end if;
  if public.default_branch_id() is distinct from '00000000-0000-4000-8000-000000000002'::uuid
    then raise exception 'الفرع الافتراضي مش سونو حدائق الأهرام — راجع'; end if;
  if to_regprocedure('public.branch_doc_no(uuid,text)') is null then raise exception 'ترقيم الفروع (branch_doc_no) مش موجود'; end if;
  if coalesce((select pg_get_expr(d.adbin, d.adrelid) from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
                where d.adrelid = 'public.patients'::regclass and a.attname = 'patient_code'), '') not like '%patient_code_seq%'
    then raise exception 'ترقيم ملفات المرضى اتغير — راجع'; end if;
end $$;

create table public.patients_branch_saved (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.patients_branch_saved enable row level security;
revoke all on public.patients_branch_saved from public, anon, authenticated;
insert into public.patients_branch_saved(name, def) select 'patient_code_default', pg_get_expr(d.adbin, d.adrelid)
  from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where d.adrelid = 'public.patients'::regclass and a.attname = 'patient_code';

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
  if new.patient_code is null then
    if v_default then new.patient_code := 'P-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.patient_code_seq')::text, 6, '0');
    elsif v_prefix is not null then new.patient_code := public.branch_doc_no(new.branch_id, 'P');
    else raise exception 'الفرع ده لسه ملوش ترقيم ملفات مرضى'; end if;
  end if;
  return new;
end $$;
revoke all on function public.patients_branch_stamp() from public, anon, authenticated;
-- «patient_aa_…» sorts before the other BEFORE triggers (patient_basics_clean / _guard), so they see the final branch and code
create trigger patient_aa_branch_stamp before insert or update of branch_id on public.patients for each row execute function public.patients_branch_stamp();
alter table public.patients alter column patient_code drop default;

comment on column public.patients.branch_id is 'فرع المريض — كل فرع ليه أرشيفه (المالك 2026-12-10)؛ الموجودين كلهم سونو؛ مايتغيرش';
commit;

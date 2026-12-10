-- «خزينة الاستقبال والحجوزات» per branch (finance chat finding 2026-12-10, owner «كل فرع لوحده»): public.clinic_booking_snapshot() →
-- clinic_finance.treasury_booking_snapshot_base listed EVERY register (id, name, operation_mode) of every branch to anyone who can call it.
-- Now only the registers of the branches the person may see (public.can_see_branch), narrowed by the branch picked in the top bar
-- (public.active_branch_id(); «كل الفروع» = every branch they see). No signed-in person (service / cron) → unchanged.
-- Today every register is Sono and every reception / finance account sees Sono → the snapshot is byte-identical for them; an owner with
-- Zamzam picked sees no Sono register. One exact anchored patch (count checked, previous body saved). The rest of the snapshot (own shifts,
-- bookings, advances, messages) is unchanged.
-- Rollback: supabase/rollbacks/20261210420000_booking_registers_branch.rollback.sql — live dry-run: tests/booking-registers-branch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.booking_registers_branch_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.can_see_branch(uuid)') is null or to_regprocedure('public.active_branch_id()') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'branch_id')
    then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table public.booking_registers_branch_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.booking_registers_branch_saved_defs enable row level security;
revoke all on public.booking_registers_branch_saved_defs from public, anon, authenticated;
insert into public.booking_registers_branch_saved_defs(name, def) values
  ('treasury_booking_snapshot_base', pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure));

do $$
declare d text := pg_get_functiondef('clinic_finance.treasury_booking_snapshot_base(date,date)'::regprocedure); n int;
  a text := 'select id,name,operation_mode from clinic_finance.registers)r';
  b text := 'select id,name,operation_mode from clinic_finance.registers where public.my_admin_id() is null or (public.can_see_branch(branch_id) and (public.active_branch_id() is null or branch_id = public.active_branch_id())))r';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في treasury_booking_snapshot_base اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
commit;

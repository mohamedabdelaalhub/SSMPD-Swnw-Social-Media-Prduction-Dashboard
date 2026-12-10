-- Zamzam step 1 / PR 4 — one main treasury PER BRANCH, safely (owner 2026-12-04: «كل فرع ليه خزنته الرئيسية»; 2026-12-09 «نفذ وابعتلي»).
-- The unique index treasury_one_main (branch_id) already allows one main per branch, but 13 live functions still assume ONE main for the
-- whole company. With a second (Zamzam) main they would break or move money across branches:
--   * handover_booking_base / handover_snapshot_base: `(select … from registers where treasury_kind='main')` as a scalar → «more than one row».
--   * treasury_command_before_platform (end of a collection shift): `select id into target … where treasury_kind='main' and id<>…` → any
--     main, so a Sono handover could pick Zamzam's main (then refused by stamp_branch) — random failures.
--   * the «open main shift» lookups (month-end ×3, partner, drawer float, expense claims) → the latest-opened main shift of ANY branch.
--   * main count / count status / custody / main balance / open drawers → the oldest main of any branch.
-- Every one of them now takes the main of ONE branch:
--   * a collection shift → the main of its own shift's branch (shifts.branch_id, stamped from the register);
--   * everything else → public.write_branch_id(): the person's chosen branch, else the default branch (Sono). Without a signed-in person
--     (cron / service) → the default branch. Today every person resolves to Sono, so Sono's behaviour is byte-identical.
-- Registers: an explicit branch_id already wins over the person's selector (stamp_branch: parent's branch, else the given branch_id, else
-- write_branch_id). New: a collection register given an explicit branch that differs from its main's branch is REFUSED by stamp_branch
-- (before, the main's branch silently won), and clinic_finance.register_guard refuses a later parent change to another branch's main
-- (stamp_branch only fires on insert / a branch_id change). Not changed on purpose: platform custody («عهدة
-- المنصات» stays on the oldest main = Sono), the open main-shift LIST in refund settlement, `exists(main)` checks, and the explicit
-- target of handover_command_base (stamp_branch already refuses a cross-branch transfer with a clear message).
-- Exact anchor patches with count checks; previous bodies saved for the rollback.
-- Rollback: supabase/rollbacks/20261210130000_branch_main_treasury.rollback.sql — live dry-run: tests/branch-main-treasury-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_main_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.write_branch_id()') is null or to_regclass('clinic_finance.shifts') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'shifts' and column_name = 'branch_id')
  then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_main_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_main_saved_defs enable row level security;
revoke all on clinic_finance.branch_main_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  m_shift_r  text := 'r.treasury_kind = ''main'' and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1';
  m_shift_rb text := 'r.treasury_kind = ''main'' and r.branch_id = public.write_branch_id() and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1';
  m_oldest   text := 'where treasury_kind = ''main'' order by created_at limit 1';
  m_oldest_b text := 'where treasury_kind = ''main'' and branch_id = public.write_branch_id() order by created_at limit 1';
begin
  for p in
    select * from (values
      ('clinic_finance.handover_booking_base(date,date)',
        'from clinic_finance.registers where treasury_kind=''main''),''treasury_transfers''',
        'from clinic_finance.registers where treasury_kind=''main'' and branch_id=public.write_branch_id()),''treasury_transfers''', 1),
      ('clinic_finance.handover_snapshot_base(date,date,integer)',
        'from clinic_finance.registers where treasury_kind=''main''),''treasury_transfers''',
        'from clinic_finance.registers where treasury_kind=''main'' and branch_id=public.write_branch_id()),''treasury_transfers''', 1),
      ('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)',
        'select id into target from clinic_finance.registers where treasury_kind=''main'' and id<>s.register_id;',
        'select id into target from clinic_finance.registers where treasury_kind=''main'' and id<>s.register_id and branch_id=s.branch_id;', 1),
      ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', m_shift_r, m_shift_rb, 2),
      ('public.clinic_finance_month_end(text,jsonb)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_partner(text,jsonb)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_drawer_float(text,jsonb,uuid)', m_shift_r, m_shift_rb, 1),
      ('public.clinic_finance_expenses_claims(text,jsonb)',
        'rg.treasury_kind = ''main'' and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1',
        'rg.treasury_kind = ''main'' and rg.branch_id = public.write_branch_id() and s.status = ''open'' and s.ended_at is null order by s.opened_at desc limit 1', 1),
      ('public.clinic_finance_main_count(jsonb,text,uuid)', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_main_count_status()', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)', m_oldest, m_oldest_b, 1),
      ('clinic_finance.main_treasury_balance_pre_names()', m_oldest, m_oldest_b, 1),
      ('public.clinic_finance_open_drawers()',
        'where r.treasury_kind = ''main'' order by r.created_at limit 1',
        'where r.treasury_kind = ''main'' and r.branch_id = public.write_branch_id() order by r.created_at limit 1', 1),
      ('clinic_finance.register_guard()',
        'and treasury_kind=''main'' and id<>new.id) then raise exception ''اختر الخزينة الرئيسية التي تستلم التحصيل'';end if;',
        'and treasury_kind=''main'' and id<>new.id) then raise exception ''اختر الخزينة الرئيسية التي تستلم التحصيل'';end if;'
          || E'\n if new.branch_id is not null and exists(select 1 from clinic_finance.registers where id=new.parent_register_id and branch_id<>new.branch_id) then raise exception ''الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع'';end if;', 1),
      ('clinic_finance.stamp_branch()',
        E'where id = (to_jsonb(new)->>''parent_register_id'')::uuid; end if;\n      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());',
        E'where id = (to_jsonb(new)->>''parent_register_id'')::uuid; end if;\n      if b is not null and new.branch_id is not null and new.branch_id <> b then raise exception ''الخزنة الفرعية لازم تتبع الخزينة الرئيسية بتاعة نفس الفرع''; end if;\n      new.branch_id := coalesce(b, new.branch_id, public.write_branch_id());', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_main_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 15 then raise exception 'عدد الدوال المعدلة % بدل 15', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

commit;

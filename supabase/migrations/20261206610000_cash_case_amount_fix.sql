-- «تصليح مبالغ حالات الفروق القديمة» (main chat 7, 2026-12-06, after the owner's question from the financial manager «الخزن دى دلوقتى
-- اسويها و لا اظبتها ازاى»; to be applied ONLY with the owner's word). #1198 (20261206300000) made every NEW case of a collection drawer
-- record only the difference that shift made (clinic_finance.shift_own_difference). Cases opened BEFORE it still carry the running total
-- of an older, unsettled difference (Manar −2,640 ×3, Mazen −774.5 / −1,029.5 / +450 …): settling them would book the same money twice.
-- One-time fix, OPEN cases only (status recorded / reviewed / responsibility, no settlement pending/approved) of collection drawers whose
-- shift has a recorded count (shift_own_difference not null):
--   * own difference ≠ 0 and ≠ the case amount → the amount becomes the shift's own difference; the old amount is kept in
--     cash_cases.original_difference (shown to the reviewer) and in the fix log.
--   * own difference = 0 → the case is a DUPLICATE of an older carried difference: it is closed («decided», responsibility
--     process_error, decision correct_records, note «مكرر …») WITHOUT any entry, flagged carried_duplicate, and a settlement on it is
--     refused (trigger) — the money is settled once, on the case of the shift that really made it.
--   * decided cases, cases with a settlement, main custody and drawers without a count: NOT touched (listed in the fix log as 'skipped'
--     for the owner to look at, e.g. a decided duplicate that may already have been charged).
-- Nothing removed. Every change is logged (clinic_finance.cash_case_fixes: before / after) and audited.
-- Rollback: supabase/rollbacks/20261206610000_cash_case_amount_fix.rollback.sql — Live dry-run: tests/cash-case-amount-fix-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_own_difference(uuid)') is null then raise exception 'طبّق 20261206300000 (فرق الوردية نفسها) الأول'; end if;
  if to_regclass('clinic_finance.cash_case_fixes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'cash_cases' and column_name = 'settle_status') then
    raise exception 'أعمدة تسوية الفروق (20261124190000) مش موجودة'; end if;
end $$;

alter table clinic_finance.cash_cases
  add column original_difference numeric(14,2),
  add column carried_duplicate boolean not null default false;

create table clinic_finance.cash_case_fixes (
  case_id uuid primary key references clinic_finance.cash_cases(id),
  kind text not null check (kind in ('amount', 'duplicate', 'skipped')),
  own_difference numeric(14,2),
  before jsonb not null,
  after jsonb,
  reason text not null,
  fixed_at timestamptz not null default now());
alter table clinic_finance.cash_case_fixes enable row level security;
revoke all on clinic_finance.cash_case_fixes from public, anon, authenticated;

-- a duplicate (closed without a difference of its own) can never be settled
create function clinic_finance.cash_case_duplicate_guard() returns trigger language plpgsql set search_path = pg_catalog, public as $$
begin
  if new.carried_duplicate and new.settle_status is not null and new.settle_status is distinct from old.settle_status then
    raise exception 'الفرق ده مكرر من وردية قبلها (مفيش فرق في الوردية دي) — التسوية بتتعمل مرة واحدة على حالة الوردية اللي عملت الفرق';
  end if;
  return new;
end $$;
revoke all on function clinic_finance.cash_case_duplicate_guard() from public, anon, authenticated;
create trigger cash_case_duplicate_guard before update on clinic_finance.cash_cases for each row execute function clinic_finance.cash_case_duplicate_guard();

do $$
declare c record; own numeric; b jsonb; a jsonb; actor uuid := (select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
begin
  for c in select x.*, r.treasury_kind, coalesce(s.is_main, false) is_main, s.end_counted
             from clinic_finance.cash_cases x join clinic_finance.shifts s on s.id = x.shift_id join clinic_finance.registers r on r.id = s.register_id
            order by s.opened_at, x.id for update of x loop
    own := clinic_finance.shift_own_difference(c.shift_id);
    b := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
    if c.treasury_kind <> 'collection' or c.is_main or own is null then
      continue;                                                       -- main custody / no count: not this fix's business
    elsif c.status = 'decided' or c.settle_status is not null then
      if own is distinct from c.difference then
        insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, reason)
        values (c.id, 'skipped', own, b, case when c.settle_status is not null then 'عليه تسوية (' || c.settle_status || ') — للمالك يقرر'
                                          else 'صدر فيه قرار قبل كده — للمالك يقرر لو حد اتحمّل الفرق مرتين' end);
      end if;
    elsif own = 0 then
      update clinic_finance.cash_cases set original_difference = difference, carried_duplicate = true, status = 'decided',
             review_note = coalesce(review_note, 'تصليح 20261206610000'), responsibility = 'process_error',
             responsibility_note = coalesce(responsibility_note, 'الفرق مرحّل من وردية قبلها — مش من الوردية دي'),
             decision = 'correct_records',
             decision_note = 'مكرر — مفيش فرق في الوردية دي (المبلغ ' || c.difference || ' مرحّل من وردية قبلها وليه حالته). اتقفل من غير قيد — تصليح 20261206610000',
             updated_by = actor, updated_at = now()
       where id = c.id;
      a := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
      insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, after, reason)
      values (c.id, 'duplicate', 0, b, a, 'فرق الوردية نفسها صفر — مكرر من عجز/زيادة مرحّلة');
    elsif own <> c.difference then
      update clinic_finance.cash_cases set original_difference = difference, difference = own, updated_by = actor, updated_at = now() where id = c.id;
      a := (select to_jsonb(y) from clinic_finance.cash_cases y where y.id = c.id);
      insert into clinic_finance.cash_case_fixes(case_id, kind, own_difference, before, after, reason)
      values (c.id, 'amount', own, b, a, 'المبلغ كان ' || c.difference || ' (شامل المرحّل) — فرق الوردية نفسها ' || own);
    end if;
  end loop;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  select actor, 'cash_case_amount_fix', f.case_id, jsonb_build_object('kind', f.kind, 'own', f.own_difference, 'was', f.before->'difference', 'migration', '20261206610000')
    from clinic_finance.cash_case_fixes f;
end $$;

commit;

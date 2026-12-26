-- A drawer surplus that is really a patient's payment for a service nobody entered (owner 2026-12-24, relayed by the main chat: the mistake is the
-- system's, and no employee has to file anything). Until now the only entry for a surplus was «إيراد فروق زيادة الخزينة» (4119), which is wrong here.
-- New: public.clinic_finance_owner_case_service(action, payload, token) — super_admin only
--   'preview'  {case_id}                         → the place, the day, what is left of the surplus, the drawer's book before and after. Nothing is written.
--   'apply'    {case_id, amount, note}           → one entry on the case's own shift: Dr the drawer / Cr 4110 (service income). The case is closed.
-- The amount must be all that is left of the surplus, as shown. No receipt, no patient and no doctor share are made: the service itself is not in the
-- records. If the visit is found first, the right way is «سوّيها» of the cross-shift request, which writes its receipt; so a case that already gave a
-- part to such a receipt can still close its remainder here, and after this entry that way refuses the case (settled), so nothing is counted twice.
-- Changed: the check on cash_cases.settle_kind also accepts 'service_income'. No existing function or guard is changed: the entry uses the source
-- 'cash_case_settlement', which the guards already accept on an ended shift.
-- Rollback: supabase/rollbacks/20261224230000_case_service_income.rollback.sql — live dry-run: tests/case-service-income-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare con text;
begin
  if to_regprocedure('public.clinic_finance_owner_case_service(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null or to_regclass('clinic_finance.cross_shift_settlements') is null
     or not exists (select 1 from clinic_finance.accounts where code = '4110' and kind = 'income') then raise exception 'تسوية فروق الخزن مش موجودة'; end if;
  select c.conname into strict con from pg_constraint c where c.conrelid = 'clinic_finance.cash_cases'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%surplus_income%';
  if con <> 'cash_cases_settle_kind_check' then raise exception 'قيد طريقة التسوية اسمه مختلف: %', con; end if;
end $$;
alter table clinic_finance.cash_cases drop constraint cash_cases_settle_kind_check;
alter table clinic_finance.cash_cases add constraint cash_cases_settle_kind_check
  check (settle_kind in ('surplus_income', 'shortage_expense', 'shortage_employee', 'service_income'));

create function public.clinic_finance_owner_case_service(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'); k clinic_finance.cash_cases%rowtype; op clinic_finance.journal_operations%rowtype;
  sh clinic_finance.shifts%rowtype; g clinic_finance.registers%rowtype; room numeric; book numeric; amt numeric; why text; ent uuid; res jsonb;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'التسجيل ده لصاحب المركز بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('preview', 'apply') then raise exception 'إجراء غير معروف'; end if;
  if p_action = 'apply' then
    if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
    perform clinic_finance.lock_day();
    select * into op from clinic_finance.journal_operations o where o.actor = me and o.token = p_token;
    if found then
      if op.action <> 'cash_case_service' or op.payload <> p then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return op.result;
    end if;
    perform 1 from clinic_finance.cash_cases c where c.id::text = p->>'case_id' for update;
  end if;
  select * into k from clinic_finance.cash_cases c where c.id::text = p->>'case_id';
  if k.id is null then raise exception 'ملف الفرق غير موجود'; end if;
  select * into sh from clinic_finance.shifts s where s.id = k.shift_id;
  select * into g from clinic_finance.registers r where r.id = sh.register_id;
  if not clinic_finance.branch_visible(g.branch_id) then raise exception 'ملف الفرق غير موجود'; end if;
  if k.difference <= 0 then raise exception 'ده عجز مش زيادة'; end if;
  if k.carried_duplicate or k.settle_status in ('pending', 'approved') then raise exception 'الفرق ده عليه تسوية بالفعل'; end if;
  if sh.status = 'open' then raise exception 'الوردية لسه ما اتقفلتش'; end if;
  room := round(greatest(0, least(k.difference - coalesce((select sum(x.amount) from clinic_finance.cross_shift_settlements x where x.case_id = k.id), 0),
                                  coalesce(clinic_finance.case_settle_amount(k.id), 0))), 2);
  if room <= 0 then raise exception 'مفيش زيادة فاضلة على الملف ده'; end if;
  book := clinic_finance.treasury_balance(g.id);
  if p_action = 'preview' then
    return jsonb_build_object('case_id', k.id, 'place', g.name, 'at', coalesce(sh.ended_at, sh.closed_at, sh.opened_at), 'amount', room, 'book', book, 'after', book + room);
  end if;
  if coalesce(p->>'amount', '') !~ '^[0-9]{1,11}(\.[0-9]{1,2})?$' then raise exception 'اكتب المبلغ' using hint = 'amount'; end if;
  amt := (p->>'amount')::numeric;
  if amt <> room then raise exception 'اللي فاضل من الزيادة % ج.م — راجع الرقم', room using hint = 'moved'; end if;
  why := btrim(coalesce(p->>'note', ''));
  if length(why) not between 5 and 500 then raise exception 'اكتب البيان (5 حروف على الأقل)' using hint = 'note'; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('cash_case_settlement', k.id, 'إيراد خدمة ما اتسجلتش وقتها — ' || g.name, sh.id, me) returning id into ent;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, '1111', amt, 0), (ent, '4110', 0, amt);
  -- an undecided case is closed as a system mistake; a decision someone already wrote stays as it is
  update clinic_finance.cash_cases c set
      responsibility = case when c.status = 'decided' then c.responsibility else 'process_error' end,
      decision = case when c.status = 'decided' then c.decision else 'correct_records' end,
      decision_note = case when c.status = 'decided' then c.decision_note else why end, status = 'decided',
      settle_status = 'approved', settle_kind = 'service_income', settle_note = why, settle_by = me, settle_at = now(), settle_reviewed_by = me, settle_reviewed_at = now(),
      settle_review_note = why, settle_entry_id = ent, updated_by = me, updated_at = now() where c.id = k.id;
  if clinic_finance.treasury_balance(g.id) <> book + amt then raise exception 'رصيد الدرج ما اتظبطش — مفيش حاجة اتسجلت'; end if;
  res := jsonb_build_object('case_id', k.id, 'entry_id', ent, 'amount', amt, 'book', book, 'after', book + amt);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_service', k.id, res || jsonb_build_object('note', why, 'before', to_jsonb(k)));
  insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'cash_case_service', p, res, now());
  return res;
end $$;
revoke all on function public.clinic_finance_owner_case_service(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_owner_case_service(text, jsonb, uuid) to authenticated;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

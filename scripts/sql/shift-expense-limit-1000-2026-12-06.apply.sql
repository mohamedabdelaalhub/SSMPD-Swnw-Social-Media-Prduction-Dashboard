-- APPLY (COMMIT) — scripts/sql/shift-expense-limit-1000-2026-12-06.apply.sql — only after the dry-run passed, with the owner's word
begin;
-- «مصروفات الوردية»: حد المصروف الواحد 1000 وحد الوردية 1000 لكل خزن التحصيل بتاعة الاستقبال (owner 2026-12-06 via main chat 7:
-- «حد الصرف في الوردية للموظف الواحد يبقي ١٠٠٠ بدل ٣٠٠»). The official path: public.clinic_finance_shift_expense('set_limits') as the
-- owner (finance review access) — the same call as «تعديل الهامش» on the screen, audited per register (action shift_expense_limits).
-- Scope: collection registers (treasury_kind 'collection'), except the accounting intermediate register «خزينة مريم — الحسابات»
-- (0102010201 — she does not use shift expenses). Main custody untouched. The drawer float's own per-spend limit (300) is NOT changed here.
create temp table sx_before on commit drop as
  select r.id, r.name, r.account_code, r.shift_expense_allowance allowance, r.shift_expense_max max_one,
         (select a.name from public.admins a where a.id = r.assigned_to) holder
    from clinic_finance.registers r where r.treasury_kind = 'collection' and coalesce(r.account_code, '') <> '0102010201';
do $$
declare own_u uuid; r record; n int := 0;
begin
  select user_id into own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active;
  if own_u is null then raise exception 'حساب المالك مش موجود'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_u::text, true);
  for r in select id from sx_before order by name loop
    perform public.clinic_finance_shift_expense('set_limits', jsonb_build_object('register_id', r.id, 'allowance', 1000, 'max', 1000));
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'مفيش خزن تحصيل'; end if;
  if exists (select 1 from clinic_finance.registers x join sx_before b on b.id = x.id where x.shift_expense_allowance <> 1000 or x.shift_expense_max <> 1000) then
    raise exception 'الحد ما اتعدّلش على كل الخزن'; end if;
  if (select count(*) from clinic_finance.audit where action = 'shift_expense_limits' and entity_id in (select id from sx_before) and actor = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
        and (detail->>'max')::numeric = 1000) < n then raise exception 'التعديل ما اتسجّلش في السجل'; end if;
  raise notice 'OK: % خزنة — حد المصروف الواحد 1000 وحد الوردية 1000', n;
end $$;
select b.name, b.holder, b.allowance as before_allowance, b.max_one as before_max, x.shift_expense_allowance as after_allowance, x.shift_expense_max as after_max
  from sx_before b join clinic_finance.registers x on x.id = b.id order by b.name;
commit;

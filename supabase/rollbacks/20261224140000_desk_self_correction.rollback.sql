-- Exact rollback of 20261224140000_desk_self_correction. The posted corrections stay (they are normal entries on receipts and expenses).
-- Refused while a correction still waits for «راجعت»: its only record is in the table this file drops.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare s record; d text;
begin
  if to_regclass('clinic_finance.self_fixes') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.self_fixes where reviewed_at is null) then raise exception 'فيه تصليحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('self_fix wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_finance.self_fix_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for s in select * from clinic_finance.self_fix_saved_defs loop
    d := pg_get_functiondef(s.name::regprocedure);
    d := replace(d, 'and not (e.source=''reception_method_fix'' and clinic_finance.method_fix_ok(e.source_id,e.shift_id,new.credit)) and e.source<>''shift_expense''', 'and e.source<>''shift_expense''');
    d := replace(d, 'where e.source <> ''shift_expense_undo'' and not (e.source = ''shift_expense'' and exists (select 1 from clinic_finance.entries un where un.source = ''shift_expense_undo'' and un.source_id = e.source_id)) and e.source not like ''reception\_%''', 'where e.source not like ''reception\_%''');
    if d is distinct from s.def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', s.name; end if;
    execute s.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_self_fix() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function public.clinic_finance_self_fix_review(uuid, text);
  drop function public.clinic_reception_self_fix(uuid, text, jsonb, uuid);
  drop function clinic_finance.method_fix_ok(uuid, uuid, numeric);
  drop table clinic_finance.self_fixes;
  drop table clinic_finance.self_fix_saved_defs;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;

-- Exact rollback of 20261224160000_desk_void_unpaid. The posted corrections stay (normal entries). Refused while one still waits for «راجعت».
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.void_direct_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.cancel_refunds where direct and reviewed_at is null) then raise exception 'فيه تصليحات لسه ما اتراجعتش — راجعها الأول'; end if;
  if position('void_direct wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if (select count(*) from clinic_reception.void_direct_saved_defs) <> 5 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.void_direct_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_void_direct() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  drop function clinic_reception.void_direct_apply(uuid, uuid, uuid, text);
  drop function clinic_reception.void_direct_ok(uuid, uuid);
  drop table clinic_reception.void_direct_saved_defs;
  alter table clinic_reception.cancel_refunds drop column direct, drop column payer_amount;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;

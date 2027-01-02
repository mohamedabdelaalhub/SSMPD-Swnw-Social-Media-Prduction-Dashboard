-- A count approved from a file: goods that leave with no cost written in the file take the stock's own cost, like the count of the screen (inventory_approve_count).
-- Before: with 0 pieces and no cost (or a cost of 0) the goods left and nothing was posted, so the books kept their value and the next purchase got a wrong average.
-- A cost that IS written in the file is used as today, for a shortage and for a surplus. Whether the stock's own cost should win over it is the financial manager's answer:
-- clinic_finance.count_file_own_cost_on() is false = as today. The opening balance from a file is as before. Movements already recorded are not touched.
-- Rollback: supabase/rollbacks/20270104216000_count_file_own_cost.rollback.sql — live test: tests/check-fix-count-file-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: a cost written in the file of a count is used
create function clinic_finance.count_file_own_cost_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.count_file_own_cost_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', array['6bad6dcc85328da98f2fad23bfc5237d'], array['e17d1c19b94318274906453b8f752341'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
$q$,
     $q$   delta:=qty-expected;
   if clinic_finance.count_file_own_cost_on() or (delta<0 and coalesce(cost,0)=0) then
    cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
   end if;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

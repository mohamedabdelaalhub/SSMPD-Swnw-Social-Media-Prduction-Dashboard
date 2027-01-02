-- Exact way back of 20270104216000_count_file_own_cost.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', array['e17d1c19b94318274906453b8f752341'], array['6bad6dcc85328da98f2fad23bfc5237d'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.inventory_approve_import(uuid,boolean)', $q$   delta:=qty-expected;
   if clinic_finance.count_file_own_cost_on() or (delta<0 and coalesce(cost,0)=0) then
    cost:=coalesce(nullif(public.inventory_location_cost(b.location_id,iid,lid,false),0),(select nullif(l.unit_cost,0) from public.inventory_lots l where l.id=lid),
    (select nullif(sum(m.quantity_delta*m.unit_cost)/nullif(sum(m.quantity_delta),0),0) from public.inventory_movements m where m.item_id=iid and m.quantity_delta>0),case when delta>0 then cost end);
   end if;
$q$,
     $q$   delta:=qty-expected;
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.count_file_own_cost_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;

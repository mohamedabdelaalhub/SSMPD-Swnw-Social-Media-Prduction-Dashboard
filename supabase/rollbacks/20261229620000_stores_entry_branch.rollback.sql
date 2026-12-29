-- Exact rollback of 20261229620000_stores_entry_branch: the saved text of every function goes back (checked by md5). No data is touched.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin if to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is null then raise exception 'الملف غير مطبّق'; end if; end $$;
do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('clinic_finance.post_purchase()', 'b5be9c9281192307a434bdccd326a369', 'f44281dc3459be5d95eb2669bfb9d302'),
    ('clinic_finance.post_inventory_usage()', '403e77033bd36738e06977a08d7b5541', '9ca0c6793403a3357a3c021a6b357de8'),
    ('clinic_finance.post_waste()', '057b060b1b5833692d9abcc04c303f16', '0dae92aa7c44a3ae8814fe976cf6a536'),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 'd555771fdeb514712cfab366f9c8aff9', '63b59a98e8908457249709cd08cf70b9')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('clinic_finance.post_purchase()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_purchase'$x$,
        $x$perform clinic_finance.post('inventory_purchase'$x$),
      ('clinic_finance.post_inventory_usage()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_count'$x$,
        $x$perform clinic_finance.post('inventory_count'$x$),
      ('clinic_finance.post_inventory_usage()', 2, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_usage'$x$,
        $x$perform clinic_finance.post('inventory_usage'$x$),
      ('clinic_finance.post_waste()', 1, 1, $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_waste'$x$,
        $x$perform clinic_finance.post('inventory_waste'$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 1, 1, $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main
     and public.inventory_store_branch(id) = public.inventory_store_branch(central);$x$,
        $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main;$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 2, 1, $x$from public.inventory_locations l where l.active and l.is_main and public.inventory_store_branch(l.id) = public.inventory_store_branch(central)),$x$,
        $x$from public.inventory_locations l where l.active and l.is_main),$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
drop function clinic_finance.post_stock_entry(uuid, text, uuid, text, uuid, text, text, numeric);
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;

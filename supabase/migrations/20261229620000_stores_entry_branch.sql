-- DRAFT for the owner, not applied. Stores of the branches, step 4 of 4: THE ENTRY FOLLOWS THE STORE. Needs 20261229600000.
-- Buying, using, counting and wasting stock write an entry without a shift, so its branch was the one PICKED on the screen of whoever saved it. It is now the store's branch.
-- Amounts, accounts and descriptions are the same. Entries already written are not touched (step 1 counts the ones on another branch).
-- The direct supplier invoice is entered on the central store and moved afterwards, so it accepts only a main store of the same branch until step 5.
-- Rollback: supabase/rollbacks/20261229620000_stores_entry_branch.rollback.sql · Live dry-run of the three files: tests/stores-branch-split-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is null then raise exception 'طبّق 20261229600000 أولًا'; end if;
  if to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- clinic_finance.post with the branch of the store, through the setting clinic_finance.stamp_branch() already reads. The setting is put back as it was
create function clinic_finance.post_stock_entry(p_location uuid, p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare was text := coalesce(current_setting('clinic_finance.entry_branch', true), ''); v uuid;
begin
  perform set_config('clinic_finance.entry_branch', public.inventory_store_branch(p_location)::text, true);
  v := clinic_finance.post(p_source, p_source_id, p_description, p_shift, p_debit, p_credit, p_amount);
  perform set_config('clinic_finance.entry_branch', was, true);
  return v;
end $$;
revoke all on function clinic_finance.post_stock_entry(uuid, text, uuid, text, uuid, text, text, numeric) from public, anon, authenticated;

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('clinic_finance.post_purchase()', 'f44281dc3459be5d95eb2669bfb9d302', 'b5be9c9281192307a434bdccd326a369'),
    ('clinic_finance.post_inventory_usage()', '9ca0c6793403a3357a3c021a6b357de8', '403e77033bd36738e06977a08d7b5541'),
    ('clinic_finance.post_waste()', '0dae92aa7c44a3ae8814fe976cf6a536', '057b060b1b5833692d9abcc04c303f16'),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', '63b59a98e8908457249709cd08cf70b9', 'd555771fdeb514712cfab366f9c8aff9')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('clinic_finance.post_purchase()', 1, 1, $x$perform clinic_finance.post('inventory_purchase'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_purchase'$x$),
      ('clinic_finance.post_inventory_usage()', 1, 1, $x$perform clinic_finance.post('inventory_usage'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_usage'$x$),
      ('clinic_finance.post_inventory_usage()', 2, 1, $x$perform clinic_finance.post('inventory_count'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_count'$x$),
      ('clinic_finance.post_waste()', 1, 1, $x$perform clinic_finance.post('inventory_waste'$x$,
        $x$perform clinic_finance.post_stock_entry(new.location_id,'inventory_waste'$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 1, 1, $x$from public.inventory_locations l where l.active and l.is_main),$x$,
        $x$from public.inventory_locations l where l.active and l.is_main and public.inventory_store_branch(l.id) = public.inventory_store_branch(central)),$x$),
      ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', 2, 1, $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main;$x$,
        $x$where id = nullif(p_payload->>'location_id', '')::uuid and active and is_main
     and public.inventory_store_branch(id) = public.inventory_store_branch(central);$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;

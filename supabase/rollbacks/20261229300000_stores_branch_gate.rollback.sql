-- Exact rollback of 20261229300000_stores_branch_gate: the saved text of every function goes back (checked by md5). No data is touched.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is null then raise exception 'الملف غير مطبّق'; end if;
  if to_regprocedure('public.inventory_lot_seen(uuid,uuid[],boolean)') is not null or to_regprocedure('clinic_finance.post_stock_entry(uuid,text,uuid,text,uuid,text,text,numeric)') is not null then raise exception 'ارجع عن 20261229320000 و20261229310000 أولًا'; end if;
end $$;
do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_location_can(uuid,text)', 'ec96054f304109e5b371dbc25eb0e4b9', 'a30deef94c8390ac48ce81ec6822b750'),
    ('public.inventory_my_access()', 'dab9545eaab5a77f5b332d3180f9e665', 'a76c2618f2d73822d3ef15006dd1957f'),
    ('public.inventory_prepare_count(uuid)', '9ee089736484ef5e191348b4afbdcbf4', 'a3d8fc94813bf8cad72ebf8623e0561e'),
    ('public.inventory_save_count_draft(uuid,jsonb,boolean)', '449a71583c17df1db5b8b80b8466e36f', 'f99c86342f79aaccf94820839e22e62f'),
    ('clinic_finance.inventory_snapshot_before_invoice(uuid)', '43750134d6fcf6bb6c3fb9b10ff6f9f8', '1930d47fe7af330a199f8cba5c39763a'),
    ('public.inventory_stores_overview()', 'aca03d33412dec6e6192e551d7744bc6', 'afca5bbb21a491e20173d8706ea13da2')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_location_can(uuid,text)', 1, 1, $x$ else false end) end
 -- the store's branch: reading follows the branch picker, an action only asks whether the person may act in that branch
 and case when p_action='view' then public.inventory_store_read(p_location) else public.inventory_store_act(p_location) end;$x$,
        $x$ else false end) end;$x$),
      ('public.inventory_location_can(uuid,text)', 2, 1, $x$case p_action when 'view' then true when 'access' then true when 'manage'$x$,
        $x$case p_action when 'view' then true when 'manage'$x$),
      ('public.inventory_location_can(uuid,text)', 3, 1, $x$then p_action in ('view','access','manage',$x$,
        $x$then p_action in ('view','manage',$x$),
      ('public.inventory_my_access()', 1, 1, $x$public.inventory_location_can(l.id,'access')$x$,
        $x$public.inventory_location_can(l.id,'view')$x$),
      ('public.inventory_prepare_count(uuid)', 1, 1, $x$not public.inventory_location_can(s.location_id,'access')$x$,
        $x$not public.inventory_location_can(s.location_id,'view')$x$),
      ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 1, 1, $x$not public.inventory_location_can(s.location_id,'access')$x$,
        $x$not public.inventory_location_can(s.location_id,'view')$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 1, 1, $x$where (r.requester_id=me or (can_manage and public.inventory_store_branch(r.supply_location_id)=public.inventory_store_branch(v_loc))) order by r.requested_at$x$,
        $x$where (can_manage or r.requester_id=me) order by r.requested_at$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 2, 1, $x$from public.inventory_movements where location_id in (select l.id from public.inventory_locations l where public.inventory_location_can(l.id,'view')) group by$x$,
        $x$from public.inventory_movements where public.inventory_location_can(location_id,'view') group by$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 3, 1, $x$where a.active and public.inventory_store_act(s.location_id) and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$,
        $x$where a.active and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 4, 1, $x$where l.active and (public.inventory_location_can(l.id,'view') or (public.inventory_location_can(v_loc,'request') and public.inventory_store_act(l.id))))$x$,
        $x$where l.active and (public.inventory_location_can(l.id,'view') or public.inventory_location_can(v_loc,'request')))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 5, 1, $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using hint=case when public.inventory_is_manager() or public.inventory_my_access() then 'no_store_in_branch' else '' end; end if;$x$,
        $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب'; end if;$x$),
      ('public.inventory_stores_overview()', 1, 1, $x$where r.requester_id = me or ((case when r.supply_location_id is null then (select public.inventory_store_read(null)) else r.supply_location_id = any((select public.inventory_read_stores())::uuid[]) end) and exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage')))$x$,
        $x$where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
      if (length(d) - length(replace(d, e.old_, ''))) / length(e.old_) <> e.times then raise exception 'موضع التعديل % في % غير مطابق. لم يُطبَّق شيء', e.i, f.sig; end if;
      d := replace(d, e.old_, e.new_);
    end loop;
    execute d;
    select md5(p.prosrc) into m from pg_proc p where p.oid = to_regprocedure(f.sig);
    if m <> f.after_ then raise exception 'نص الدالة % بعد التعديل غير مطابق (%). لم يُطبَّق شيء', f.sig, m; end if;
  end loop;
end $patch$;
drop function public.inventory_read_stores();
drop function public.inventory_store_read(uuid);
drop function public.inventory_branch_read(uuid);
drop function public.inventory_store_act(uuid);
drop function public.inventory_branch_act(uuid);
drop function public.inventory_store_branch(uuid);
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;

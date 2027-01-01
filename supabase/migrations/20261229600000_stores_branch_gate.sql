-- DRAFT for the owner, not applied. Stores of the branches, step 2 of 4: THE GATE.
-- public.inventory_location_can() also asks for the store's branch, so every function that passes through it separates the branches at once.
--   'view' (reading) follows the branch picker; every other word is an ACTION and asks only whether the person may act in the store's branch.
--   'access' is new: may the person reach the store at all, whatever is picked (starting and saving a count, showing the stores tab).
-- A store without a branch (the central store) = the main branch. Super admin and financial manager act in every branch, as today.
-- Swnw's answers do not change: every store of today belongs to the main branch. No table, row, price or balance changes.
-- Run docs/one-off-sql/stores-branch-split-measure.READONLY.sql first (step 1).
-- Rollback: supabase/rollbacks/20261229600000_stores_branch_gate.rollback.sql · Live dry-run of the three files: tests/stores-branch-split-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_store_branch(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.my_branch_ids()') is null or public.default_branch_id() is null then raise exception 'نظام الفروع غير مكتمل'; end if;
end $$;

-- scope-decision: public.inventory_store_branch = shared
-- THE ONE PLACE that says which branch a store belongs to. No branch (the central store, or no store at all) = the main branch.
-- Any number of branches: nothing here knows a branch by its id. A level above the branch would be added here and in inventory_branch_act / inventory_branch_read.
create function public.inventory_store_branch(p_location uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select l.branch_id from public.inventory_locations l where l.id = p_location), public.default_branch_id()) $$;

-- ACT: may this person work in the branch? The picker has no say, so changing it never blocks or moves a sale
create function public.inventory_branch_act(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.sees_all_branches() or coalesce(coalesce(p_branch, public.default_branch_id()) = any(public.my_branch_ids()), false) $$;
create function public.inventory_store_act(p_location uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_act(public.inventory_store_branch(p_location)) $$;

-- READ: the same branches, narrowed by the picker. The answer of public.branch_read_ids() (nothing picked, or a pick that is no longer theirs = all of their branches),
-- written out because it is asked once per row in places
create function public.inventory_branch_read(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_act(p_branch) and not exists (select 1 from public.admin_active_branch k where k.admin_id = public.my_admin_id()
    and k.branch_id is distinct from coalesce(p_branch, public.default_branch_id()) and k.branch_id = any(public.my_branch_ids())) $$;
create function public.inventory_store_read(p_location uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.inventory_branch_read(public.inventory_store_branch(p_location)) $$;
-- the same for every store at once, for lists: ask once, then compare
create function public.inventory_read_stores() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(array_agg(l.id), '{}') from public.inventory_locations l where public.inventory_store_read(l.id) $$;

revoke all on function public.inventory_store_branch(uuid) from public, anon;
grant execute on function public.inventory_store_branch(uuid) to authenticated, service_role;
revoke all on function public.inventory_branch_act(uuid) from public, anon;
grant execute on function public.inventory_branch_act(uuid) to authenticated, service_role;
revoke all on function public.inventory_store_act(uuid) from public, anon;
grant execute on function public.inventory_store_act(uuid) to authenticated, service_role;
revoke all on function public.inventory_branch_read(uuid) from public, anon;
grant execute on function public.inventory_branch_read(uuid) to authenticated, service_role;
revoke all on function public.inventory_store_read(uuid) from public, anon;
grant execute on function public.inventory_store_read(uuid) to authenticated, service_role;
revoke all on function public.inventory_read_stores() from public, anon;
grant execute on function public.inventory_read_stores() to authenticated, service_role;

do $patch$
declare f record; e record; o oid; d text; m text;
begin
  -- 1) the function and the md5 of its text (pg_proc.prosrc): what must be there, and what is there after
  for f in select * from (values
    ('public.inventory_location_can(uuid,text)', 'a30deef94c8390ac48ce81ec6822b750', 'ec96054f304109e5b371dbc25eb0e4b9'),
    ('public.inventory_my_access()', 'a76c2618f2d73822d3ef15006dd1957f', 'dab9545eaab5a77f5b332d3180f9e665'),
    ('public.inventory_prepare_count(uuid)', 'a3d8fc94813bf8cad72ebf8623e0561e', '9ee089736484ef5e191348b4afbdcbf4'),
    ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 'f99c86342f79aaccf94820839e22e62f', '449a71583c17df1db5b8b80b8466e36f'),
    ('clinic_finance.inventory_snapshot_before_invoice(uuid)', '1930d47fe7af330a199f8cba5c39763a', '43750134d6fcf6bb6c3fb9b10ff6f9f8'),
    ('public.inventory_stores_overview()', 'afca5bbb21a491e20173d8706ea13da2', 'aca03d33412dec6e6192e551d7744bc6')) t(sig, before_, after_) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    -- 2) only these lines change, each found the expected number of times
    for e in select * from (values
      ('public.inventory_location_can(uuid,text)', 1, 1, $x$then p_action in ('view','manage',$x$,
        $x$then p_action in ('view','access','manage',$x$),
      ('public.inventory_location_can(uuid,text)', 2, 1, $x$case p_action when 'view' then true when 'manage'$x$,
        $x$case p_action when 'view' then true when 'access' then true when 'manage'$x$),
      ('public.inventory_location_can(uuid,text)', 3, 1, $x$ else false end) end;$x$,
        $x$ else false end) end
 -- the store's branch: reading follows the branch picker, an action only asks whether the person may act in that branch
 and case when p_action='view' then public.inventory_store_read(p_location) else public.inventory_store_act(p_location) end;$x$),
      ('public.inventory_my_access()', 1, 1, $x$public.inventory_location_can(l.id,'view')$x$,
        $x$public.inventory_location_can(l.id,'access')$x$),
      ('public.inventory_prepare_count(uuid)', 1, 1, $x$not public.inventory_location_can(s.location_id,'view')$x$,
        $x$not public.inventory_location_can(s.location_id,'access')$x$),
      ('public.inventory_save_count_draft(uuid,jsonb,boolean)', 1, 1, $x$not public.inventory_location_can(s.location_id,'view')$x$,
        $x$not public.inventory_location_can(s.location_id,'access')$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 1, 1, $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب'; end if;$x$,
        $x$raise exception 'لم تُحدد مسؤوليات مخازن لهذا الحساب' using hint=case when public.inventory_is_manager() or public.inventory_my_access() then 'no_store_in_branch' else '' end; end if;$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 2, 1, $x$where l.active and (public.inventory_location_can(l.id,'view') or public.inventory_location_can(v_loc,'request')))$x$,
        $x$where l.active and (public.inventory_location_can(l.id,'view') or (public.inventory_location_can(v_loc,'request') and public.inventory_store_act(l.id))))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 3, 1, $x$where a.active and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$,
        $x$where a.active and public.inventory_store_act(s.location_id) and (public.inventory_is_manager() or public.inventory_location_can(s.location_id,'view') or public.inventory_location_can(v_loc,'request'))$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 4, 1, $x$from public.inventory_movements where public.inventory_location_can(location_id,'view') group by$x$,
        $x$from public.inventory_movements where location_id in (select l.id from public.inventory_locations l where public.inventory_location_can(l.id,'view')) group by$x$),
      ('clinic_finance.inventory_snapshot_before_invoice(uuid)', 5, 1, $x$where (can_manage or r.requester_id=me) order by r.requested_at$x$,
        $x$where (r.requester_id=me or (can_manage and public.inventory_store_branch(r.supply_location_id)=public.inventory_store_branch(v_loc))) order by r.requested_at$x$),
      ('public.inventory_stores_overview()', 1, 1, $x$where r.requester_id = me or exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage'))$x$,
        $x$where r.requester_id = me or ((case when r.supply_location_id is null then (select public.inventory_store_read(null)) else r.supply_location_id = any((select public.inventory_read_stores())::uuid[]) end) and exists (select 1 from public.inventory_locations l where l.active and public.inventory_location_can(l.id, 'manage')))$x$)) t(sig, i, times, old_, new_) where t.sig = f.sig order by t.i loop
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

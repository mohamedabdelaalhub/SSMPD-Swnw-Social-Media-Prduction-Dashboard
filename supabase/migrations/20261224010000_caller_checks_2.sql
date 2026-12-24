-- Caller checks, second part. Behaviour for staff is unchanged.
-- 1) Six stock helpers that 202610160003 had closed were opened again by the blanket grant list in 20261125180000. Close them again
--    (every caller is a SECURITY DEFINER function; no screen or edge function calls them).
-- 2) my_role() is NULL without a staff row, so "my_role() not in (...)" let it through: coalesce, two places.
-- 3) The doctors list (patients screen) answers staff only.
-- 4) Two functions ran a step before their caller check: the check is now the first line.
begin;
do $$
declare f text; d text; i int; n int; sig text;
  p text[][] := array[
    ['public.ai_clip_overview_before_money_scope(uuid)',
     $a$if public.my_role() not in ('super_admin','general_manager','designer','page_manager') then$a$,
     $b$if coalesce(public.my_role(), '') not in ('super_admin','general_manager','designer','page_manager') then$b$],
    ['public.select_video_cover(uuid,uuid)',
     $a$if me is null or public.my_role() not in ('page_manager','general_manager','super_admin') then$a$,
     $b$if me is null or coalesce(public.my_role(), '') not in ('page_manager','general_manager','super_admin') then$b$],
    ['public.clinic_reception_source_fix(uuid,text,jsonb)',
     $a$if p_action = 'approve' and exists (select 1 from clinic_reception.source_fixes x$a$,
     $b$if public.my_admin_id() is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_action = 'approve' and exists (select 1 from clinic_reception.source_fixes x$b$],
    ['public.clinic_finance_employee_debt(text,jsonb)',
     $a$p := coalesce(p, '{}'::jsonb);$a$,
     $b$if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);$b$],
    ['public.list_active_sono_doctors()',
     $a$where a.has_archive_view_only and a.active$a$,
     $b$where public.my_admin_id() is not null and a.has_archive_view_only and a.active$b$]];
begin
  foreach f in array array[
    'public.inventory_allocate(uuid,numeric)', 'public.inventory_allocate_at(uuid,uuid,numeric,boolean,uuid)',
    'public.inventory_available(uuid)', 'public.inventory_lot_remaining(uuid)',
    'public.inventory_location_balance(uuid,uuid,uuid,boolean)', 'public.inventory_location_cost(uuid,uuid,uuid,boolean)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  for i in 1 .. array_length(p, 1) loop
    -- 20261218610000 may have moved the body to ro_inner (public keeps a supervisor wrapper): patch the body
    sig := p[i][1];
    if to_regprocedure(replace(sig, 'public.', 'ro_inner.')) is not null then sig := replace(sig, 'public.', 'ro_inner.'); end if;
    d := pg_get_functiondef(sig::regprocedure);
    if position(p[i][3] in d) > 0 then raise exception '% is already patched', p[i][1]; end if;
    n := (length(d) - length(replace(d, p[i][2], ''))) / length(p[i][2]);
    if n <> 1 then raise exception 'anchor in % found % times: review before applying', p[i][1], n; end if;
    execute replace(d, p[i][2], p[i][3]);
  end loop;
end $$;
notify pgrst, 'reload schema';
commit;

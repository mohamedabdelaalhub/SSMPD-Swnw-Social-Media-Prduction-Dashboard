-- The 7 table rules that followed the 20261218610000 rename to a function nobody may run: they call public.money_scope() again
-- (same expression otherwise), so reading these tables works again and the supervisor rule applies.
begin;
set local search_path = pg_catalog;
set local lock_timeout = '3s';
do $$
declare r record; q text; c text; v_sql text; n int := 0;
  p text[][] := array[['ad_campaigns','money roles read ad_campaigns'], ['media_buyer_plans','money roles read media_buyer_plans'],
    ['media_buyer_actions','money roles read media_buyer_actions'], ['meta_ad_performance_lifetime','money roles read meta_ad_performance_lifetime'],
    ['contracting_partner_transactions','contracting_security_select'], ['contracting_settlements','contracting_security_select'],
    ['lead_invoices','leads archive grant select']];
  i int;
begin
  for i in 1 .. array_length(p, 1) loop
    select qual, with_check into q, c from pg_policies where schemaname = 'public' and tablename = p[i][1] and policyname = p[i][2];
    if q is null or position('money_scope_before_supervisor()' in q) = 0 then
      raise exception 'rule "%" on % is not as expected: review before applying', p[i][2], p[i][1]; end if;
    q := replace(q, 'money_scope_before_supervisor()', 'money_scope()');
    -- lead invoice rows carry a file name (may hold a patient name): a supervisor needs sup_money AND sup_patients
    if p[i][1] = 'lead_invoices' then q := format('(%s) and (not public.is_supervisor() or public.sup_patients())', q); end if;
    v_sql := format('alter policy %I on public.%I using (%s)', p[i][2], p[i][1], q);
    if c is not null then v_sql := v_sql || format(' with check (%s)', replace(c, 'money_scope_before_supervisor()', 'money_scope()')); end if;
    execute v_sql;
  end loop;
end $$;
notify pgrst, 'reload schema';
commit;

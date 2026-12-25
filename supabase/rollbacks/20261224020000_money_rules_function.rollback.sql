-- Rollback of 20261224020000_money_rules_function (puts the previous, failing, rules back).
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
    if q is null or position('money_scope()' in q) = 0 then
      raise exception 'rule "%" on % is not as expected: review before applying', p[i][2], p[i][1]; end if;
    q := replace(q, 'money_scope()', 'money_scope_before_supervisor()');
    if p[i][1] = 'lead_invoices' then q := 'public.has_leads_archive_grant() and public.money_scope_before_supervisor() <> ''none'''; end if;
    v_sql := format('alter policy %I on public.%I using (%s)', p[i][2], p[i][1], q);
    if c is not null then v_sql := v_sql || format(' with check (%s)', replace(c, 'money_scope()', 'money_scope_before_supervisor()')); end if;
    execute v_sql;
  end loop;
end $$;
notify pgrst, 'reload schema';
commit;

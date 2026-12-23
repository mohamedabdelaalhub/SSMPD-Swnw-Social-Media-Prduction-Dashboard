-- Dry run for 20261224020000 (it contains the migration). Counts and error codes only. Everything ROLLS BACK. Run as postgres.
begin;
create temp table _r(phase text, who text, tbl text, result text) on commit drop;
do $$
declare a record; t text; v text; n bigint;
begin
  for a in (select distinct on (role) role, user_id from public.admins where active and user_id is not null order by role, user_id)
       union all select 'no staff row', gen_random_uuid() loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    foreach t in array array['ad_campaigns','media_buyer_plans','media_buyer_actions','meta_ad_performance_lifetime',
        'contracting_partner_transactions','contracting_settlements','lead_invoices'] loop
      begin
        execute 'set local role authenticated';
        execute format('select count(*) from public.%I', t) into n;
        v := n::text;
      exception when others then v := sqlstate;
      end;
      reset role;
      insert into _r values ('before', a.role, t, v);
    end loop;
  end loop;
end $$;
-- ===== the migration =====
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
    v_sql := format('alter policy %I on public.%I using (%s)', p[i][2], p[i][1], replace(q, 'money_scope_before_supervisor()', 'money_scope()'));
    if c is not null then v_sql := v_sql || format(' with check (%s)', replace(c, 'money_scope_before_supervisor()', 'money_scope()')); end if;
    execute v_sql;
  end loop;
end $$;
set local search_path = pg_catalog, public, pg_temp;
do $$
declare a record; t text; v text; n bigint;
begin
  for a in (select distinct on (role) role, user_id from public.admins where active and user_id is not null order by role, user_id)
       union all select 'no staff row', gen_random_uuid() loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    foreach t in array array['ad_campaigns','media_buyer_plans','media_buyer_actions','meta_ad_performance_lifetime',
        'contracting_partner_transactions','contracting_settlements','lead_invoices'] loop
      begin
        execute 'set local role authenticated';
        execute format('select count(*) from public.%I', t) into n;
        v := n::text;
      exception when others then v := sqlstate;
      end;
      reset role;
      insert into _r values ('after', a.role, t, v);
    end loop;
  end loop;
end $$;
select b.who, b.tbl, b.result as before, a.result as after from _r b join _r a on a.who = b.who and a.tbl = b.tbl and a.phase = 'after'
 where b.phase = 'before' order by 1, 2;
rollback;

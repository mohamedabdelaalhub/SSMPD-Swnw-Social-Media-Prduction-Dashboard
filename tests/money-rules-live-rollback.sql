-- Dry run for 20261224020000 (it contains the migration). Counts and error codes only. Everything ROLLS BACK. Run as postgres.
begin;
create temp table _r(phase text, who text, tbl text, result text) on commit drop;
-- one account per distinct money_scope (owner / general manager first, so the writes are tested by a writer)
create temp table _who(role text, user_id uuid) on commit drop;
do $$ declare a record; sc text; begin
  create temp table _seen(scope text) on commit drop;
  for a in select role, user_id from public.admins where active and user_id is not null
            order by (role = 'super_admin') desc, (role = 'general_manager') desc, role, user_id loop
    perform set_config('request.jwt.claims', json_build_object('sub', a.user_id, 'role', 'authenticated')::text, true);
    sc := public.money_scope();
    if not exists (select 1 from _seen where scope = sc) then insert into _seen values (sc); insert into _who values (a.role || ' (' || sc || ')', a.user_id); end if;
  end loop;
  insert into _who values ('no staff row', gen_random_uuid());
end $$;
do $$
declare a record; t text; v text; n bigint; col text; row_tid tid;
begin
  for a in select role, user_id from _who loop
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
      -- the write: one existing row updated to its own value with RETURNING, undone at once. 1 = saved, 0 = nothing changed, or an error code
      select quote_ident(x.attname) into col from pg_attribute x
       where x.attrelid = ('public.' || t)::regclass and x.attnum > 0 and not x.attisdropped and x.attgenerated = '' and x.attidentity <> 'a'
         and has_column_privilege('authenticated', x.attrelid, x.attnum, 'update')
       order by exists (select 1 from pg_index i where i.indrelid = x.attrelid and x.attnum = any(i.indkey)), x.attnum limit 1;
      execute format('select ctid from public.%I limit 1', t) into row_tid;
      if col is null then v := 'no update grant';
      elsif row_tid is null then v := 'empty table';
      else
        begin
          execute 'set local role authenticated';
          execute format('update public.%I set %s = %s where ctid = $1 returning 1', t, col, col) using row_tid;
          get diagnostics n = row_count;
          raise exception using errcode = 'P0099', message = n::text;
        exception when sqlstate 'P0099' then v := sqlerrm; when others then v := sqlstate;
        end;
        reset role;
      end if;
      insert into _r values ('before', a.role, t || ' (write)', v);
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
    q := replace(q, 'money_scope_before_supervisor()', 'money_scope()');
    -- lead invoice rows carry a file name (may hold a patient name): a supervisor needs sup_money AND sup_patients
    if p[i][1] = 'lead_invoices' then q := format('(%s) and (not public.is_supervisor() or public.sup_patients())', q); end if;
    v_sql := format('alter policy %I on public.%I using (%s)', p[i][2], p[i][1], q);
    if c is not null then v_sql := v_sql || format(' with check (%s)', replace(c, 'money_scope_before_supervisor()', 'money_scope()')); end if;
    execute v_sql;
  end loop;
end $$;
set local search_path = pg_catalog, public, pg_temp;
do $$
declare a record; t text; v text; n bigint; col text; row_tid tid;
begin
  for a in select role, user_id from _who loop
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
      -- the write: one existing row updated to its own value with RETURNING, undone at once. 1 = saved, 0 = nothing changed, or an error code
      select quote_ident(x.attname) into col from pg_attribute x
       where x.attrelid = ('public.' || t)::regclass and x.attnum > 0 and not x.attisdropped and x.attgenerated = '' and x.attidentity <> 'a'
         and has_column_privilege('authenticated', x.attrelid, x.attnum, 'update')
       order by exists (select 1 from pg_index i where i.indrelid = x.attrelid and x.attnum = any(i.indkey)), x.attnum limit 1;
      execute format('select ctid from public.%I limit 1', t) into row_tid;
      if col is null then v := 'no update grant';
      elsif row_tid is null then v := 'empty table';
      else
        begin
          execute 'set local role authenticated';
          execute format('update public.%I set %s = %s where ctid = $1 returning 1', t, col, col) using row_tid;
          get diagnostics n = row_count;
          raise exception using errcode = 'P0099', message = n::text;
        exception when sqlstate 'P0099' then v := sqlerrm; when others then v := sqlstate;
        end;
        reset role;
      end if;
      insert into _r values ('after', a.role, t || ' (write)', v);
    end loop;
  end loop;
end $$;
select b.who, b.tbl, b.result as before, a.result as after from _r b join _r a on a.who = b.who and a.tbl = b.tbl and a.phase = 'after'
 where b.phase = 'before' order by 1, 2;
rollback;

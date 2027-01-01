-- Caller sweep, after 20261224000000. Everything ROLLS BACK. As postgres. Shapes and names only, never a value.
-- Part A: every STABLE / IMMUTABLE definer function a signed-in account may run, called as an account with no staff row
--         (random uuid for uuid arguments, NULL for the rest). One row per function that answers (refusals are not listed).
-- Part B: VOLATILE ones are NOT called: listed from their text when no caller check is visible in the body.
begin;
create temp table _r(part text, fn text, shape text) on commit drop;
do $$ declare f record; v text; sh text; n bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  for f in select p.proname, p.proretset, p.oid::regprocedure::text sig,
      format('public.%I(%s)', p.proname, coalesce((select string_agg(case when t = 'uuid'::regtype then 'gen_random_uuid()' else 'null::' || format_type(t, null) end, ',' order by o)
        from unnest(p.proargtypes) with ordinality x(t, o)), '')) call
      from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.prosecdef and p.provolatile <> 'v' and p.prorettype <> 'trigger'::regtype
       and has_function_privilege('authenticated', p.oid, 'execute') order by 1 loop
    sh := null;
    begin
      execute 'set local role authenticated';
      if f.proretset then execute format('select count(*) from %s', f.call) into n; sh := case when n = 0 then 'empty' else 'rows ' || n end;
      else
        execute format('select (%s)::text', f.call) into v;
        sh := case when v is null then 'null' when v in ('false', 'f') then 'false' when v in ('true', 't') then 'TRUE' when v in ('[]', '{}', '') then 'empty' when v = '0' then 'zero'
                   when v = 'all' then 'ALL' when left(v, 1) = '{' then 'object, ' || length(v) || ' chars' when left(v, 1) = '[' then 'list, ' || length(v) || ' chars' else 'value, ' || length(v) || ' chars' end;
      end if;
      raise exception using errcode = 'P0099', message = sh;
    exception when sqlstate 'P0099' then sh := sqlerrm; when others then sh := null;
    end;
    reset role;
    if sh is not null then insert into _r values ('A answers', f.sig, sh); end if;
  end loop;
end $$;
insert into _r
select 'B volatile, no check in text', p.oid::regprocedure::text,
       case when p.prosrc ~* 'my_role\(\)\s*(not\s+in|<>|!=)' then 'role compare without coalesce' else 'no caller check seen' end
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.prosecdef and p.provolatile = 'v' and p.prorettype <> 'trigger'::regtype
   and has_function_privilege('authenticated', p.oid, 'execute')
   and (p.prosrc ~* 'my_role\(\)\s*(not\s+in|<>|!=)'
     or p.prosrc !~* '(require_staff_caller|auth\.(uid|role|jwt)\(|my_admin_id|effective_admin_id|my_role|has_role|is_super|[a-z_]*(access|manager|allowed|can_)[a-z_]*\(|request\.jwt)');
select part, fn, shape from _r order by 1, (shape in ('null', 'false', 'empty', 'zero')), 2;
rollback;

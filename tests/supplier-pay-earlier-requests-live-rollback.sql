-- LIVE dry-run of 20261224380000_supplier_pay_earlier_requests (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres, before the apply.
-- Throwaway people and supplier only. Prints t/f rows; no names and no real figures. Expected: every row t.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
create temp table spe_res(chk text, ok boolean, detail text) on commit drop;
create temp table spe_ctx(k text primary key, v uuid) on commit drop;
create temp table spe_keep(k text primary key, j jsonb) on commit drop;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …}
create function pg_temp.as_(p_who text, p_sql text, a1 text default null, a2 jsonb default null) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join spe_ctx c on c.v = a.id where c.k = p_who); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  begin execute p_sql into v using a1, a2; exception when others then v := jsonb_build_object('error', sqlerrm); end;
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
do $$ declare r text[]; u uuid; a uuid; s uuid; tag text := left(gen_random_uuid()::text, 8);
begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['checker', 'general_manager'], ['cashier', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'spe-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'spe-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة (rollback) ' || r[1] || tag, r[2], true) returning id into a;
    insert into spe_ctx values (r[1], a);
  end loop;
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || tag) returning id into s; insert into spe_ctx values ('sup', s), ('t1', gen_random_uuid()), ('t2', gen_random_uuid()), ('t3', gen_random_uuid());
end $$;
insert into spe_keep select 'ctx', pg_temp.as_('maker', 'select public.clinic_finance_supplier_pay($1, $2)', 'context', jsonb_build_object('supplier_id', (select v from spe_ctx where k = 'sup')));
insert into spe_keep select 'defs', jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '')) from pg_proc p where p.oid = 'clinic_finance.supplier_pay_before_wht(text,jsonb)'::regprocedure;
-- migration body, verbatim: supabase/migrations/20261224380000_supplier_pay_earlier_requests.sql
-- >>> body >>>
create table clinic_finance.supplier_earlier_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_earlier_saved_defs enable row level security;
revoke all on clinic_finance.supplier_earlier_saved_defs from public, anon, authenticated;

-- the payment requests that named an invoice (or the opening balance) of this supplier: every one still waiting, and the last refused one when no
-- payment was approved on that invoice after it. The invoice itself may be missing from 'invoices' (all of it held by a waiting request).
create function clinic_finance.supplier_pay_requests(p_supplier uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (
    select coalesce(a.receipt_id, a.opening_id) inv, a.receipt_id, a.opening_id, a.amount, x.status, x.created_at, x.review_note,
           row_number() over (partition by coalesce(a.receipt_id, a.opening_id), x.status = 'pending' order by x.created_at desc, x.id) n
      from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions x on x.id = a.action_id
     where x.supplier_id = p_supplier and x.kind = 'supplier_payment')
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', t.inv, 'kind', case when t.opening_id is null then 'invoice' else 'opening' end,
           'reference', coalesce(r.reference, 'رصيد افتتاحي'), 'status', t.status, 'at', t.created_at, 'amount', t.amount,
           'reason', case when t.status = 'rejected' then nullif(btrim(coalesce(t.review_note, '')), '') end) order by t.created_at, t.inv), '[]'::jsonb)
    from t left join clinic_finance.supplier_receipts r on r.id = t.receipt_id
   where t.status = 'pending' or (t.status = 'rejected' and t.n = 1)
$$;
revoke all on function clinic_finance.supplier_pay_requests(uuid) from public, anon, authenticated;

do $do$
declare fn constant text := 'clinic_finance.supplier_pay_before_wht(text,jsonb)'; r record; d text; n int;
begin
  d := pg_get_functiondef(fn::regprocedure);
  insert into clinic_finance.supplier_earlier_saved_defs(name, def) values (fn, d);
  for r in select * from (values
    -- how an old payment was paid
    (1, $a$'at', coalesce(a.reviewed_at, a.created_at), 'label', a.reference) u$a$, $b$'at', coalesce(a.reviewed_at, a.created_at), 'label', a.reference, 'method', a.method) u$b$),
    -- what other waiting payments hold of the balance (the same sum the request is refused on), and the earlier requests
    (2, $a$'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'));$a$,
        $b$'held', (select coalesce(sum(h.amount), 0) from clinic_finance.supplier_actions h where h.supplier_id = sup and h.kind = 'supplier_payment' and h.status = 'pending'),
      'requests', clinic_finance.supplier_pay_requests(sup),
      'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'));$b$)) v(i, a, b) order by i loop
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.i, fn, n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  update clinic_finance.supplier_earlier_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = fn::regprocedure) where name = fn;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare sup text := (select v::text from spe_ctx where k = 'sup'); v jsonb; op text; p1 text; p2 text; pid uuid;
  pay constant text := 'select public.clinic_finance_supplier_pay($1, $2)';
  cmd constant text := 'select to_jsonb(public.clinic_finance_supplier_command($1, $2, gen_random_uuid()))';
  who jsonb := jsonb_build_object('supplier_id', sup); req jsonb := who || jsonb_build_object('mode', 'amount', 'method', 'bank', 'note', 'تجربة');
begin
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('01 every old key of the context is as it was; the new ones are empty', (v - 'held' - 'requests') = (select j from spe_keep where k = 'ctx') and v->'requests' = '[]' and (v->>'held')::numeric = 0, coalesce(v->>'error', ''));
  -- an approved opening balance of 1,000
  v := pg_temp.as_('maker', cmd, 'request', jsonb_build_object('kind', 'supplier_opening', 'supplier_id', sup, 'direction', 'payable', 'amount', 1000, 'as_of', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'reference', 'OB-T', 'note', 'تجربة'));
  op := v#>>'{}'; v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', op, 'approve', true, 'note', 'تجربة'));
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 300, 'reference', 'T-1', 'token', (select k.v from spe_ctx k where k.k = 't1'))); p1 := v->>'id';
  insert into spe_res values ('02 a request is saved as before', p1 is not null, coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('03 it shows as waiting on its line, and as held', (v->>'held')::numeric = 300 and jsonb_array_length(v->'requests') = 1 and v#>>'{requests,0,status}' = 'pending'
    and v#>>'{requests,0,invoice_id}' = op and (v#>>'{requests,0,amount}')::numeric = 300 and v#>'{requests,0,reason}' = 'null', coalesce(v->>'error', ''));
  v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', p1, 'approve', false, 'note', 'سبب تجربة'));
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('04 once refused: refused, with the reason, nothing held', (v->>'held')::numeric = 0 and jsonb_array_length(v->'requests') = 1 and v#>>'{requests,0,status}' = 'rejected' and v#>>'{requests,0,reason}' = 'سبب تجربة', coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', pay, 'request', req || jsonb_build_object('amount', 200, 'reference', 'T-2', 'token', (select k.v from spe_ctx k where k.k = 't2'))); p2 := v->>'id';
  update clinic_finance.supplier_actions set created_at = created_at - interval '1 day' where id = p1::uuid; -- one transaction = one now()
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('05 asked again: both are listed', jsonb_array_length(v->'requests') = 2, coalesce(v->>'error', ''));
  v := pg_temp.as_('checker', cmd, 'review', jsonb_build_object('id', p2, 'approve', true, 'note', 'تجربة'));
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('06 a payment approved after it: the old refusal is not shown any more', v->'requests' = '[]', coalesce(v->>'error', ''));
  -- an old payment no invoice knows
  pid := gen_random_uuid(); insert into clinic_finance.supplier_actions(id, kind, supplier_id, amount, method, reference, note, payload, created_by, token, status, reviewed_at)
    values (pid, 'supplier_payment', sup::uuid, 100, 'bank', 'OLD-' || left(pid::text, 8), 'تجربة', jsonb_build_object('kind', 'supplier_payment', 'supplier_id', sup, 'amount', 100, 'method', 'bank', 'reference', 'OLD-' || left(pid::text, 8), 'invoices', '[]'::jsonb), (select c.v from spe_ctx c where c.k = 'maker'), gen_random_uuid(), 'approved', now());
  v := pg_temp.as_('maker', pay, 'context', who);
  insert into spe_res values ('07 an old unlinked payment says how it was paid', jsonb_array_length(v->'unlinked') = 1 and v#>>'{unlinked,0,method}' = 'bank', coalesce(v->>'error', ''));
  v := pg_temp.as_('cashier', pay, 'context', who);
  insert into spe_res values ('08 reception is refused as before', v ? 'error', coalesce(v->>'error', ''));
  insert into spe_res select '09 nobody may call the new function directly', not bool_or(has_function_privilege(w, 'clinic_finance.supplier_pay_requests(uuid)', 'execute')), '' from unnest(array['anon', 'authenticated']) w;
end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_finance.supplier_earlier_saved_defs order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function clinic_finance.supplier_pay_requests(uuid);
drop table clinic_finance.supplier_earlier_saved_defs;
-- <<< rollback <<<
insert into spe_res select '10 the rollback gives the function back byte for byte, same rights', (select j from spe_keep where k = 'defs') = jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '')), count(*) || ' function'
  from pg_proc p where p.oid = 'clinic_finance.supplier_pay_before_wht(text,jsonb)'::regprocedure;
select chk, ok, detail from spe_res union all select '99 all', bool_and(ok), count(*) filter (where ok is not true) || ' failed' from spe_res order by 1;
rollback;

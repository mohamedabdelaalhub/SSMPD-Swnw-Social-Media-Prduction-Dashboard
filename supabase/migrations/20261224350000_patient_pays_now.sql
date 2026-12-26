-- «المريض يدفع دلوقتي» from one server function (readiness report, item 4). On top of 20261224220000_collect_shares.
-- Every collection window asks clinic_reception_arrival ('due' / 'shares') and shows what it answers; the screens keep no price formula of their own.
-- No table of money is touched and nothing is posted. Rollback: supabase/rollbacks/20261224350000_patient_pays_now.rollback.sql
-- Live dry-run: tests/patient-pays-now-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.visit_pays_now(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.order_share(uuid)') is null then raise exception 'طبّق 20261224220000 (على المريض وعلى الجهة) الأول'; end if;
  if to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null or to_regprocedure('clinic_prices.round_patient(numeric)') is null then raise exception 'طبّق التحصيل عند الوصول الأول'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.pays_now_saved_defs(name text primary key, def text not null, new_md5 text not null);
alter table clinic_reception.pays_now_saved_defs enable row level security;
revoke all on clinic_reception.pays_now_saved_defs from public, anon, authenticated;

-- 1. three server places that worked the amount out by themselves now ask the functions that already answer it. The estimate of a waiting service
--    (order_patient_estimate / order_share) stays as it is: since 2026-12-23 it equals the invoice to the piaster (the test compares them).
do $$
declare d text; hits int; fn regprocedure;
  -- function, anchor (regular expression, must be there once), replacement
  edits text[][] := array[
    ['public.clinic_reception_cross_shift(uuid,text,jsonb,uuid)',
     'owed := coalesce\(\(select sum\(greatest\(clinic_reception\.due\(i\.id\), 0\)\).*?o\.status = ''ordered''\), 0\);',
     'owed := clinic_reception.visit_to_collect(v.id);   -- the same amount every collection window asks for'],
    ['clinic_reception_collect_review(uuid,uuid)',
     '''payer_amount'', coalesce\(\(to_jsonb\(i\)->>''payer_amount''\)::numeric, 0\), ''payer'', en\.name,',
     '''payer_amount'', coalesce((to_jsonb(i)->>''payer_amount'')::numeric, (clinic_reception.order_share(o.id)->>''payer'')::numeric, 0),
          ''payer'', coalesce(en.name, clinic_reception.order_share(o.id)->>''payer_name''),
          ''patient_due'', case when i.id is null then (clinic_reception.order_share(o.id)->>''patient'')::numeric end,'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)',
     'begin\s+if p_action = ''request'' then',
     'begin
  if p_action = ''quote'' then   -- the total while the form is being filled
    perform clinic_reception.access(p_workspace, ''view'');
    return jsonb_build_object(''total'', clinic_reception.custom_package_total(nullif(p->>''price_per_visit'', '''')::numeric, nullif(p->>''visits'', '''')::int, nullif(p->>''upfront_discount'', '''')::numeric));
  end if;
  if p_action = ''request'' then'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)', 'round\(x\.price_per_visit \* x\.visits \* \(1 - x\.upfront_discount / 100\), 2\)',
     'clinic_reception.custom_package_total(x.price_per_visit, x.visits, x.upfront_discount)'],
    ['public.clinic_reception_custom_package(uuid,text,jsonb)', 'round\(r\.price_per_visit \* r\.visits \* \(1 - r\.upfront_discount / 100\), 2\)',
     'clinic_reception.custom_package_total(r.price_per_visit, r.visits, r.upfront_discount)']];
begin
  for i in 1 .. array_length(edits, 1) loop
    fn := case when edits[i][1] like 'public.%' then to_regprocedure(edits[i][1])
               else coalesce(to_regprocedure('ro_inner.' || edits[i][1]), to_regprocedure('public.' || edits[i][1])) end;
    if fn is null then raise exception 'دالة ناقصة: %', edits[i][1]; end if;
    d := pg_get_functiondef(fn);
    select count(*) into hits from regexp_matches(d, edits[i][2], 'g');
    if hits <> 1 then raise exception 'الدالة % شكلها اتغيّر (% مكان) — راجع الملف', fn, hits; end if;
    insert into clinic_reception.pays_now_saved_defs values ((select n.nspname || '.' || p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.oid = fn), d, '')
      on conflict (name) do nothing;
    execute regexp_replace(d, edits[i][2], replace(edits[i][3], '\', '\\'));
  end loop;
end $$;

-- 2. THE answer to «the patient pays now» for a visit; every collection window reads it
create function clinic_reception.visit_pays_now(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('to_collect', t.amount, 'waiting', w.patient, 'invoices', d.due, 'payer', w.payer,
                            'advance', least(t.amount, w.patient))      -- the part that is taken before «تنفيذ»; the rest is on invoices
    from (select clinic_reception.visit_to_collect(p_visit) amount) t
    cross join (select coalesce(sum((s.x->>'patient')::numeric), 0) patient, coalesce(sum((s.x->>'payer')::numeric), 0) payer
                  from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) x) s
                 where o.visit_id = p_visit and o.status = 'ordered') w
    cross join (select coalesce(sum(greatest(clinic_reception.due(i.id), 0)), 0) due from clinic_reception.invoices i where i.visit_id = p_visit) d
$$;
revoke all on function clinic_reception.visit_pays_now(uuid) from public, anon, authenticated;

-- 3. a package that is being asked for: its total, in one place (form, list, approved package)
create function clinic_reception.custom_package_total(p_price numeric, p_visits int, p_upfront numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$ select round(round(p_price, 2) * p_visits * (1 - round(coalesce(p_upfront, 0), 2) / 100), 2) $$;
revoke all on function clinic_reception.custom_package_total(numeric, int, numeric) from public, anon, authenticated;

-- 4. the screens: 'due' (one visit) and 'shares' (the visits on the screen) carry that answer
alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_pays_now;
alter function public.arrival_before_pays_now(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_pays_now(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- pays_now wrapper
declare r jsonb; ids uuid[];
begin
  r := clinic_reception.arrival_before_pays_now(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if r ? 'money_hidden' then return r; end if;
  if p_action = 'due' and nullif(r->>'visit_id', '') is not null then
    return r || jsonb_build_object('pays_now', clinic_reception.visit_pays_now((r->>'visit_id')::uuid));
  elsif p_action = 'shares' then
    begin
      select array_agg(x::uuid) into ids from jsonb_array_elements_text(coalesce(p_payload->'visit_ids', '[]'::jsonb)) x;
    exception when others then ids := null; end;
    return r || jsonb_build_object('visits', coalesce((
      select jsonb_agg(jsonb_build_object('visit_id', v.id) || clinic_reception.visit_pays_now(v.id))
        from clinic_reception.visits v where v.workspace_id = p_workspace and v.id = any(ids[1:200])), '[]'::jsonb));
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
do $$ declare x record; begin
  for x in select * from clinic_reception.pays_now_saved_defs loop
    update clinic_reception.pays_now_saved_defs s set new_md5 = (select md5(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname || '.' || p.proname = x.name) where s.name = x.name;
  end loop;
end $$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;

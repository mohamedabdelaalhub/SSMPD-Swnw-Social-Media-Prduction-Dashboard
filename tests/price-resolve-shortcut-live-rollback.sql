-- Live dry-run of 20261223250000_price_resolve_shortcut — ONE transaction ending in ROLLBACK. Reads prices only: takes no reception lock and builds no snapshot.
-- Compares the full answer of clinic_prices.resolve before and after for EVERY priced service, today and 60 days ahead, at its reception
-- price and at its base price. Prints counts and times only.
begin;
set local lock_timeout = '1s';
set local statement_timeout = '30s';
create temp table rs_in on commit drop as
  select s.id, v.base, x.d from public.pricing_services s cross join lateral (select s.base_price::numeric base union
      select r.price from clinic_reception.services r where r.pricing_service_id = s.id and r.active) v
   cross join (values (clinic_reception.today()), (clinic_reception.today() + 60)) x(d) where v.base is not null;
create temp table rs_out(id uuid, base numeric, d date, step text, r jsonb) on commit drop;
create temp table rs_ms(step text, ms numeric) on commit drop;
create function pg_temp.rs_run(p_step text) returns void language plpgsql as $f$
declare x record; j jsonb; t0 timestamptz := clock_timestamp();
begin
  for x in select * from rs_in loop
    begin j := clinic_prices.resolve(x.id, x.base, x.d, null); exception when others then j := jsonb_build_object('refused', sqlerrm); end;
    insert into rs_out values (x.id, x.base, x.d, p_step, j);
  end loop;
  insert into rs_ms values (p_step, extract(epoch from clock_timestamp() - t0) * 1000);
end $f$;
select pg_temp.rs_run('before');
create temp table rs_acl on commit drop as select coalesce(proacl::text, '') a, prosecdef s, proconfig::text c, provolatile v from pg_proc where oid = 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure;
-- >>> body >>>
do $do$
declare fn constant regprocedure := 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure; d text := pg_get_functiondef(fn); m text;
  a constant text := $a$  if p_contract is null and jsonb_typeof(r->'price') = 'number' and not clinic_prices.is_pulse(p_service) then   -- a laser pulse keeps its exact price, whatever it is
$a$;
  ins constant text := $b$  if p_contract is null and jsonb_typeof(r->'price') = 'number' then
    pr := (r->>'price')::numeric;   -- already on its step (whole piaster under 1, quarter under 50, whole pound from 50): round_unit would give it back in both directions
    if pr = round(pr, 2) and (pr < 1 or pr = trunc(pr) or (pr < 50 and pr * 4 = trunc(pr * 4))) then return r; end if;
  end if;
$b$;
begin
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> '926014686d3e54f8a806132fd8074c11' then raise exception 'clinic_prices.resolve اتغيّرت عن النسخة المتوقعة (md5 %)', m; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل في clinic_prices.resolve مش موجودة مرة واحدة'; end if;
  create table clinic_prices.resolve_shortcut_saved(name text primary key, def text not null);
  alter table clinic_prices.resolve_shortcut_saved enable row level security;
  revoke all on clinic_prices.resolve_shortcut_saved from public, anon, authenticated;
  insert into clinic_prices.resolve_shortcut_saved values (fn::text, d);
  execute replace(d, a, ins || a);
end $do$;
-- <<< body <<<
select pg_temp.rs_run('after');
create temp table rs_res(n serial, chk text, ok boolean, detail text) on commit drop;
insert into rs_res(chk, ok, detail) select '01 every price answer identical', count(*) > 0 and count(*) filter (where a.r is distinct from b.r) = 0,
  count(distinct a.id) || ' services · ' || count(*) || ' answers · different ' || count(*) filter (where a.r is distinct from b.r)
  from rs_out a join rs_out b on b.step = 'after' and b.id = a.id and b.base = a.base and b.d = a.d where a.step = 'before';
insert into rs_res(chk, ok, detail) select '02 grants and settings unchanged', (a, s, c, v) is not distinct from (coalesce(p.proacl::text, ''), p.prosecdef, p.proconfig::text, p.provolatile), p.proacl::text
  from rs_acl, pg_proc p where p.oid = 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure;
insert into rs_res(chk, ok, detail) select '03 INFO time for all answers', true, string_agg(step || ' ' || round(ms) || ' ms', ' · ' order by step desc) from rs_ms;
insert into rs_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' rows' from rs_res;
select n, chk, ok, detail from rs_res order by n;
rollback;

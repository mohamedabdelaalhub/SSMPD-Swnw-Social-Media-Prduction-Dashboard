-- Live dry-run of 20261220100000_patient_price_rounding («بلاش القروش») — ONE transaction ending in ROLLBACK: nothing kept. As postgres;
-- the journal actor is a THROWAWAY super_admin (claims only, no role switch). THROWAWAY items, patient, booking (2099), visit, order and
-- invoice in the first live reception workspace (all rolled back). No names printed.
-- 00 body applied · 01 item prices round up (inventory 177.78 → 178, reception 40.74 → 41) · 02 pharmacy ceiling: 0.50 step / unchanged +
-- logged · 03 the real sync_stock leaves no reception price with piasters · 04 price list resolve: patient price whole, contract price
-- unchanged · 05 service invoice 297.50 → 298, patient_rounding 0.50, posted 1122 → 4118 «فروق تقريب أسعار» (reception + finance
-- ledgers) · 06 whole invoice untouched, no posting · 07 the coverage line is patched exactly once, old body saved · 08 the rollback
-- block (verbatim) restores the command body, resolve and drops the rest.
begin;
set local statement_timeout = '120s';
create temp table rp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table rp_ctx(kk text primary key, vv text) on commit drop;
create function pg_temp.rp_show() returns trigger language plpgsql as $f$ begin raise notice 'RP % | % | %', new.chk, new.ok, new.detail; return null; end $f$;
create trigger rp_show after insert on rp_res for each row execute function pg_temp.rp_show();
do $pre$
declare u uuid; a uuid; w uuid; fn oid;
begin
  u := gen_random_uuid();
  insert into auth.users(id, aud, role, email, created_at, updated_at)
    values (u, 'authenticated', 'authenticated', 'rp-su-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active)
    values (u, 'rp-su-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) su', 'super_admin', true) returning id into a;
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if w is null then raise exception 'no live reception workspace'; end if;
  select p.oid into fn from pg_proc p where p.prosrc like '%left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;%';
  insert into rp_ctx values ('su', u), ('su_a', a), ('w', w), ('cmd', fn::regprocedure::text), ('cmd_md5', md5(pg_get_functiondef(fn))),
    ('resolve_md5', md5(pg_get_functiondef('clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure))),
    ('pt_before', (select count(*) from clinic_reception.items where workspace_id = w and sale_price <> ceil(sale_price)));
end $pre$;
do $$ begin
  if to_regprocedure('clinic_prices.round_patient(numeric)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_prices.resolve(uuid,numeric,date,uuid)') is null or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regclass('clinic_finance.accounts') is null or to_regclass('clinic_reception.invoices') is null then
    raise exception 'ملفات الاستقبال / لوائح الأسعار / الحسابات غير مطبّقة'; end if;
  if (select count(*) from pg_proc where prosrc like '%left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;%') <> 1 then
    raise exception 'سطر حساب حصة جهة التغطية مش موجود مرة واحدة بالظبط'; end if;
end $$;
-- >>> body >>>
create function clinic_prices.round_patient(v numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$ select ceil(v) $$;
revoke all on function clinic_prices.round_patient(numeric) from public, anon, authenticated;

create table clinic_prices.rounding_saved_defs(sig text primary key, def text not null);
alter table clinic_prices.rounding_saved_defs enable row level security;
revoke all on clinic_prices.rounding_saved_defs from public, anon, authenticated;

create table clinic_reception.price_round_events(
  id bigserial primary key,
  at timestamptz not null default now(),
  source text not null check (source in ('reception_items', 'inventory_items')),
  inventory_item_id uuid,
  reception_item_id uuid,
  from_price numeric(14,2),
  to_price numeric(14,2),
  ceiling numeric(14,2));
alter table clinic_reception.price_round_events enable row level security;
revoke all on clinic_reception.price_round_events from public, anon, authenticated;
revoke all on sequence clinic_reception.price_round_events_id_seq from public, anon, authenticated;

-- A. an item price, rounded up, never above a pharmacy ceiling (whole pound, else the 0.50 step, else unchanged)
create function clinic_reception.round_item_price(v numeric, cap numeric) returns numeric
language sql immutable set search_path = pg_catalog as $$
  select case when v is null or v <= 0 then v
              when cap is null or ceil(v) <= cap then ceil(v)
              when ceil(v * 2) / 2 <= cap then ceil(v * 2) / 2
              else v end
$$;
revoke all on function clinic_reception.round_item_price(numeric, numeric) from public, anon, authenticated;

create function clinic_reception.price_round_reception() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric; r numeric;
begin
  if new.sale_price is not null and new.sale_price > 0 and new.sale_price <> ceil(new.sale_price) then
    select nullif(to_jsonb(i)->>'max_sale_price', '')::numeric into cap from public.inventory_items i where i.id = new.inventory_item_id;
    r := clinic_reception.round_item_price(new.sale_price, cap);
    if r <> ceil(new.sale_price) then
      insert into clinic_reception.price_round_events(source, inventory_item_id, reception_item_id, from_price, to_price, ceiling)
        values ('reception_items', new.inventory_item_id, new.id, new.sale_price, r, cap);
    end if;
    new.sale_price := r;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_round_reception() from public, anon, authenticated;
create trigger zzzzz_reception_price_round before insert or update on clinic_reception.items
  for each row execute function clinic_reception.price_round_reception();

create function clinic_reception.price_round_inventory() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare cap numeric := nullif(to_jsonb(new)->>'max_sale_price', '')::numeric; r numeric;
begin
  if new.current_sale_price is not null and new.current_sale_price > 0 and new.current_sale_price <> ceil(new.current_sale_price) then
    r := clinic_reception.round_item_price(new.current_sale_price, cap);
    if r <> ceil(new.current_sale_price) then
      insert into clinic_reception.price_round_events(source, inventory_item_id, from_price, to_price, ceiling)
        values ('inventory_items', new.id, new.current_sale_price, r, cap);
    end if;
    new.current_sale_price := r;
  end if;
  return new;
end $$;
revoke all on function clinic_reception.price_round_inventory() from public, anon, authenticated;
create trigger zzzzz_inventory_price_round before insert or update on public.inventory_items
  for each row execute function clinic_reception.price_round_inventory();

-- B. price lists: a whole-pound patient price at resolve time (list data unchanged; contract prices unchanged)
alter function clinic_prices.resolve(uuid, numeric, date, uuid) rename to resolve_before_rounding;
revoke all on function clinic_prices.resolve_before_rounding(uuid, numeric, date, uuid) from public, anon, authenticated;
create function clinic_prices.resolve(p_service uuid, p_base numeric, p_date date, p_contract uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; pr numeric;
begin
  r := clinic_prices.resolve_before_rounding(p_service, p_base, p_date, p_contract);   -- arguments passed through unchanged (its refusals too)
  if p_contract is null and jsonb_typeof(r->'price') = 'number' then
    pr := (r->>'price')::numeric;
    if pr > 0 and pr <> ceil(pr) then
      r := r || jsonb_build_object('price', clinic_prices.round_patient(pr), 'price_before_rounding', pr);
    end if;
  end if;
  return r;
end $$;
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;

-- C. the patient's service invoice, rounded up; the difference is its own revenue line
insert into clinic_finance.accounts(code, name, kind) values ('4118', 'فروق تقريب أسعار', 'income') on conflict (code) do nothing;
do $$ begin   -- the chart's own row (system account, like every account created by a migration)
  if to_regclass('clinic_finance.account_config') is not null then
    insert into clinic_finance.account_config(code, is_system) values ('4118', true) on conflict (code) do nothing; end if;
end $$;
alter table clinic_reception.invoices add column patient_rounding numeric(14,2) not null default 0;

create function clinic_reception.invoice_round_patient() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.kind = 'service' and new.order_id is not null and new.package_id is null and new.amount <> ceil(new.amount) then
    new.patient_rounding := ceil(new.amount) - new.amount;
    new.amount := ceil(new.amount);
  end if;
  return new;
end $$;
revoke all on function clinic_reception.invoice_round_patient() from public, anon, authenticated;
create trigger invoice_round_patient before insert on clinic_reception.invoices
  for each row execute function clinic_reception.invoice_round_patient();

create function clinic_reception.invoice_round_post() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.patient_rounding > 0 then
    perform clinic_reception.post(new.workspace_id, 'price_rounding', new.id, 'فروق تقريب أسعار — ' || coalesce(new.description, 'خدمة'),
      '1122', '4118', new.patient_rounding,
      jsonb_build_object('patient_id', new.patient_id, 'visit_id', new.visit_id, 'order_id', new.order_id, 'invoice_id', new.id));
  end if;
  return null;
end $$;
revoke all on function clinic_reception.invoice_round_post() from public, anon, authenticated;
create trigger invoice_round_post after insert on clinic_reception.invoices
  for each row execute function clinic_reception.invoice_round_post();

-- D. coverage: the payer's share gives up the piasters so the patient's share is a whole pound
do $$
declare fn oid; d text; n int;
  a text := 'left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;';
  b text := 'left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;
    -- the patient pays whole pounds (20261220100000): the payer gives up the piasters
    if cover>0 and cover<i.amount then cover:=i.amount-clinic_prices.round_patient(i.amount-cover);end if;';
begin
  select p.oid into fn from pg_proc p where p.prosrc like '%' || a || '%';
  d := pg_get_functiondef(fn);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'cover anchor found % times (expected 1)', n; end if;
  insert into clinic_prices.rounding_saved_defs values (fn::regprocedure::text, d);
  execute replace(d, a, b);
end $$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.rp(k text) returns text language sql as $f$ select vv from rp_ctx where kk = k $f$;
insert into rp_res(chk, ok, detail) select '00 body applied', to_regprocedure('clinic_prices.round_patient(numeric)') is not null
  and to_regprocedure('clinic_prices.resolve_before_rounding(uuid,numeric,date,uuid)') is not null
  and (select count(*) from pg_trigger where not tgisinternal and tgname in ('zzzzz_reception_price_round', 'zzzzz_inventory_price_round', 'invoice_round_patient', 'invoice_round_post')) = 4,
  'helper + wrapper + 4 triggers';
do $$ declare ii uuid; rx uuid; begin
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, patient_billable, track_lots, pending_review, created_by)
    values ('تجربة تقريب (rollback) A', 'تجربة (rollback)', 'قطعة', 0, 177.78, true, false, false, pg_temp.rp('su_a')::uuid) returning id into ii;
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, inventory_item_id)
    values (pg_temp.rp('w')::uuid, 'RP-DRYRUN-A-' || left(ii::text, 8), 'تجربة تقريب (rollback) A', 'قطعة', 0, 40.74, ii) returning id into rx;
  insert into rp_ctx values ('a_inv', ii), ('a_rx', rx);
end $$;
insert into rp_res(chk, ok, detail) select '01 item prices round up', i.current_sale_price = 178 and rx.sale_price = 41,
  'inventory ' || i.current_sale_price || ' · reception ' || rx.sale_price
  from public.inventory_items i, clinic_reception.items rx where i.id = pg_temp.rp('a_inv')::uuid and rx.id = pg_temp.rp('a_rx')::uuid;
do $$ declare ii uuid; v1 numeric; v2 numeric; begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'max_sale_price') then
    insert into rp_res(chk, ok, detail) values ('02 pharmacy ceiling', true, 'skipped: no max_sale_price column on this database'); return; end if;
  execute $q$insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, max_sale_price, patient_billable, track_lots, pending_review, created_by)
    values ('تجربة تقريب (rollback) C', 'تجربة (rollback)', 'قطعة', 0, 12.20, 12.50, true, false, false, $1) returning id$q$ into ii using pg_temp.rp('su_a')::uuid;
  select current_sale_price into v1 from public.inventory_items where id = ii;
  execute 'update public.inventory_items set max_sale_price = 12.35, current_sale_price = 12.35 where id = $1' using ii;
  select current_sale_price into v2 from public.inventory_items where id = ii;
  insert into rp_res(chk, ok, detail) values ('02 pharmacy ceiling: 12.20 under 12.50 → 12.50; 12.35 under 12.35 → stays + logged',
    v1 = 12.5 and v2 = 12.35 and (select count(*) from clinic_reception.price_round_events where inventory_item_id = ii) = 2, v1 || ' · ' || v2);
end $$;
do $$ begin perform clinic_reception.sync_stock(pg_temp.rp('w')::uuid); end $$;
insert into rp_res(chk, ok, detail) select '03 after the real sync_stock: no reception price with piasters', count(*) = 0,
  count(*) || ' left (before: ' || pg_temp.rp('pt_before') || ')'
  from clinic_reception.items where workspace_id = pg_temp.rp('w')::uuid and sale_price <> ceil(sale_price);
-- a resolve call as text: the result, or the refusal message (a contract without an approved list is refused by the inner resolve)
create function pg_temp.rp_resolve(fn text, s uuid, k uuid) returns text language plpgsql as $f$
declare v jsonb;
begin
  execute format('select %s($1, 99.45, current_date, $2)', fn) into v using s, k;
  return v->>'price';
exception when others then return 'ERR ' || sqlerrm;
end $f$;
insert into rp_res(chk, ok, detail) select '04 resolve: patient price = the exact price rounded up; with a contract the wrapper answers exactly as before',
  p = ceil(bp::numeric)::text and c = bc,
  bp || ' → ' || p || ' · contract: ' || left(c, 60)
  from (select pg_temp.rp_resolve('clinic_prices.resolve', s, null) p, pg_temp.rp_resolve('clinic_prices.resolve_before_rounding', s, null) bp,
               pg_temp.rp_resolve('clinic_prices.resolve', s, k) c, pg_temp.rp_resolve('clinic_prices.resolve_before_rounding', s, k) bc
          from (select gen_random_uuid() s, gen_random_uuid() k) g) x;
-- 05/06 run inside a sub-transaction that is undone at its end (live invoices carry deferred constraint triggers: undoing the
-- sub-transaction drops their pending events, so the rollback block below can still alter clinic_reception.invoices). The results are
-- kept in variables and written after the undo.
do $$ declare w uuid := pg_temp.rp('w')::uuid; a uuid := pg_temp.rp('su_a')::uuid; pt uuid; ap uuid; vi uuid; o1 uuid; o2 uuid; sv record; pv uuid;
  i1 uuid; i2 uuid; r5 boolean; d5 text; r6 boolean; d6 text; amt numeric; rnd numeric;
begin
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.rp('su'), 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', pg_temp.rp('su'), true);
    select * into sv from clinic_reception.services where workspace_id = w order by id limit 1;
    select id into pv from clinic_reception.providers where workspace_id = w order by id limit 1;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (w, 'ZZ-DRY-RP-' || left(gen_random_uuid()::text, 6), 'مريض تجربة تقريب — يتلغي', '', a) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (w, pt, pv, sv.id, '2099-01-05 10:00+02', '2099-01-05 10:15+02', 'booked', a) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (w, ap, pt, 'open', a) returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, status, created_by)
      values (w, vi, sv.id, pv, 350, 15, jsonb_build_object('code', sv.code, 'name', 'خدمة تجربة (rollback)', 'department', sv.department, 'bom', '[]'::jsonb), 'ordered', a) returning id into o1;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (w, vi, sv.id, pv, 300, jsonb_build_object('code', sv.code, 'name', 'خدمة تجربة 2 (rollback)', 'department', sv.department, 'bom', '[]'::jsonb), 'ordered', a) returning id into o2;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (w, pt, vi, o1, 'service', 297.50, 'خدمة تجربة (rollback)') returning id, amount, patient_rounding into i1, amt, rnd;
    r5 := amt = 298 and rnd = 0.5
      and (select count(*) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
            where j.source = 'price_rounding' and j.source_id = i1 and ((l.account = '1122' and l.debit = 0.5) or (l.account = '4118' and l.credit = 0.5))) = 2
      and (select count(*) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
            where e.source = 'reception_price_rounding' and l.account = '4118' and l.credit = 0.5
              and e.source_id = (select j.id from clinic_reception.journal j where j.source = 'price_rounding' and j.source_id = i1)) = 1;
    d5 := 'amount ' || amt || ' · rounding ' || rnd;
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description)
      values (w, pt, vi, o2, 'service', 300, 'خدمة تجربة 2 (rollback)') returning id, amount, patient_rounding into i2, amt, rnd;
    r6 := amt = 300 and rnd = 0 and not exists (select 1 from clinic_reception.journal j where j.source = 'price_rounding' and j.source_id = i2);
    d6 := 'amount ' || amt;
    raise exception 'rp_undo';
  exception when others then
    if sqlerrm <> 'rp_undo' then r5 := false; d5 := 'ERROR ' || left(sqlerrm, 180); end if;
  end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into rp_res(chk, ok, detail) values ('05 invoice 297.50 → 298, rounding 0.50 posted 1122 → 4118 (reception + finance)', coalesce(r5, false), d5),
    ('06 whole invoice untouched, nothing posted', coalesce(r6, false), coalesce(d6, 'not reached'));
end $$;
insert into rp_res(chk, ok, detail) select '07 coverage line patched once, old body saved',
  (select count(*) from clinic_prices.rounding_saved_defs) = 1
  and position('cover:=i.amount-clinic_prices.round_patient(i.amount-cover)' in pg_get_functiondef(pg_temp.rp('cmd')::regprocedure)) > 0,
  pg_temp.rp('cmd');
-- 08 the rollback block, verbatim
do $$ declare d text; begin
  for d in select def from clinic_prices.rounding_saved_defs loop execute d; end loop;
end $$;
drop trigger if exists invoice_round_post on clinic_reception.invoices;
drop trigger if exists invoice_round_patient on clinic_reception.invoices;
drop function if exists clinic_reception.invoice_round_post();
drop function if exists clinic_reception.invoice_round_patient();
alter table clinic_reception.invoices drop column if exists patient_rounding;
do $$ begin   -- account 4118 (and its chart row) only when nothing was posted on it
  if not exists (select 1 from clinic_finance.lines l where l.account = '4118') then
    if to_regclass('clinic_finance.account_config') is not null then delete from clinic_finance.account_config where code = '4118'; end if;
    delete from clinic_finance.accounts where code = '4118';
  end if;
end $$;
drop function if exists clinic_prices.resolve(uuid, numeric, date, uuid);
alter function clinic_prices.resolve_before_rounding(uuid, numeric, date, uuid) rename to resolve;
revoke all on function clinic_prices.resolve(uuid, numeric, date, uuid) from public, anon, authenticated;
drop trigger if exists zzzzz_inventory_price_round on public.inventory_items;
drop trigger if exists zzzzz_reception_price_round on clinic_reception.items;
drop function if exists clinic_reception.price_round_inventory();
drop function if exists clinic_reception.price_round_reception();
drop function if exists clinic_reception.round_item_price(numeric, numeric);
drop table if exists clinic_reception.price_round_events;
drop table if exists clinic_prices.rounding_saved_defs;
drop function if exists clinic_prices.round_patient(numeric);
notify pgrst, 'reload schema';
insert into rp_res(chk, ok, detail) select '08 rollback block restores the command body and resolve, drops the rest',
  md5(pg_get_functiondef(pg_temp.rp('cmd')::regprocedure)) = pg_temp.rp('cmd_md5')
  and md5(pg_get_functiondef('clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure)) = pg_temp.rp('resolve_md5')
  and to_regprocedure('clinic_prices.round_patient(numeric)') is null and to_regclass('clinic_reception.price_round_events') is null
  and not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'invoices' and column_name = 'patient_rounding')
  and not exists (select 1 from pg_trigger where tgname in ('zzzzz_reception_price_round', 'zzzzz_inventory_price_round', 'invoice_round_patient', 'invoice_round_post'))
  and not exists (select 1 from clinic_finance.accounts where code = '4118'),
  'restored; account 4118 + its chart row removed (nothing posted on it outside the undone 05)';
insert into rp_res(chk, ok, detail) select '999 all checks ok', bool_and(ok), count(*) filter (where not ok) || ' failed' from rp_res;
select chk, ok, detail from rp_res order by n;
rollback;

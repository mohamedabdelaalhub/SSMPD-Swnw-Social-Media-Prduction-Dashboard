-- Live dry run of supabase/migrations/20261210200000_claim_admin_fee_used_contract.sql (owner 2026-12-10: Press's deferred contract
-- «سجله من اكتوبر ٢٠٢٦» + its cash contract from 2026-11-30 — the claim's admin fee must come from the contract actually used).
-- Self-contained: the migration and rollback bodies are copied VERBATIM below. Ends in ROLLBACK: nothing is kept.
-- Fixtures (inside the transaction, triggers / FK checks off with session_replication_role = replica, like
-- tests/home-unit-nurse-fee-live-rollback.sql): synthetic entities «vt-fee …» — X with a cash contract (2026-11-30, 0 %) and a
-- deferred one (2026-10-01, 5 %), Y with ONE contract (3 %) — their reception entities / entity contracts, invoices (random patient
-- ids, no patient row, no patient data) and claims of 1,000.
-- Checks (PASS / FAIL):
--   1. X, claim quoted on the deferred contract: 0 % before (latest start = cash) → 5 % / 50 after.
--   2. X, claim quoted on the cash contract: 0 % before and after.     3. X, claim with no quoted order: unchanged (0 %).
--   4. Y (one contract), quoted claim and unquoted claim: unchanged (3 % / 30).
--   5. every existing live claim: same result before and after.
--   6. real roles: the owner-level super admin and a plain reception account (docs/LIVE-TESTS.md snippet) get the same figures.
--   7. the rollback body restores the function exactly (md5).
begin;
create temp table cf_res(n int, step text, ok boolean, detail text) on commit drop;
create temp table cf_fx(k text primary key, id uuid) on commit drop;
create temp table cf_before as select (select md5(prosrc) from pg_proc where oid = 'clinic_reception.claim_admin_fee(uuid)'::regprocedure) h;
create temp table cf_live as select c.id, clinic_reception.claim_admin_fee(c.id) r from clinic_reception.claims c;

do $fx$
declare w uuid := (select id from clinic_reception.workspaces where mode = 'live' order by created_at limit 1);
  me uuid := (select id from public.admins where active and role = 'super_admin' order by created_at, id limit 1);
  ex uuid := gen_random_uuid(); ey uuid := gen_random_uuid(); k_cash uuid := gen_random_uuid(); k_def uuid := gen_random_uuid(); k_one uuid := gen_random_uuid();
  rx uuid := gen_random_uuid(); ry uuid := gen_random_uuid(); ec_def uuid := gen_random_uuid(); ec_cash uuid := gen_random_uuid(); ec_one uuid := gen_random_uuid();
  inv uuid; cl uuid; ord uuid; spec record;
begin
  if w is null or me is null then raise exception 'no live workspace / super admin'; end if;
  set local session_replication_role = replica;
  insert into public.contracting_entities(id, name, entity_type, category) values (ex, 'vt-fee X ' || ex, 'other', 'unions'), (ey, 'vt-fee Y ' || ey, 'other', 'insurance');
  insert into public.contracting_entity_contracts(id, entity_id, start_date, end_date, status, booking_billing_kind, admin_fee_percent)
  values (k_cash, ex, '2026-11-30', null, 'active', 'discount', 0), (k_def, ex, '2026-10-01', null, 'active', 'insurer', 5),
         (k_one, ey, '2026-01-01', null, 'active', 'insurer', 3);
  insert into clinic_reception.entities(id, workspace_id, name, kind, contracting_entity_id) values (rx, w, 'vt-fee X', 'insurer', ex), (ry, w, 'vt-fee Y', 'insurer', ey);
  insert into clinic_reception.entity_contracts(id, workspace_id, entity_id, service_code, price, coverage, valid_from, valid_to, reference, terms, status, created_by, external_contract_id)
  values (ec_def, w, rx, 'vt', 1, 0, '2026-01-01', '2027-12-31', 'vt', 'vt', 'active', me, k_def),
         (ec_cash, w, rx, 'vt', 1, 0, '2026-01-01', '2027-12-31', 'vt', 'vt', 'active', me, k_cash),
         (ec_one, w, ry, 'vt', 1, 0, '2026-01-01', '2027-12-31', 'vt', 'vt', 'active', me, k_one);
  for spec in select * from (values ('x_def', rx, ec_def), ('x_cash', rx, ec_cash), ('x_none', rx, null::uuid), ('y_quoted', ry, ec_one), ('y_none', ry, null)) v(k, ent, ec) loop
    ord := case when spec.ec is null then null else gen_random_uuid() end;
    insert into clinic_reception.invoices(workspace_id, patient_id, order_id, kind, amount, description, invoice_no, created_at)
    overriding system value
    values (w, gen_random_uuid(), ord, 'service', 1000, 'vt-fee', -900000000 - (random() * 1000000)::int, '2026-12-05 10:00+02') returning id into inv;
    if ord is not null then
      insert into clinic_reception.order_quotes(order_id, workspace_id, contract_id, snapshot, authorization_ref, quoted_by) values (ord, w, spec.ec, '{}', 'vt', me);
    end if;
    insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot) values (w, inv, spec.ent, 1000, 'vt', '{}') returning id into cl;
    insert into cf_fx values (spec.k, cl);
  end loop;
  set local session_replication_role = origin;
end $fx$;
create temp table cf_old as select k, clinic_reception.claim_admin_fee(id) r from cf_fx;

-- >>> migration body (verbatim)
do $mig$
declare fn regprocedure := to_regprocedure('clinic_reception.claim_admin_fee(uuid)'); src text; n int;
  old_line constant text := '   order by k.start_date desc limit 1;';
  new_line constant text := '   order by coalesce(k.id = (select qe.external_contract_id from clinic_reception.claims qc join clinic_reception.invoices qi on qi.id = qc.invoice_id join clinic_reception.order_quotes qq on qq.order_id = qi.order_id join clinic_reception.entity_contracts qe on qe.id = qq.contract_id where qc.id = p_claim), false) desc, k.start_date desc limit 1;';
begin
  if fn is null then raise exception 'clinic_reception.claim_admin_fee is missing'; end if;
  select prosrc into src from pg_proc where oid = fn;
  if position(new_line in src) > 0 then raise notice 'claim_admin_fee already patched, nothing to do'; return; end if;
  n := (length(src) - length(replace(src, old_line, ''))) / length(old_line);
  if n <> 1 then raise exception 'anchor found % times in clinic_reception.claim_admin_fee (md5 %); refusing to patch', n, md5(src); end if;
  execute format('create or replace function clinic_reception.claim_admin_fee(p_claim uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as %L',
                 replace(src, old_line, new_line));
  raise notice 'claim_admin_fee patched: % -> %', md5(src), (select md5(prosrc) from pg_proc where oid = fn);
end $mig$;
revoke all on function clinic_reception.claim_admin_fee(uuid) from public, anon;
grant execute on function clinic_reception.claim_admin_fee(uuid) to authenticated;
-- <<< migration body

do $t$
declare sa_uid uuid; rec_admin uuid; rec_uid uuid; f record; got jsonb; n int; same boolean := true;
begin
  select a.user_id into sa_uid from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  if sa_uid is null then raise exception 'no super admin account to test with'; end if;
  for f in select x.k, x.id, o.r old_r from cf_fx x join cf_old o on o.k = x.k loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', sa_uid::text, true);
    got := clinic_reception.claim_admin_fee(f.id);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    if clinic_reception.claim_admin_fee(f.id) is distinct from got then same := false; end if;
    insert into cf_res values (case f.k when 'x_def' then 1 when 'x_cash' then 2 when 'x_none' then 3 else 4 end,
      f.k || ': ' || case f.k when 'x_def' then 'quoted on the deferred contract → 5 % (was 0 %)' when 'x_cash' then 'quoted on the cash contract → 0 %'
                              when 'x_none' then 'no quoted order → unchanged' else 'one-contract entity → unchanged 3 %' end,
      case f.k when 'x_def' then (f.old_r->>'percent')::numeric = 0 and (got->>'percent')::numeric = 5 and (got->>'amount')::numeric = 50
               when 'x_cash' then (got->>'percent')::numeric = 0 and got = f.old_r
               when 'x_none' then got = f.old_r and (got->>'percent')::numeric = 0
               else got = f.old_r and (got->>'percent')::numeric = 3 and (got->>'amount')::numeric = 30 end,
      'before ' || f.old_r::text || ' · after ' || got::text);
  end loop;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into n from cf_live l where clinic_reception.claim_admin_fee(l.id) is distinct from l.r;
  insert into cf_res values (5, 'every existing live claim: same result', n = 0, (select count(*) from cf_live) || ' claims, ' || n || ' changed');
  insert into cf_res values (6, 'super admin and plain reception get the same figures', same, case when same then 'same' else 'different' end);
end $t$;

-- >>> rollback body (verbatim)
do $rb$
declare fn regprocedure := to_regprocedure('clinic_reception.claim_admin_fee(uuid)'); src text; n int;
  old_line constant text := '   order by k.start_date desc limit 1;';
  new_line constant text := '   order by coalesce(k.id = (select qe.external_contract_id from clinic_reception.claims qc join clinic_reception.invoices qi on qi.id = qc.invoice_id join clinic_reception.order_quotes qq on qq.order_id = qi.order_id join clinic_reception.entity_contracts qe on qe.id = qq.contract_id where qc.id = p_claim), false) desc, k.start_date desc limit 1;';
begin
  if fn is null then raise exception 'clinic_reception.claim_admin_fee is missing'; end if;
  select prosrc into src from pg_proc where oid = fn;
  if position(new_line in src) = 0 then raise notice 'claim_admin_fee is not patched, nothing to do'; return; end if;
  n := (length(src) - length(replace(src, new_line, ''))) / length(new_line);
  if n <> 1 then raise exception 'patched line found % times; refusing', n; end if;
  execute format('create or replace function clinic_reception.claim_admin_fee(p_claim uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as %L',
                 replace(src, new_line, old_line));
end $rb$;
revoke all on function clinic_reception.claim_admin_fee(uuid) from public, anon;
grant execute on function clinic_reception.claim_admin_fee(uuid) to authenticated;
-- <<< rollback body

insert into cf_res select 7, 'rollback restores the function exactly (md5)',
  (select md5(prosrc) from pg_proc where oid = 'clinic_reception.claim_admin_fee(uuid)'::regprocedure) = b.h, 'md5 ' || b.h from cf_before b;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from cf_res order by n, step;
select bool_and(ok) all_ok from cf_res;
rollback;

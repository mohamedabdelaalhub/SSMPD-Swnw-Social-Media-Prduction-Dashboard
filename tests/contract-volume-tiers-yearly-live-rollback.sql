-- Live dry run of supabase/migrations/20261210010000_contract_volume_tiers_yearly.sql (yearly volume-discount tiers; owner 2026-12-09
-- «حدث التعاقادات علي الملف»). Self-contained: the migration body and the rollback body are copied VERBATIM below (the bridge sends
-- this file on stdin, \i does not work). Ends in ROLLBACK: nothing is kept.
-- Checks (PASS / FAIL per step):
--   1. period_basis column + check are in; every existing tier reads 'monthly'; 'weekly' is refused.
--   2. contracting_progressive_incentive is unchanged for every live entity (same figure on 25,000 / 80,000 before and after).
--   3. an entity with ONLY yearly tiers gets 0 from contracting_progressive_incentive (no fallback to the 5 % … presets) and from
--      the monthly settlement; a monthly tier added next to them is the only one counted.
--   4. an entity with no tier keeps the default monthly tiers in the settlement (50,000 → 4,125).
--   5. real roles: a super admin creates the settlement; a plain reception account (docs/LIVE-TESTS.md snippet) is refused.
--   6. the rollback body restores both functions (progressive: same md5; settlement: same text up to whitespace — the live body was
--      re-indented by 20261205230000's rename) and drops the column (after the test tiers are gone).
begin;
create temp table vt_res(n int, step text, ok boolean, detail text) on commit drop;
create temp table vt_before as select
  (select md5(prosrc) from pg_proc where oid = 'public.contracting_progressive_incentive(numeric,uuid,text)'::regprocedure) hp,
  (select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = 'public.contracting_create_settlement_before_money_scope(uuid,date)'::regprocedure) hs;
create temp table vt_prog as select e.id eid, public.contracting_progressive_incentive(25000, e.id, 'standard') a, public.contracting_progressive_incentive(80000, e.id, 'standard') b
  from public.contracting_entities e;

-- >>> migration body (verbatim)

alter table public.contracting_incentive_tiers add column if not exists period_basis text not null default 'monthly';
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'public.contracting_incentive_tiers'::regclass and conname = 'contracting_incentive_tiers_period_basis') then
    alter table public.contracting_incentive_tiers add constraint contracting_incentive_tiers_period_basis check (period_basis in ('monthly', 'yearly'));
  end if;
end $$;
comment on column public.contracting_incentive_tiers.period_basis is
  'monthly = partnership referral incentive (monthly settlement); yearly = insurer volume discount on the contract year (owner 2026-12-09)';

create or replace function public.contracting_progressive_incentive(p_amount numeric, p_entity_id uuid default null::uuid, p_preset_key text default 'standard'::text)
returns numeric language plpgsql stable set search_path to 'pg_catalog', 'public' as $function$
declare
  r record;
  v_amount numeric := greatest(coalesce(p_amount,0),0);
  v_total numeric := 0;
  v_slice numeric;
begin perform public.instinct_assert_not_ai();
  for r in
    select min_amount,max_amount,rate_percent
    from public.contracting_incentive_tiers
    where active=true and period_basis='monthly'
      and ((p_entity_id is not null and entity_id=p_entity_id)
        or (entity_id is null and preset_key=p_preset_key
            and not exists(select 1 from public.contracting_incentive_tiers z where z.entity_id=p_entity_id and z.active=true)))
    order by sort_order,min_amount
  loop
    if v_amount <= r.min_amount then continue; end if;
    v_slice := least(v_amount,coalesce(r.max_amount,v_amount)) - r.min_amount;
    if v_slice > 0 then v_total := v_total + (v_slice * r.rate_percent / 100); end if;
  end loop;
  return round(v_total,2);
end;
$function$;

create or replace function public.contracting_create_settlement_before_money_scope(p_entity uuid, p_month date default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_start date := date_trunc('month', coalesce(p_month, v_today))::date;
  v_end date := (date_trunc('month', coalesce(p_month, v_today)) + interval '1 month - 1 day')::date;
  v_status text;
  v_eligible numeric(14,2);
  v_referrals integer;
  v_completed integer;
  v_incentive numeric(14,2) := 0;
  v_tiers jsonb;
  t jsonb;
  v_min numeric; v_max numeric; v_top numeric;
  v_row public.contracting_settlements%rowtype;
begin
  if not ((public.is_controlled_finance() and public.finance_module_allowed('contracting_entities', 'create'))
          or (not public.is_controlled_finance()
              and (public.has_role('contract_manager') or public.has_role('general_manager') or public.has_role('super_admin')))) then
    raise exception 'ليس لديك صلاحية إنشاء تسوية';
  end if;
  if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity) then
    raise exception 'الجهة غير موجودة';
  end if;
  if v_start > v_today then
    raise exception 'لا يمكن إنشاء تسوية لشهر لم يبدأ بعد';
  end if;

  perform pg_advisory_xact_lock(hashtext('contracting_settlement:' || p_entity::text || ':' || v_start::text));
  select status into v_status from public.contracting_settlements
   where entity_id = p_entity and period_start = v_start and period_end = v_end for update;
  if v_status in ('approved', 'paid') then
    raise exception 'تسوية هذا الشهر معتمدة أو مدفوعة بالفعل ولا يمكن إعادة حسابها';
  end if;

  select coalesce(sum(greatest(coalesce(collected_amount, 0) - coalesce(refunded_amount, 0), 0)), 0)
    into v_eligible
    from public.contracting_partner_transactions
   where entity_id = p_entity and eligible is not false
     and transaction_date between v_start and v_end;

  select count(*), count(*) filter (where status in ('completed', 'collected'))
    into v_referrals, v_completed
    from public.contracting_referrals
   where entity_id = p_entity
     and (created_at at time zone 'Africa/Cairo')::date between v_start and v_end;

  select jsonb_agg(jsonb_build_object('min', min_amount, 'max', max_amount, 'rate', rate_percent) order by sort_order, min_amount)
    into v_tiers
    from public.contracting_incentive_tiers
   where entity_id = p_entity and active is not false and period_basis = 'monthly';
  if v_tiers is null and not exists (select 1 from public.contracting_incentive_tiers where entity_id = p_entity and active is not false) then
    v_tiers := '[{"min":0,"max":10000,"rate":5},{"min":10000,"max":25000,"rate":7.5},{"min":25000,"max":50000,"rate":10},{"min":50000,"max":null,"rate":12.5}]'::jsonb;
  end if;
  for t in select * from jsonb_array_elements(coalesce(v_tiers, '[]'::jsonb)) loop
    v_min := (t->>'min')::numeric;
    v_max := nullif(t->>'max', '')::numeric;
    if v_eligible > v_min then
      v_top := case when v_max is null then v_eligible else least(v_eligible, v_max) end;
      v_incentive := v_incentive + greatest(v_top - v_min, 0) * (t->>'rate')::numeric / 100;
    end if;
  end loop;
  v_incentive := round(v_incentive, 2);

  insert into public.contracting_settlements
    (entity_id, period_start, period_end, eligible_revenue, referral_count, completed_count, incentive_amount, status)
  values (p_entity, v_start, v_end, v_eligible, v_referrals, v_completed, v_incentive, 'under_review')
  on conflict (entity_id, period_start, period_end) do update
    set eligible_revenue = excluded.eligible_revenue,
        referral_count = excluded.referral_count,
        completed_count = excluded.completed_count,
        incentive_amount = excluded.incentive_amount
  returning * into v_row;

  insert into public.contracting_activity_log (entity_id, action_key, summary, metadata, created_by)
  values (p_entity, 'settlement_created',
          'تسوية شهر ' || to_char(v_start, 'YYYY-MM') || ': حافز ' || v_incentive::text || ' على تحصيل ' || v_eligible::text,
          jsonb_build_object('settlement_id', v_row.id, 'period_start', v_start, 'eligible', v_eligible,
                             'incentive', v_incentive, 'recalculated', v_status is not null),
          public.my_admin_id());

  return to_jsonb(v_row);
end $$;
revoke all on function public.contracting_create_settlement_before_money_scope(uuid, date) from public, anon, authenticated;

-- <<< migration body

do $t$
declare
  sa_admin uuid; sa_uid uuid; rec_admin uuid; rec_uid uuid; e_yearly uuid; e_none uuid; n int; x numeric; r jsonb; err text;
begin
  -- 1
  select count(*) into n from public.contracting_incentive_tiers where period_basis is distinct from 'monthly';
  insert into vt_res values (1, 'period_basis column + every existing tier monthly',
    exists (select 1 from pg_constraint where conrelid = 'public.contracting_incentive_tiers'::regclass and conname = 'contracting_incentive_tiers_period_basis') and n = 0, n || ' non-monthly');
  begin
    insert into public.contracting_incentive_tiers(entity_id, min_amount, rate_percent, period_basis) values (null, 0, 1, 'weekly');
    err := 'accepted';
  exception when check_violation then err := null; end;
  insert into vt_res values (2, '''weekly'' refused', err is null, coalesce(err, 'check_violation'));
  -- 2
  select count(*) into n from vt_prog p where public.contracting_progressive_incentive(25000, p.eid, 'standard') is distinct from p.a
                                           or public.contracting_progressive_incentive(80000, p.eid, 'standard') is distinct from p.b;
  insert into vt_res values (3, 'progressive incentive unchanged for every live entity', n = 0, (select count(*) from vt_prog) || ' entities, ' || n || ' changed');
  -- 3
  insert into public.contracting_entities(name, entity_type, category) values ('vt-test yearly ' || gen_random_uuid(), 'other', 'insurance') returning id into e_yearly;
  insert into public.contracting_entities(name, entity_type, category) values ('vt-test none ' || gen_random_uuid(), 'other', 'insurance') returning id into e_none;
  insert into public.contracting_incentive_tiers(entity_id, min_amount, max_amount, rate_percent, sort_order, period_basis)
  values (e_yearly, 0, 30000, 3, 1, 'yearly'), (e_yearly, 30000, null, 5, 2, 'yearly');
  x := public.contracting_progressive_incentive(80000, e_yearly, 'standard');
  insert into vt_res values (4, 'yearly-only entity: progressive = 0 (no preset fallback)', x = 0, x::text);
  insert into public.contracting_partner_transactions(entity_id, collected_amount, refunded_amount, eligible, transaction_date)
  values (e_yearly, 50000, 0, true, (now() at time zone 'Africa/Cairo')::date), (e_none, 50000, 0, true, (now() at time zone 'Africa/Cairo')::date);
  -- 5: real roles
  select a.id, a.user_id into sa_admin, sa_uid from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at, a.id limit 1;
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
  if sa_admin is null then raise exception 'no super admin account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin r := public.contracting_create_settlement(e_none, null); err := 'allowed';
  exception when others then err := null; end;
  insert into vt_res values (5, 'plain reception: monthly settlement refused', err is null, coalesce(err, 'refused'));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  r := public.contracting_create_settlement_before_money_scope(e_yearly, null);
  insert into vt_res values (6, 'super admin: settlement of a yearly-only entity = 0 on 50,000', (r->>'incentive_amount')::numeric = 0, coalesce(r->>'incentive_amount', '—'));
  r := public.contracting_create_settlement_before_money_scope(e_none, null);
  insert into vt_res values (7, 'super admin: entity without tiers keeps the default monthly tiers (50,000 → 4,125)', (r->>'incentive_amount')::numeric = 4125, coalesce(r->>'incentive_amount', '—'));
  insert into public.contracting_incentive_tiers(entity_id, min_amount, max_amount, rate_percent, sort_order, period_basis) values (e_yearly, 0, null, 1, 3, 'monthly');
  r := public.contracting_create_settlement_before_money_scope(e_yearly, null);
  x := public.contracting_progressive_incentive(50000, e_yearly, 'standard');
  insert into vt_res values (8, 'monthly tier next to yearly ones: only the monthly 1 % counts (500)', (r->>'incentive_amount')::numeric = 500 and x = 500, coalesce(r->>'incentive_amount', '—') || ' / ' || x);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
  delete from public.contracting_incentive_tiers where entity_id = e_yearly;
end $t$;

-- >>> rollback body (verbatim)
do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'contracting_incentive_tiers' and column_name = 'period_basis')
     and exists (select 1 from public.contracting_incentive_tiers where period_basis = 'yearly') then
    raise exception 'yearly volume tiers exist (%): remove them on the owner''s order before rolling back', (select count(*) from public.contracting_incentive_tiers where period_basis = 'yearly');
  end if;
end $$;

create or replace function public.contracting_progressive_incentive(p_amount numeric, p_entity_id uuid default null::uuid, p_preset_key text default 'standard'::text)
returns numeric language plpgsql stable set search_path to 'pg_catalog', 'public' as $function$
declare
  r record;
  v_amount numeric := greatest(coalesce(p_amount,0),0);
  v_total numeric := 0;
  v_slice numeric;
begin perform public.instinct_assert_not_ai();
  for r in
    select min_amount,max_amount,rate_percent
    from public.contracting_incentive_tiers
    where active=true
      and ((p_entity_id is not null and entity_id=p_entity_id)
        or (entity_id is null and preset_key=p_preset_key
            and not exists(select 1 from public.contracting_incentive_tiers z where z.entity_id=p_entity_id and z.active=true)))
    order by sort_order,min_amount
  loop
    if v_amount <= r.min_amount then continue; end if;
    v_slice := least(v_amount,coalesce(r.max_amount,v_amount)) - r.min_amount;
    if v_slice > 0 then v_total := v_total + (v_slice * r.rate_percent / 100); end if;
  end loop;
  return round(v_total,2);
end;
$function$;

create or replace function public.contracting_create_settlement_before_money_scope(p_entity uuid, p_month date default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_start date := date_trunc('month', coalesce(p_month, v_today))::date;
  v_end date := (date_trunc('month', coalesce(p_month, v_today)) + interval '1 month - 1 day')::date;
  v_status text;
  v_eligible numeric(14,2);
  v_referrals integer;
  v_completed integer;
  v_incentive numeric(14,2) := 0;
  v_tiers jsonb;
  t jsonb;
  v_min numeric; v_max numeric; v_top numeric;
  v_row public.contracting_settlements%rowtype;
begin
  if not ((public.is_controlled_finance() and public.finance_module_allowed('contracting_entities', 'create'))
          or (not public.is_controlled_finance()
              and (public.has_role('contract_manager') or public.has_role('general_manager') or public.has_role('super_admin')))) then
    raise exception 'ليس لديك صلاحية إنشاء تسوية';
  end if;
  if p_entity is null or not exists (select 1 from public.contracting_entities where id = p_entity) then
    raise exception 'الجهة غير موجودة';
  end if;
  if v_start > v_today then
    raise exception 'لا يمكن إنشاء تسوية لشهر لم يبدأ بعد';
  end if;

  perform pg_advisory_xact_lock(hashtext('contracting_settlement:' || p_entity::text || ':' || v_start::text));
  select status into v_status from public.contracting_settlements
   where entity_id = p_entity and period_start = v_start and period_end = v_end for update;
  if v_status in ('approved', 'paid') then
    raise exception 'تسوية هذا الشهر معتمدة أو مدفوعة بالفعل ولا يمكن إعادة حسابها';
  end if;

  select coalesce(sum(greatest(coalesce(collected_amount, 0) - coalesce(refunded_amount, 0), 0)), 0)
    into v_eligible
    from public.contracting_partner_transactions
   where entity_id = p_entity and eligible is not false
     and transaction_date between v_start and v_end;

  select count(*), count(*) filter (where status in ('completed', 'collected'))
    into v_referrals, v_completed
    from public.contracting_referrals
   where entity_id = p_entity
     and (created_at at time zone 'Africa/Cairo')::date between v_start and v_end;

  select jsonb_agg(jsonb_build_object('min', min_amount, 'max', max_amount, 'rate', rate_percent) order by sort_order, min_amount)
    into v_tiers
    from public.contracting_incentive_tiers
   where entity_id = p_entity and active is not false;
  if v_tiers is null then
    v_tiers := '[{"min":0,"max":10000,"rate":5},{"min":10000,"max":25000,"rate":7.5},{"min":25000,"max":50000,"rate":10},{"min":50000,"max":null,"rate":12.5}]'::jsonb;
  end if;
  for t in select * from jsonb_array_elements(v_tiers) loop
    v_min := (t->>'min')::numeric;
    v_max := nullif(t->>'max', '')::numeric;
    if v_eligible > v_min then
      v_top := case when v_max is null then v_eligible else least(v_eligible, v_max) end;
      v_incentive := v_incentive + greatest(v_top - v_min, 0) * (t->>'rate')::numeric / 100;
    end if;
  end loop;
  v_incentive := round(v_incentive, 2);

  insert into public.contracting_settlements
    (entity_id, period_start, period_end, eligible_revenue, referral_count, completed_count, incentive_amount, status)
  values (p_entity, v_start, v_end, v_eligible, v_referrals, v_completed, v_incentive, 'under_review')
  on conflict (entity_id, period_start, period_end) do update
    set eligible_revenue = excluded.eligible_revenue,
        referral_count = excluded.referral_count,
        completed_count = excluded.completed_count,
        incentive_amount = excluded.incentive_amount
  returning * into v_row;

  insert into public.contracting_activity_log (entity_id, action_key, summary, metadata, created_by)
  values (p_entity, 'settlement_created',
          'تسوية شهر ' || to_char(v_start, 'YYYY-MM') || ': حافز ' || v_incentive::text || ' على تحصيل ' || v_eligible::text,
          jsonb_build_object('settlement_id', v_row.id, 'period_start', v_start, 'eligible', v_eligible,
                             'incentive', v_incentive, 'recalculated', v_status is not null),
          public.my_admin_id());

  return to_jsonb(v_row);
end $$;
revoke all on function public.contracting_create_settlement_before_money_scope(uuid, date) from public, anon, authenticated;

alter table public.contracting_incentive_tiers drop constraint if exists contracting_incentive_tiers_period_basis;
alter table public.contracting_incentive_tiers drop column if exists period_basis;

-- <<< rollback body

insert into vt_res select 9, 'rollback restores both functions and drops the column',
  (select md5(prosrc) from pg_proc where oid = 'public.contracting_progressive_incentive(numeric,uuid,text)'::regprocedure) = b.hp
  and (select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = 'public.contracting_create_settlement_before_money_scope(uuid,date)'::regprocedure) = b.hs
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'contracting_incentive_tiers' and column_name = 'period_basis'),
  'progressive ' || ((select md5(prosrc) from pg_proc where oid = 'public.contracting_progressive_incentive(numeric,uuid,text)'::regprocedure) = b.hp)
  || ' · settlement ' || ((select md5(btrim(regexp_replace(prosrc, '\s+', ' ', 'g'))) from pg_proc where oid = 'public.contracting_create_settlement_before_money_scope(uuid,date)'::regprocedure) = b.hs)
  from vt_before b;
select n, step, case when ok then 'PASS' else 'FAIL' end result, detail from vt_res order by n;
select bool_and(ok) all_ok from vt_res;
rollback;

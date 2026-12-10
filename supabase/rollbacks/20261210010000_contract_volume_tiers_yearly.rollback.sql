-- Rollback of supabase/migrations/20261210010000_contract_volume_tiers_yearly.sql: the two functions go back to their live bodies of
-- 2026-12-09 (every active tier of an entity counts monthly again) and the period_basis column is dropped.
-- Refuses while a yearly tier exists (rule 11: nothing the owner asked for disappears silently) — the yearly tiers must be removed
-- or kept deliberately first (owner's order), then this rollback runs.
begin;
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

commit;

-- Rollback of 20261201030000_payer_price_rules: payer_price goes back to the 20261123070000 body (renamed back from
-- payer_price_before_rules) and clinic_reception_payer_options back to its 20261123070000 body.
begin;
do $$ begin
  if to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') is not null then
    drop function clinic_reception.payer_price(uuid, uuid, date);
    alter function clinic_reception.payer_price_before_rules(uuid, uuid, date) rename to payer_price;
  end if;
end $$;
revoke all on function clinic_reception.payer_price(uuid, uuid, date) from public, anon, authenticated;
create or replace function public.clinic_reception_payer_options(p_workspace uuid, p_service uuid default null, p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); contracts jsonb := '[]'::jsonb; unions jsonb := '[]'::jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  if to_regclass('public.contracting_entity_contracts') is not null and to_regclass('clinic_prices.lists') is not null then
    select coalesce(jsonb_agg(x order by x->>'entity_name'), '[]'::jsonb) into contracts from (
      select jsonb_build_object('contract_id', c.id, 'entity_name', e.name, 'category', e.category) ||
             coalesce(case when p_service is not null then clinic_reception.payer_price(c.id, p_service, d) end, '{}'::jsonb) x
        from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id
       where c.status = 'active' and e.category in ('insurance', 'unions', 'clubs')
         and (c.start_date is null or c.start_date <= d) and (c.end_date is null or c.end_date >= d)
         and exists (select 1 from clinic_prices.lists l where l.contract_id = c.id and l.status = 'active' and d between l.valid_from and l.valid_to
                       and to_jsonb(l)->>'deleted_at' is null)) q;
  end if;
  if to_regclass('public.contracting_entities') is not null then
    select coalesce(jsonb_agg(jsonb_build_object('name', e.name, 'category', e.category) order by e.name), '[]'::jsonb) into unions
      from public.contracting_entities e where e.category in ('unions', 'clubs');
  end if;
  return jsonb_build_object('day', d, 'contracts', contracts, 'unions', unions);
end $$;
revoke all on function public.clinic_reception_payer_options(uuid, uuid, date) from public, anon;
grant execute on function public.clinic_reception_payer_options(uuid, uuid, date) to authenticated;
commit;

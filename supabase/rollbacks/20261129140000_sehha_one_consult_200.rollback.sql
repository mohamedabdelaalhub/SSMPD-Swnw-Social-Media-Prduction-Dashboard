-- Rollback of 20261129140000_sehha_one_consult_200: SVC-0001371 / SVC-0001372 back to 300; the SVC-0001392 / SVC-0001373 items it
-- added are removed. Refuses if any of them was changed since (by hand or another migration). Audited ('owner_price_fix_rollback').
begin;
do $$
declare lid uuid; actor uuid; x record; it clinic_prices.items%rowtype;
begin
  select k.price_list_id into lid from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
   where e.name ~* 'صح[ةه]\s*وان' and k.status = 'active' and k.price_list_id is not null limit 1;
  if lid is null then raise exception 'صحة وان list not found'; end if;
  actor := coalesce(public.my_admin_id(), (select created_by from clinic_prices.lists where id = lid));
  for x in select * from (values ('SVC-0001371', 200::numeric, 300::numeric), ('SVC-0001372', 200, 300),
                                 ('SVC-0001392', 200, null), ('SVC-0001373', 50, null)) v(code, now_price, back) loop
    select i.* into it from clinic_prices.items i join public.pricing_services s on s.id = i.service_id where i.list_id = lid and s.canonical_code = x.code;
    if it.id is null then continue; end if;
    if it.fixed_price <> x.now_price then raise exception '% is % — expected %; changed since, roll back by hand', x.code, it.fixed_price, x.now_price; end if;
    if x.back is null then delete from clinic_prices.items where id = it.id; else update clinic_prices.items set fixed_price = x.back where id = it.id; end if;
    insert into clinic_prices.audit(actor_id, action, list_id, details) values (actor, 'owner_price_fix_rollback', lid,
      jsonb_build_object('migration', '20261129140000', 'code', x.code, 'item', to_jsonb(it), 'restored', x.back));
  end loop;
  update clinic_prices.lists set revision = revision + 1 where id = lid;
end $$;
commit;

-- صحة وان consultation prices from Mahmoud's (accountant) contract answer, relayed 2026-11-29: «استشاري 200، أستاذ 200، أخصائي 200،
-- طوارئ 200، أسنان 50». DRAFT — apply only after the owner's «انشر». Replaces the 300 set by 20261127170000 (both grades).
-- Live state read by main chat 7 on 2026-11-29 (one active contract; its linked list has exactly these consultation items):
--   SVC-0001371 كشف الأخصائي            300 → 200
--   SVC-0001372 كشف الاستشاري           300 → 200
--   SVC-0001392 كشف الطوارئ             (no item; catalog 500) → item 200
--   SVC-0001373 كشف الأسنان             (no item; catalog 350) → item 50
-- NOT touched, waiting for the owner: SVC-0001380 كشف استشاري الأمراض النفسية (300 by his order in 20261127190000); «أستاذ»
-- (no such service in the catalog); «إعادة كشف»; the other specialty consultations (no items today → «مش في العقد» as before).
-- Guarded: refuses unless the state is exactly as found; idempotent (a second run finds everything done and does nothing).
-- New items take the section of the SVC-0001371 item. Every step → clinic_prices.audit (action 'owner_price_fix'); list revision
-- bumped so open screens reload. Rollback: supabase/rollbacks/20261129140000_sehha_one_consult_200.rollback.sql
begin;
do $$
declare
  lid uuid; l clinic_prices.lists%rowtype; n int; actor uuid; sp clinic_prices.items%rowtype; x record; sid uuid; it clinic_prices.items%rowtype; done int := 0;
begin
  select count(distinct k.price_list_id) into n from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
   where e.name ~* 'صح[ةه]\s*وان' and k.status = 'active' and k.price_list_id is not null;
  if n <> 1 then raise exception 'expected exactly 1 active صحة وان contract list, found %', n; end if;
  select k.price_list_id into lid from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id
   where e.name ~* 'صح[ةه]\s*وان' and k.status = 'active' and k.price_list_id is not null limit 1;
  select * into l from clinic_prices.lists where id = lid and deleted_at is null for update;
  if l.status <> 'active' then raise exception 'صحة وان list is % — expected active; stop', l.status; end if;
  actor := coalesce(public.my_admin_id(), l.created_by);
  select i.* into sp from clinic_prices.items i join public.pricing_services s on s.id = i.service_id where i.list_id = lid and s.canonical_code = 'SVC-0001371';
  if sp.id is null then raise exception 'SVC-0001371 has no item in the صحة وان list; stop'; end if;

  for x in select * from (values ('SVC-0001371', 300::numeric, 200::numeric), ('SVC-0001372', 300, 200),
                                 ('SVC-0001392', null, 200), ('SVC-0001373', null, 50)) v(code, was, price) loop
    select id into sid from public.pricing_services where canonical_code = x.code and active;
    if sid is null then raise exception 'service % not found / inactive; stop', x.code; end if;
    select * into it from clinic_prices.items where list_id = lid and service_id = sid;
    if it.id is not null and it.fixed_price = x.price then continue; end if;                     -- already done
    if x.was is null then
      if it.id is not null then raise exception '% already has an item at % — expected none; stop', x.code, it.fixed_price; end if;
      insert into clinic_prices.items(list_id, service_id, fixed_price, section_id, notes)
        values (lid, sid, x.price, sp.section_id, 'محمود (الحسابات) 2026-11-29: كشوف صحة وان — استشاري/أخصائي/طوارئ 200، أسنان 50');
      insert into clinic_prices.audit(actor_id, action, list_id, details) values (actor, 'owner_price_fix', lid,
        jsonb_build_object('migration', '20261129140000', 'step', 'item_added', 'code', x.code, 'service_id', sid, 'price', x.price));
    else
      if it.id is null or it.fixed_price <> x.was then raise exception '% item is % — expected %; stop', x.code, it.fixed_price, x.was; end if;
      update clinic_prices.items set fixed_price = x.price where id = it.id;
      insert into clinic_prices.audit(actor_id, action, list_id, details) values (actor, 'owner_price_fix', lid,
        jsonb_build_object('migration', '20261129140000', 'step', 'price_changed', 'code', x.code, 'item', to_jsonb(it), 'new_price', x.price));
    end if;
    done := done + 1;
  end loop;
  if done > 0 then update clinic_prices.lists set revision = revision + 1 where id = lid; end if;
  raise notice 'sehha_one_consult_200: % change(s)', done;
end $$;
commit;

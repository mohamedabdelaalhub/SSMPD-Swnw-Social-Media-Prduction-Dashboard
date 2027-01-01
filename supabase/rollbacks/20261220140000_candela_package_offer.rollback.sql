-- Exact rollback of 20261220140000_candela_package_offer.sql: service_operation back to its saved body, «العروض» list / manage back to the
-- 20261220130000 functions (same names, the grants re-made in their saved order), the package-offer functions, trigger, tables and the
-- Candela offer row gone. Packages already sold at the offer price keep their contract price (a sold package is a snapshot).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.package_offer_saved') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
-- >>> rollback >>>
drop trigger trg_desk_package_offer_after_sale on clinic_reception.packages;
do $r$ begin execute (select def from clinic_reception.package_offer_saved where name = 'service_operation'); end $r$;

drop function public.clinic_reception_offers_manage(text, jsonb);
alter function clinic_reception.offers_manage_before_packages(text, jsonb) rename to clinic_reception_offers_manage;
alter function clinic_reception.clinic_reception_offers_manage(text, jsonb) set schema public;
drop function public.clinic_reception_offers_list(uuid);
alter function clinic_reception.offers_list_before_packages(uuid) rename to clinic_reception_offers_list;
alter function clinic_reception.clinic_reception_offers_list(uuid) set schema public;
-- grants exactly as saved (same entries, same order; the owner's own entry is implicit)
do $r$
declare f record; e record;
begin
  for f in select s.acl, x.oid from clinic_reception.package_offer_saved s
             join (values ('offers_list', 'public.clinic_reception_offers_list(uuid)'::regprocedure::oid),
                          ('offers_manage', 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure::oid)) x(name, oid) on x.name = s.name loop
    execute format('revoke all on function %s from public', f.oid::regprocedure);
    for e in select a.grantee::regrole::text as g from pg_proc p, aclexplode(p.proacl) a where p.oid = f.oid and a.grantee <> 0 and a.grantee <> p.proowner loop
      execute format('revoke all on function %s from %I', f.oid::regprocedure, e.g);
    end loop;
    if f.acl is not null then
      for e in select case when a.grantee = 0 then 'public' else quote_ident(a.grantee::regrole::text) end as g, u.ord
                 from unnest(f.acl::aclitem[]) with ordinality as u(item, ord), lateral aclexplode(array[u.item]) a, pg_proc p
                where p.oid = f.oid and a.grantee <> p.proowner order by u.ord loop
        execute format('grant execute on function %s to %s', f.oid::regprocedure, e.g);
      end loop;
    end if;
  end loop;
end $r$;

drop function public.clinic_reception_package_offers_for(uuid, uuid, uuid);
drop function clinic_reception.desk_package_offer_json(clinic_reception.desk_discount_campaigns, date);
drop function clinic_reception.desk_package_offer_after_sale();
drop function clinic_reception.desk_package_offer_price(uuid, uuid, jsonb);
drop function clinic_reception.desk_package_offer_check(text, uuid, uuid, date);
drop table clinic_reception.desk_offer_package_sales;
drop table clinic_reception.desk_offer_packages;
delete from clinic_reception.desk_discount_campaigns where discount_kind = 'package_price';
alter table clinic_reception.desk_discount_campaigns drop constraint desk_package_offer_complete;
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check check (discount_kind in ('new_year', 'offer'));
drop table clinic_reception.package_offer_saved;
-- <<< rollback <<<
commit;

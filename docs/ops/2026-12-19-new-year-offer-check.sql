-- 2026-12-19 READ-ONLY: what «عرض خصومات رأس السنة» (2026-12-19 → 2027-01-15; 25% ليزر/تجميل/أسنان/تقويم/زراعة, 50% the other
-- specialty clinics) would touch. No names / phones. Safe any time.
begin read only;
-- 1) live reception services by department: how many, price range, already priced by an offer?
select s.department, count(*) as services, min(s.price) as min_price, max(s.price) as max_price,
       count(*) filter (where s.pricing_evidence->>'source' = 'offer') as on_offer_now,
       count(*) filter (where coalesce(s.price, 0) <= 0) as price_zero
  from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
 where s.active and not coalesce(s.placeholder, false)
 group by s.department order by s.department;
-- 2) offer price lists that exist (any status) and whether they overlap the new dates
select l.name, l.status, l.valid_from, l.valid_to, (select count(*) from clinic_prices.items i where i.list_id = l.id) as items,
       daterange(l.valid_from, l.valid_to, '[]') && daterange(date '2026-12-19', date '2027-01-15', '[]') as overlaps_new_year
  from clinic_prices.lists l where l.list_kind = 'offer' and l.deleted_at is null order by l.valid_from desc limit 30;
-- 3) the active center list the offer would sit on top of
select l.name, l.status, l.valid_from, l.valid_to, l.mode, (select count(*) from clinic_prices.items i where i.list_id = l.id) as items
  from clinic_prices.lists l where l.list_kind = 'center' and l.status = 'active' and l.deleted_at is null;
rollback;

-- READ-ONLY. Services that are listed by code in the running offer new_year_2027_list but refused by its exclusion patterns.
-- Why: owner 2026-12-19 «والخلع الجراحي يدخل في العرض», while the offer copied the derm patterns, which include '%جراح%' (matched on the name).
-- desk_offer_service_out() answers null = in the offer, 'excluded:<pattern>' = refused at the desk. No patient data.
begin transaction read only;
select c.code as offer, c.ended_at is not null as ended, s.code, s.name, s.department, s.price,
       clinic_reception.desk_offer_service_out(c.code, s.id, null) as refused_because,
       clinic_reception.desk_offer_percent(c.code, s.id) as offer_percent
  from clinic_reception.desk_discount_campaigns c
  join clinic_reception.services s on s.code = any(c.scope_service_codes) and s.active
  join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
 where c.code = 'new_year_2027_list'
   and clinic_reception.desk_offer_service_out(c.code, s.id, null) is not null
 order by s.department, s.name;
select count(*) as listed_codes from clinic_reception.desk_discount_campaigns c, unnest(c.scope_service_codes) k where c.code = 'new_year_2027_list';
rollback;

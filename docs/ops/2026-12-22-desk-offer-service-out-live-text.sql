-- READ-ONLY. The live text of clinic_reception.desk_offer_service_out, before 20261222130000 is applied.
-- Expected md5(prosrc) = dcdc1f5e8397ed54b9360bea36262371 (the repo body of 20261220130000_desk_offers). No patient data.
begin transaction read only;
select md5(prosrc) as body_md5, md5(prosrc) = 'dcdc1f5e8397ed54b9360bea36262371' as same_as_repo, proacl::text as grants, prosrc
  from pg_proc where oid = to_regprocedure('clinic_reception.desk_offer_service_out(text,uuid,uuid)');
select split_part(version(), ' ', 2) as server_version, to_char(50.00, 'FM990.##') as percent_text;
rollback;

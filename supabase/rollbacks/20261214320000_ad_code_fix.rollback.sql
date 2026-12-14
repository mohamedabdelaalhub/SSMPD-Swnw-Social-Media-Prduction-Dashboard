-- Rollback of 20261214320000_ad_code_fix.sql: drops the function and the helpers. Bookings already corrected KEEP their source / code / attribution (ordinary values);
-- the two tables are kept as history (ad_code_changes) / dropped (ad_code_previews is only a short-lived token list).
begin;
drop function if exists public.clinic_reception_ad_code_fix(uuid, text, jsonb);
drop function if exists clinic_reception.ad_code_apply(uuid, uuid, text, text, text, boolean, boolean, boolean);
drop function if exists clinic_reception.ad_code_blocker(text, text, timestamptz, boolean);
drop table if exists clinic_reception.ad_code_previews;
commit;

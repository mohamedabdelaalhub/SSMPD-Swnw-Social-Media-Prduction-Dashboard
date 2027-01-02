-- The three booking switches for ONE named user (after 20270103400000, 20270103410000, 20270103420000 are applied and the page is released).
-- Needs the owner's words with the name. Put the account id below; names stay out of this file. Run only the part he asked for.
-- Going back is the last part, at once, and no booking is touched by any of it.
begin;
set local lock_timeout = '3s';
create temp table who on commit drop as select a.id from public.admins a where a.id = '00000000-0000-0000-0000-000000000000'::uuid /* ← account id */ and a.active;
do $$ begin if (select count(*) from who) <> 1 then raise exception 'لازم موظف واحد بس — راجع رقم الحساب'; end if; end $$;
-- 1. the five steps
update clinic_reception.booking_order_settings set is_on = true, only_users = array(select id from who), updated_at = now();
-- 2. the documents: 'warn' first (the arrival goes on and says what is missing), then 'refuse'
update clinic_reception.booking_document_settings set mode = 'warn', starts_on = (now() at time zone 'Africa/Cairo')::date, only_users = array(select id from who), updated_at = now();
-- 3. the wrong mixes: 'warn' first, then 'refuse'
update clinic_reception.booking_mix_settings set mode = 'warn', starts_on = (now() at time zone 'Africa/Cairo')::date, only_users = array(select id from who), updated_at = now();
commit;
-- off, each one alone:
-- update clinic_reception.booking_order_settings set is_on = false, only_users = '{}', updated_at = now();
-- update clinic_reception.booking_document_settings set mode = 'off', only_users = '{}', updated_at = now();
-- update clinic_reception.booking_mix_settings set mode = 'off', only_users = '{}', updated_at = now();

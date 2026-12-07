-- Rollback of 20261207710000_social_booking_link.sql (Messenger / Instagram link). The bookings themselves stay (they are normal
-- auto-book bookings); only the conversation links and the functions go.
begin;
drop function if exists public.clinic_reception_social_links(uuid, text, jsonb);
drop function if exists public.clinic_reception_social_booking_link(jsonb);
drop function if exists clinic_reception.social_link_view(clinic_reception.social_booking_links);
drop function if exists clinic_reception.social_book_now(uuid);
drop trigger if exists social_link_on_booking on clinic_reception.external_bookings;
drop function if exists clinic_reception.social_link_on_booking();
drop function if exists clinic_reception.social_link_booking(text, text);
drop function if exists clinic_reception.social_dina_guard(clinic_reception.social_booking_links, uuid);
drop function if exists clinic_reception.social_is_dina_doctor(uuid);
drop function if exists clinic_reception.social_is_dina_page(clinic_reception.social_booking_links);
drop table if exists clinic_reception.social_booking_links;
commit;

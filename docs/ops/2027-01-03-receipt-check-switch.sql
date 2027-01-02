-- «مراجعة إيصال الفيزا من الصورة» for ONE named cashier (after 20270103430000 is applied and the page is released). Needs the owner's words with the name.
begin;
set local lock_timeout = '3s';
update clinic_reception.receipt_check_settings set is_on = true, updated_at = now(),
  only_users = array(select a.id from public.admins a where a.id = '00000000-0000-0000-0000-000000000000'::uuid /* ← account id */ and a.active);
do $$ begin if (select cardinality(only_users) from clinic_reception.receipt_check_settings) <> 1 then raise exception 'لازم موظف واحد بس — راجع رقم الحساب'; end if; end $$;
commit;
-- off at once: update clinic_reception.receipt_check_settings set is_on = false, only_users = '{}', updated_at = now();

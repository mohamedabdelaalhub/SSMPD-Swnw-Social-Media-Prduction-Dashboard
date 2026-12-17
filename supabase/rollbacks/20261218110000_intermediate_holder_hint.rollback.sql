-- Exact rollback of 20261218110000_intermediate_holder_hint (one read-only function, nothing else).
begin;
drop function public.clinic_finance_intermediate_holder();
commit;

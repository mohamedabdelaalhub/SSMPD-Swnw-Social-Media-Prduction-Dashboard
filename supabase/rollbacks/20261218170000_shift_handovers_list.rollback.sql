-- Exact rollback of 20261218170000_shift_handovers_list (one read-only function, nothing else).
begin;
drop function public.clinic_reception_shift_handovers(uuid[]);
commit;

-- Rollback of 20261129210000_doctor_academic_grade: drops the grade table (the grades entered are lost — export them first;
-- the audit rows in clinic_reception.audit stay) and the three functions.
begin;
drop function if exists public.clinic_reception_set_doctor_grade(uuid, uuid, text);
drop function if exists public.clinic_reception_doctor_grades(uuid);
drop function if exists clinic_reception.can_set_doctor_grade(uuid);
drop table if exists clinic_reception.doctor_grades;
commit;

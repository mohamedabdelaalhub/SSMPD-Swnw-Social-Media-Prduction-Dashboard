-- The choices of the hospital's check that nobody has made yet, each as a setting of the hospital, OFF. Off = what the screens do today.
--   kitchen_allergy_doctor  an extra order of a patient with an allergy or a forbidden food waits for the doctor on duty, whatever the item (20270104435000)
--   op_both_reason          a surgeon or a doctor of anaesthesia in two operations at one hour: a written reason is asked for (20270104495000); off = it is said on the screen only
--   case_file.branches.receipt_second   a receipt is cancelled by another person, never by the one who recorded it (20270104500000)
--   case_file.branches.day_case_stay    a day case past its limit can be turned into a stay by patient accounts (20270104490000); off = it is marked only
--   lab_rad.settings.range_note_on         a value with no reference range for the patient's age and sex is approved only with a note (20270104430000); off = the screen says it
-- The first two are in «إعداد الخدمات» ← «المواعيد والحدود»; the other three are turned on by hand after the answer.
-- Rollback: supabase/rollbacks/20270104425000_hospital_check_choices.rollback.sql (last, after the files that read them)
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.setting_keys where key = 'kitchen_allergy_doctor') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
insert into hospital.setting_keys(key, service, label, kind, start, note, sort) values
  ('kitchen_allergy_doctor', 'kitchen', 'طلب إضافي لمريض لديه حساسية أو صنف ممنوع: ينتظر الطبيب المناوب', 'bool', 'false', 'وهي متوقفة تظهر الحساسية بالأحمر فقط', 9150),
  ('op_both_reason', 'operations', 'الجراح أو طبيب التخدير في عمليتين في الوقت نفسه: يلزم سبب مكتوب', 'bool', 'false', 'وهي متوقفة يظهر التعارض فقط', 8690);
alter table case_file.branches add column receipt_second boolean not null default false, add column day_case_stay boolean not null default false;
alter table lab_rad.settings add column range_note_on boolean not null default false;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;

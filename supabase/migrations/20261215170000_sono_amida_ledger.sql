-- تاب «ألاميدا» في لوحة مؤشرات الاستثمار: العقود والشركاء والتحويلات والاستلامات
-- (طلب محمد 2026-12-15، وافق على العينة والخانات الجديدة في القاعدة: «طبّقها»).
-- إضافة بس: عمود jsonb جديد في legacy_dashboard.amida_settings، ومفيش أي عمود أو بيانات بتتمسح أو تتغير.
--   ledger: العقد الحالي (رقمه وتاريخ بدايته)، تفاصيل رأس مال المالك، التحويلات، الاستلامات،
--           الشركاء اللي خرجوا، والتعاقدات القديمة المقفولة بكل تفاصيلها.
-- الأعمدة القديمة بتفضل متزامنة من الواجهة: principal = مجموع رأس مال المالك، annual_rate و exchange_rate = شروط العقد الحالي،
-- partners[].amount = مجموع رصيد الشريك (وتاب الزكاة بيقرا principal زي ما هو).
-- الصلاحيات زي ما هي (سياسة can_access_amida الموجودة على الجدول).
-- التراجع: supabase/rollbacks/20261215170000_sono_amida_ledger.rollback.sql
begin;
do $$ begin
 if to_regclass('legacy_dashboard.amida_settings') is null then
  raise exception 'شغّل الملف ده على قاعدة الداشبورد اللي فيها legacy_dashboard.amida_settings';
 end if;
end $$;

alter table legacy_dashboard.amida_settings
  add column if not exists ledger jsonb not null default '{}'::jsonb;

comment on column legacy_dashboard.amida_settings.ledger is
  'تاب ألاميدا: العقد الحالي وتفاصيل رأس المال والتحويلات والاستلامات والشركاء اللي خرجوا والتعاقدات القديمة (2026-12-15)';
commit;

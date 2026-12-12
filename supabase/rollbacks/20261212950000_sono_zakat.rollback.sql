-- تراجع 20261212950000_sono_zakat: بيشيل جدولين الزكاة (وبياناتهم). مايتشغّلش إلا بأمر المالك، لأن الدفعات المسجلة هتضيع.
-- لو عايز تحتفظ بالدفعات: صدّر legacy_dashboard.zakat_payments الأول.
begin;
drop table if exists legacy_dashboard.zakat_payments;
drop table if exists legacy_dashboard.zakat_settings;
commit;

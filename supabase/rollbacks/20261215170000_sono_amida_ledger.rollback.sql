-- تراجع 20261215170000_sono_amida_ledger: بيشيل عمود ledger من amida_settings (وبياناته).
-- مايتشغّلش إلا بأمر المالك، لأن التحويلات والاستلامات والتعاقدات القديمة المسجلة هتضيع.
-- لو عايز تحتفظ بيها: صدّر legacy_dashboard.amida_settings.ledger الأول.
begin;
alter table legacy_dashboard.amida_settings drop column if exists ledger;
commit;

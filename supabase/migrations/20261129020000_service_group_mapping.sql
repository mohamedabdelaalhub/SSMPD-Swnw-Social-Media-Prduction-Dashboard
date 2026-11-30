-- Map the live catalog categories to the contract-pricing groups (clinic_prices.service_group_categories), as proposed to
-- the owner on 2026-11-28 (category list from the live dry run of 20261127330000). PREPARED ONLY — apply after the owner's
-- «موافق على التوزيع» / «انشر».
--   المعمل      ← التحاليل، باقي التحاليل
--   الأشعة      ← الأشعة
--   الطوارئ     ← الطوارئ
--   الأسنان     ← الأسنان
--   الكشف       ← خدمات الكشف
--   العلاج الطبيعي ← العلاج الطبيعي
--   العيادات    ← الجلدية والتجميل، العظام، انف واذن وسمعيات، النفسية والتخاطب، النسا والتوليد، المخ والأعصاب، المسالك،
--                 الجراحة*، الكيماوي*، الخدمات المنزلية*   (* = waiting for the owner's answer; edit this list before applying)
-- Plus per-service overrides: an active service whose name starts with «كشف» / «إعادة كشف» but sits in a specialty category
-- goes to الكشف, so a contract's consultation rule covers every consultation (the dry run lists them by name for review).
-- Dental consultations (dental category or «أسنان» in the name) are NOT moved: they stay in الأسنان.
-- Category names are matched with أ/إ/آ→ا, ة→ه, ى→ي folded (the live catalog spells «الاشعة», «الاسنان»); every live spelling
-- of a category is mapped.
-- Safe on re-run: a category already mapped to the same group is skipped; one mapped to a DIFFERENT group stops the
-- migration (change it from the screen, not here). A category not in the live catalog is skipped with a NOTICE.
-- Mapping alone changes no price: only contracts that have rules use groups. Every row is written to clinic_prices.rule_audit
-- (action map_category / map_service, details.migration = '20261129020000').
-- Rollback: supabase/rollbacks/20261129020000_service_group_mapping.rollback.sql
begin;
do $$
declare
  m record; cat record; cur text; actor uuid; n_cat int := 0; n_svc int := 0; s record;
begin
  actor := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  if actor is null then raise exception 'no actor for the audit'; end if;
  for m in select * from (values
      ('التحاليل','lab'), ('باقي التحاليل','lab'), ('الأشعة','radiology'), ('الطوارئ','emergency'), ('الأسنان','dental'),
      ('خدمات الكشف','consult'), ('العلاج الطبيعي','physio'),
      ('الجلدية والتجميل','clinics'), ('العظام','clinics'), ('انف واذن وسمعيات','clinics'), ('النفسية والتخاطب','clinics'),
      ('النسا والتوليد','clinics'), ('المخ والأعصاب','clinics'), ('المسالك','clinics'),
      ('الجراحة','clinics'), ('الكيماوي','clinics'), ('الخدمات المنزلية','clinics')) v(category, group_code)
  loop
    -- catalog spellings vary (الأشعة / الاشعة): match with hamza, taa marbuta and alef maqsura folded, map every live spelling
    if not exists (select 1 from public.pricing_services p where translate(btrim(p.category), 'أإآةى', 'اااهي') = translate(m.category, 'أإآةى', 'اااهي')) then
      raise notice 'skip «%»: not in the catalog', m.category; continue;
    end if;
    for cat in select distinct p.category from public.pricing_services p
             where translate(btrim(p.category), 'أإآةى', 'اااهي') = translate(m.category, 'أإآةى', 'اااهي') loop
      select group_code into cur from clinic_prices.service_group_categories where category = cat.category;
      if cur = m.group_code then continue; end if;
      if cur is not null then raise exception '«%» is already mapped to % (this migration says %) — stop', cat.category, cur, m.group_code; end if;
      insert into clinic_prices.service_group_categories(category, group_code) values (cat.category, m.group_code);
      insert into clinic_prices.rule_audit(actor_id, action, contract_id, details)
        values (actor, 'map_category', null, jsonb_build_object('migration', '20261129020000', 'category', cat.category, 'group_code', m.group_code));
      n_cat := n_cat + 1;
    end loop;
  end loop;
  for s in select p.id, p.name, p.category from public.pricing_services p
           where p.active and p.name ~ '^\s*(كشف|إعادة كشف|اعادة كشف)'
             -- dental consultations stay in الأسنان (Mednet: كشف 300 but كشف الأسنان 30 → an own-list exception, not the consult rule)
             and translate(coalesce(p.category, ''), 'أإآ', 'ااا') !~ 'اسنان' and translate(p.name, 'أإآ', 'ااا') !~ 'اسنان'
             and coalesce((select group_code from clinic_prices.service_group_categories c where c.category = p.category), '') <> 'consult'
             and not exists (select 1 from clinic_prices.service_group_services o where o.service_id = p.id)
  loop
    insert into clinic_prices.service_group_services(service_id, group_code) values (s.id, 'consult');
    insert into clinic_prices.rule_audit(actor_id, action, contract_id, details)
      values (actor, 'map_service', null, jsonb_build_object('migration', '20261129020000', 'service_id', s.id, 'name', s.name, 'category', s.category, 'group_code', 'consult'));
    n_svc := n_svc + 1;
  end loop;
  raise notice 'service_group_mapping: % categories, % consultation overrides', n_cat, n_svc;
end $$;
commit;

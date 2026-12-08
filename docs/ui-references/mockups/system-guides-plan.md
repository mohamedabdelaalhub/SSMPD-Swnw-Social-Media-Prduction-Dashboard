# «دليل النظام» — تصور + اقتراح التنفيذ

المالك (2026-12-08): «اعمل شكل دليل النظام». التصور: `system-guides.html` (الحالات `?state=reception|admin|reader|reader-mobile|search|reads`)،
والصور `system-guides-<state>-{desktop,mobile}.png`. صور الصفحات الحقيقية من فرع `claude/guides-pdf` (`guides/*.pdf`) في
`system-guides-assets/` (أول صفحات «حجز موعد — كل الخيارات» 28 صفحة و«مساعد الاستقبال ✦» 14 صفحة). تصور بس — مفيش كود ولا قاعدة.

## الشاشة
- تاب جديد «دليل النظام» لكل الأدوار. الموظف بيشوف أدلة دوره بس؛ السوبر أدمن والمدير العام بيشوفوا الكل + فلتر بالدور + «مين قرا إيه».
- كارت الدليل: صورة أول صفحة، الاسم، سطر «بيشرح إيه»، «اتحدّث <تاريخ>»، عدد الصفحات، «جديد»، «قريته ✓ / لسه».
- القارئ جوه الداشبورد: صورة الصفحة، فهرس عناوين الصفحات (عمود على الكمبيوتر، نافذة من تحت على الموبايل)، السابقة/التالية + عدّاد،
  «تنزيل PDF»، ✕. في آخر صفحة «قريته ✓».
- البحث بالكتابة فوق: في أسماء الأدلة وعناوين الصفحات (بيتجاهل أ/إ/آ وة/ه وى/ي والتشكيل)، والنتيجة بتفتح الصفحة نفسها.

## الملفات تتخزن فين (اقتراحي)
- **bucket خاص `system-guides`** على سيرفر المركز (نفس storage اللي بيخدم `video-inputs`) — مش في الريبو:
  - `<guide_id>/v<version>/guide.pdf` (للتنزيل) + `<guide_id>/v<version>/p-<NN>.webp` (صورة لكل صفحة ~1200px عرض، ~60–120KB).
  - القراءة بـ signed URL قصير (10 دقايق) بعد ما الدالة تتأكد إن الدور مسموح له بالدليل ده.
  - الحجم: دليل 28 صفحة ≈ 3MB صور + PDF ≈ 1.5MB؛ 15 دليل ≈ 70MB. أقل بكتير من حدود الـbucket.
- ليه مش في الريبو: الأدلة بتتحدّث كتير، والـPDF والصور كبار ومش محتاجين يبقوا عامة على GitHub Pages، والصلاحية بالدور لازم تبقى على السيرفر.
- تحويل PDF → صور: سكريبت `scripts/guides/publish-guide.mjs` (pdftoppm/pdf.js) بيطلّع الصور + عناوين الصفحات (من فهرس الدليل) ويرفعهم ويحدّث الصف.

## القاعدة (migration واحدة)
- جدول `system_guides`: `id uuid pk`, `slug text unique`, `title text`, `summary text`, `roles text[]` (مفاتيح `admins.role`)،
  `pages int`, `page_titles jsonb` (مصفوفة نصوص بالترتيب)، `pdf_path text`, `pages_prefix text`, `version int default 1`,
  `updated_at timestamptz`, `is_active bool default true`, `created_by`.
- جدول `guide_reads`: `admin_id`, `guide_id`, `version int`, `read_at timestamptz`, pk `(admin_id, guide_id, version)`.
- RLS:
  - `system_guides` SELECT: `is_active and (my_role() = any(roles) or is_super() or my_role()='general_manager')`. مفيش كتابة من العميل.
  - `guide_reads` SELECT: صفوفي، أو الكل لـ super_admin / general_manager. مفيش INSERT/UPDATE مباشر.
- دوال SECURITY DEFINER:
  1. `mark_guide_read(p_guide uuid)` — بتتأكد إن الدليل مسموح لدوري، وبتسجّل `(my_admin_id(), guide, current version)`؛ idempotent.
  2. `guide_page_urls(p_guide uuid, p_from int, p_to int)` — صلاحية + signed URLs للصفحات المطلوبة (بالدفعات، مش 28 مرة).
  3. `guide_reads_matrix(p_role text, p_search text, p_limit int, p_offset int)` — لـ super/GM بس: الموظف × أدلة دوره، بالصفحات.
  4. (للنشر) `upsert_system_guide(...)` — super_admin بس، أو الكتابة من السكريبت بـ service role.
- الحجم التقريبي: جدولين، 4 دوال، ~8 policies، ~180–220 سطر + rollback + live-rollback test (بالأدوار الحقيقية: موظف استقبال يقرا دليله
  ويتمنع من دليل الحسابات، يسجّل «قريته»، السوبر أدمن يشوف المصفوفة، page_manager مايشوفش المصفوفة).

## الأدوار
`roles[]` بيستخدم نفس مفاتيح `admins.role` (`reception`, `customer_service`, `financial_manager`, `accountant`, `page_manager`,
`designer`, `approver`, `nursing`…). الدليل ممكن يبقى لأكتر من دور. super_admin وgeneral_manager بيشوفوا الكل دايماً.
عرض المجموعات في الفلتر (الاستقبال، الحسابات، الموارد البشرية، التمريض، السوشيال) ماب ثابت في الواجهة من الدور للمجموعة.

## «جديد» و«قريته»
- «جديد» = `updated_at >= now() - interval '7 days'`.
- «قريته ✓» = فيه صف في `guide_reads` بنفس `version` الحالية. لو الدليل اتحدّث (version زاد) بيرجع «لسه» + «جديد»، علشان الموظف يقرا التحديث.
- عدّاد على التاب = أدلة دوري اللي «لسه».

## الاختبارات (قاعدة 9 و10 و12)
- DOM/Playwright بالأدوار الحقيقية (reception، financial_manager، page_manager، super_admin) في وضع المساحة الـlive:
  الكروت حسب الدور، فتح الدليل، السابقة/التالية، الفهرس (عمود + نافذة الموبايل)، «تنزيل PDF»، «قريته ✓» → `mark_guide_read`،
  البحث بالكتابة بيودّي للصفحة، ✕ في القارئ والنافذة و«مين قرا إيه»، فلتر الدور والبحث في المصفوفة، والأزرار المرفوضة من السيرفر مخفية.
- live-rollback للـmigration (self-contained) + اختبار سريع إن الملف الحي فيه جسم الـmigration بالحرف.
- مقالة دليل جديدة `assets/help/articles/system-guides.json`.

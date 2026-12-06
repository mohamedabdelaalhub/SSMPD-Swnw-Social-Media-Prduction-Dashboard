# حجز موعد بخطوات — كل خانة في الشاشة الحالية راحت فين

التصور: `booking-wizard.html` (`?step=1..4` / `error` / `quick` / `drafts` / `later`). **اتعتمد واتنفّذ (المالك 2026-12-06 «تمام للكل — طبق بالترتيب»)**: `assets/js/reception/reception-booking-wizard.js` + `assets/css/reception-booking-wizard.css`، والمسودات `supabase/migrations/20261206230000_reception_booking_drafts.sql`.
الشاشة الحالية: `bookModal()` في `assets/js/reception/reception-workspace.js` (سطر 312–323) + الملفات اللي بتزوّد خانات عليها.
**مفيش خانة اتشالت ومفيش نداء سيرفر اتغيّر** (قاعدة 11): التسجيل لسه `clinic_reception_command` بنفس الـactions
(`book` / `walk_in` / `reschedule` / `patient_attach` / `order_add`) ونفس الـpayload. اللي بيتغيّر هو الترتيب على الشاشة بس.

## الخطوة 1 — المريض

| الخانة الحالية | فين في الكود دلوقتي |
|---|---|
| بحث المريض (اسم / ملف / تليفون) + «مطابق تماماً» | `reception-patient-search.js` (markup/bind) ← `reception-workspace.js:314,320` |
| «مرضى النهارده» | `todayPatients()` `reception-workspace.js:309` |
| قايمة المريض `patient_id` (combo) + «تغيير المريض» | `reception-workspace.js:312,319` / `collapse` سطر 320 |
| «إنشاء مريض من نموذج الأرشيف» (`booking-patient-new`) | `reception-workspace.js:315` |
| عرض «المريض عنده زيارة مفتوحة» (ضيف عليها / لأ، حجز جديد) | `openVisitOffer` `reception-workspace.js:64-71` |
| الصق رسالة فيزيتا (SMS) — بتملا المريض والدكتور والوقت | `reception-vezeeta-paste.js` (زرار فوق الخطوة 1) |
| مصدر الحجز `source` (15 زرار) إجباري | `sourceField()` `reception-workspace.js:286-288` |
| الدكتور صاحب المريض `patient_owner_provider_id` (لـ«مريض الدكتور نفسه») | نفس المكان سطر 288 |
| الدكتور المحوِّل `referrer_kind` / `referrer_provider_id` / `referrer_name` / `referrer_phone` / `referrer_specialty` / `referrer_clinic` (إجباري لـ«تحويل من دكتور») | `reception-referrer.js` + `bindSource` سطر 293-296 |
| مصدر المعلومة `source_evidence` | `reception-workspace.js:313` (كانت في «خيارات متقدمة») |
| الليد المرتبط `lead_id` | `reception-services.js:326` (كانت في «خيارات متقدمة») |

## الخطوة 2 — نوع الزيارة والدفع

| الخانة الحالية | فين في الكود دلوقتي |
|---|---|
| زيارة منزلية + مين هينفّذ `performer_mode` + الممرض/ة `nurse_admin_id` + وقت الطريق `travel_minutes` | `reception-booking-plus.js` |
| مين بيدفع `payer_kind`: كاش / تأمين-تعاقد / نقابات-نوادي | `reception-payer-kind.js` |
| تعاقد: `payer_contract_id`، `payer_coverage_percent`، `payer_card_no`، `payer_card_expiry`، `payer_auth_ref`، `payer_coupon_no` | `reception-payer-kind.js` |
| نقابة: `payer_union`، `payer_union_other` | `reception-payer-kind.js` |
| الباكج `package_id` + رقم زيارة الباكج `package_visit_no` (بقى الاختيار الرابع «باكج») | `reception-services.js:326` (كانت في «خيارات متقدمة») |
| الخصم `discount_kind` + `discount_percent`، `discount_reason`، `discount_staff_id`، `rbd_relation`، `discount_card_no`، `discount_card_expiry`، `discount_card_path`، `discount_org_name`، `discount_proof_text` | `reception-booking-discount.js` |
| مستندات المريض (بطاقة، كارنيه، موافقة) — اختياري | `reception-patient-documents.js` ← `reception-workspace.js:316` |

## الخطوة 3 — الدكتور والخدمة والميعاد

| الخانة الحالية | فين في الكود دلوقتي |
|---|---|
| القسم / التخصص | `deptField()` `reception-workspace.js:193` |
| الخدمة `service_id` (بحث بالكتابة) | `reception-workspace.js:312` + `service-select-search.js` |
| «الخدمة تتحدد عند الحضور» `service_later` | `reception-service-later.js` |
| العدد `quantity` + جلسة استكمال `continuation_of` | `reception-booking-plus.js` |
| خدمة خارجية `external_service` + المبلغ الإضافي `external_extra` | `reception-workspace.js:321` |
| «+ إضافة خدمة» (صفوف خدمات إضافية `data-rx-extra`) + «＋ خدمات متعددة» | `reception-workspace.js:319,334-347` + `multi-service-pick.js` |
| الطبيب `provider_id` + درجة الطبيب | `reception-workspace.js:312` + `SSMPDDoctorGrades.decorate` |
| حضور بدون ميعاد `walk_in` | `reception-workspace.js:318` |
| تاريخ الحجز `day` | `reception-workspace.js:312` |
| الوقت المتاح `starts_at` (أول ميعاد فاضي متختار لوحده) + «وقت تاني…» `custom_time` | `reception-workspace.js:312,323` |
| ميعاد بره المواعيد `manual_time` + `manual_reason_kind` + `manual_reason` | `reception-manual-time.js` |
| مدة الجلسة `duration_choice` / `duration_minutes` | `durationField()` `reception-workspace.js:275` |
| الجهاز المحجوز `device_id` | `reception-services.js:326` (كانت في «خيارات متقدمة») |
| «المحجوز X من Y» ليوم الدكتور (قراءة بس) | `reception-day-capacity.js` |

## الخطوة 4 — مراجعة وتأكيد

| الحاجة | فين في الكود دلوقتي |
|---|---|
| ملخص كل الخطوات + «تعديل» جنب كل جزء (بيرجّع للخطوة) | جديد على الشاشة — قراءة بس من نفس الخانات |
| الحساب: السعر / الجهة بتدفع / الخصم / المريض يدفع | نفس الحساب اللي `reception-payer-kind.js` و`reception-booking-discount.js` بيعرضوه دلوقتي |
| تنبيه نفس المريض في نفس اليوم (`same_day_ok`) | `SSMPDReceptionSamePatient.ask` في `command()` `reception-workspace.js:76` |
| «سجّل الحجز» → `book` / `walk_in` / `reschedule` + الإضافات + رفع المستندات | `reception-workspace.js:317` (نفس المنطق) |

## حاجات جديدة طلبها المالك (2026-12-06)

| الحاجة | التفاصيل |
|---|---|
| «السابق» | في كل خطوة بعد الأولى، جنب «التالي». كل اللي اتكتب بيفضل زي ما هو. ومعاه سهم الرجوع → في أقصى اليمين، و✕ للقفل. |
| «استكمل لاحقاً» | زرار هادي في كل خطوة. بيحفظ **مسودة حجز** (المريض + الخطوة اللي وصلها + اللي اتكتب) ويطلّع إشعار «اتحفظت مسودة الحجز». |
| «حجوزات مش مكتملة» | كارت على شاشة الاستقبال: لكل مسودة المريض، والخطوة N من 4، ومين بدأها، والوقت، و«كمّل» (بيفتح على نفس الخطوة) و✕ مسح. |
| قواعد المسودة | **مش بتحجز الميعاد** لحد «سجّل الحجز». ظاهرة لكل موظفي الاستقبال (علشان تسليم الوردية) ومكتوب مين بدأها. بتتمسح لوحدها بعد 24 ساعة (**معتمد من المالك 2026-12-06**). |
| حجز سريع | سطر واحد لمريض معروف جه من غير ميعاد: المريض، الدكتور والخدمة، الدفع، أول وقت فاضي → «احجز دلوقتي» (نفس `walk_in`، والمصدر «حضور مباشر»). |

التنفيذ: المسودة في `clinic_reception.booking_drafts` من خلال `public.clinic_reception_booking_draft(workspace, 'save' | 'list' | 'delete', payload)` بس (صلاحية «book»).

## تفاصيل التنفيذ (مراجعة 2026-12-06)

| الحاجة | اتعملت إزاي |
|---|---|
| «باكج» = الاختيار الرابع في «طريقة الدفع» | زرار بيفتح نفس خانتين `package_id` / `package_visit_no` (نفس القيم بتتبعت). قاعدة النهارده زي ما هي (`reception-payer-kind.js`): لما يتختار باكج، اختيارات الدفع بتتقفل ومش بتتبعت — الباكج هو طريقة الدفع. دوسة على كاش / تأمين / نقابة بتشيل الباكج وتختار في نفس الدوسة. أول زيارة مفتوحة في الباكج بتحدد الخدمة (`reception-services.js`، موجود قبل كده). **الطبيب مش بيتحدد من الباكج** (الباكج مفيهوش طبيب) — بيتختار لوحده بس لو الخدمة ليها دكتور واحد، زي قبل كده. |
| اليوم | 7 أزرار لأسبوع اليوم المختار (سبت…جمعة، رقم اليوم بالإنجليزي، النهارده متعلّم، الأيام اللي فاتت مقفولة) مربوطة بخانة `day` نفسها، و«تاريخ تاني…» بيفتح خانة التاريخ لأي يوم. تحتها شريط «يوم الدكتور: المحجوز X من Y» من نفس نص `reception-day-capacity.js`. |
| الوقت | لحد 24 زرار من الوقت المختار / الأقرب، و«كل المواعيد (N)» بيرجّع القايمة الكاملة بالبحث. الخانة اللي الحفظ بيقرا منها هي `starts_at` نفسها. |
| «مكان الخدمة» | كارتين «في المركز» / «زيارة منزلية» مربوطين بنفس `x_home` (نفس القيمة)، والسويتش القديم متخفي ورا الكروت؛ بيانات الزيارة المنزلية (`rxe-home` / `rbp-perf`) تحتهم. |
| الخصم | صف اختيارات «مفيش خصم» + اختيارات `discount_kind` الموجودة (فيزيتا شامل / كارت العيلة / خصم العاملين بالمركز / خصم خاص) مربوط بنفس سويتش `data-rbd-on` والراديو؛ باقي خانات الخصم زي ما هي تحت. «خصم نقابة» من التصور هو اختيار «نقابات / نوادي» في طريقة الدفع (مفيش `discount_kind` بالاسم ده). |
| مستندات المريض | نفس الـdetails، شكله صف «مستندات المريض — اختياري» + «اختار ملف». |
| الأطباء | كروت (الاسم + أي نص بعد « — » في الاختيار) لو 8 أو أقل؛ أكتر من كده بيفضل البحث بالكتابة (قاعدة 12). «أول ميعاد فاضي» لكل دكتور مش معروض (محتاج حساب جديد لكل دكتور). |
| ملاحظة دائمة | سطر «+ ملاحظة دائمة للمريض» بيفتح نفس الخانة `x_note` (مفتوحة لوحدها لو فيها كلام). |


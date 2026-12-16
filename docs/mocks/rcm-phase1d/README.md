# RCM phase 1c + 1d — real screenshots (phone 390 @2x) of the BUILT finance screen «موافقات التأمين والأعمار»

Rendered from the real code (`assets/js/finance/finance-approval-cases.js`) with fake data
(`tests/helpers/approval-finance-mock.cjs`) through `tests/approval-cases-finance-fixture.html?role=…&view=…&marks=1`.
layout-check PASS at 390 and 1440 for every view (windows checked on their own content, the page behind the dark backdrop excluded).

| file | role / view | markers |
|---|---|---|
| rcm1d-accountant-list / financial_manager-list | the list | 1 الأرقام فوق · 2 البحث بالكتابة · 3 الشرايح 0–7 / 8–12 / 13–15 / أكتر من 15 / اتقفلت · 4 العدّاد + 🔔 · 5 الدور + الاسم · 6 تأكيد الموافقة · 7 سجّل التحويل البنكي (المحاسب بس — المدير المالي اللي اعتمد الرد ما بيشوفوش) |
| rcm1d-financial_manager-mine | «مستنية اعتمادك» | الحالة اللي هو أكّدها مش فيها؛ بتظهر في «الكل» قراءة بس «محوّل للسوبر أدمن لأنك أنت اللي أكّدت» من غير «تفاصيل» |
| rcm1d-financial_manager-details / super_admin-details | تفاصيل طلب اعتماد تحويل | 1 بيانات الموافقة · 2 الحسبة خطوة بخطوة · 3 أثر القيد · 4 نصيب الدكتور · 5 اعتماد · 6 رفض · 7 ✕ |
| rcm1d-financial_manager-refund | تفاصيل طلب رد الفرق | تحويل بنكي بس + حساب المريض مقنّع |
| rcm1d-accountant-transfer | سجّل التحويل البنكي | 1 سطر «المستفيد لازم يكون متضاف في تطبيق البنك — المدير المالي بيضيفه أول مرة» · 2 الحساب المحفوظ (البنك + ****آخر 4 + الصلة) · 3 حساب جديد · 4 رقم العملية · 5 التاريخ · 6 🔒 · 7 سجّل · 8 ← رجوع |
| rcm1d-accountant-newacc | حساب بنكي جديد | 1 صاحب الحساب · 2 IBAN (بيتفحص) · 3 الصلة (إجباري، مش عائلية بس) · 4 🔒 مستني شخص تاني |
| rcm1d-accountant-accounts / financial_manager-accounts | حسابات المرضى البنكية | 1 بحث · 2 حساب مقنّع · 3 اعتماد الحساب (شخص تاني) · 4 «إظهار» (المدير المالي / السوبر أدمن بس — المحاسب ما بيشوفوش) |
| rcm1d-financial_manager-reveal | بعد «إظهار» بسبب | 1 «الإظهار ده اتسجّل باسمك» · 2 الرقم كامل |

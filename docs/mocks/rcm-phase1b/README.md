# RCM phase 1b — real screenshots (phone 390, deviceScaleFactor 2) of the BUILT reception screens

Rendered from the real code (`assets/js/reception/reception-approval-cases.js`, `reception-payer-kind.js` + CSS) with fake data through
`tests/approval-cases-fixture.html?state=<state>&marks=1`. Numbered orange markers = the items below. layout-check
(`docs/ui-references/tools/layout-check.cjs`) PASS for every state at 390 and 1440.

| file | state | markers |
|---|---|---|
| rcm1b-booking.png | booking form, «تأمين / تعاقد» + «الموافقة لسه ما وصلتش» | 1 طريقة الدفع · 2 الجهة · 3 الكارنيه · 4 الموافقة لسه ما وصلتش (رقم الموافقة / النسبة / الصورة مستخبيين) · 5 دفع مؤقت بسعر الكاش |
| rcm1b-normal / grey / red.png | دفع مؤقت، عدّاد يوم 9 (برتقالي) / 3 (رمادي) / 13 (أحمر) | 1 الحالة · 7 ملف + الخدمة + الجهة · 2 العدّاد · 3 الدفع المؤقت · 5 الزراير · 6 ✕ |
| rcm1b-notyet.png | قبل تنفيذ الخدمة | 2 «الخدمة لسه ماتنفّذتش — مفيش مهلة» |
| rcm1b-expired.png | بعد 15 يوم | 2 الشريط الأحمر بس — مفيش أي زرار غير ✕ |
| rcm1b-late.png | موافقة متأخرة — مرفوضة | رقم الموافقة المسجّل للمراجعة، قراءة بس |
| rcm1b-record.png | «سجّل وصول الموافقة» | 1 العدّاد · 2 رقم الموافقة · 3 بالمبلغ / بالنسبة · 4 المبلغ اللي الجهة وافقت عليه · 5 الصورة · 6 سجّل · 7 ← رجوع |
| rcm1b-recorder.png | اللي سجّل بيفتح | 8 «لازم شخص تاني يراجع الموافقة دي» — مفيش تأكيد ولا رفض |
| rcm1b-confirmer.png | المحاسب | 5 تأكيد / رفض الموافقة · 4 سجّل: استقبال — منى سالم |
| rcm1b-approved.png / refund.png | بعد الاعتماد / طلب رد الفرق | رد بتحويل بنكي بس، لحد الفرق المتاح |
| rcm1b-owes.png | الجهة وافقت على أقل | «المريض عليه زيادة 400 ج.م» — مفيش رد |
| rcm1b-cs.png | خدمة العملاء | الحالة والعدّاد بس، من غير مبالغ ولا زراير |

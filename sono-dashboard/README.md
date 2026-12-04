# لوحة مؤشرات الاستثمار (sono-dashboard) على سيرفر الداشبورد

الرابط: `https://dashboard.swnwclinics.com/sono-dashboard/` — نفس الـorigin ونفس القاعدة (`https://api.swnwclinics.com`) زي الداشبورد الرئيسي.

## اتعمل (نسخة 7da97aa) — الخطوات دي متطبّقة؛ لو اتعمل نسخ جديد من ريبو `mohamedabdelaalhub/sono-dashboard` (main، 7da97aa) هنا
1. انسخ كل الملفات كما هي في الفولدر ده (من غير `.git`، ومن غير `CNAME` لو موجود).
2. في `index.html` بتاع اللوحة: حمّل `ssmpd-session.js` في `<head>` **بعد** `config.js` وقبل أي سكريبت تاني:
   `<script src="ssmpd-session.js"></script>`
3. `createClient(url, key)` جوه اللوحة **من غير** `auth.storageKey` مخصص — الافتراضي `sb-api-auth-token` هو اللي الداشبورد الرئيسي بيكتبه.
4. شاشة الدخول بتاعة اللوحة متتعرضش: أي مكان كان بيعرضها (مفيش جلسة / `SIGNED_OUT`) ينادي `SSMPDSonoSession.goLogin()`،
   اللي بيحوّل لـ`/?next=/sono-dashboard/` (دخول الداشبورد بتحقق الأمان) والداشبورد بيرجّع هنا بعد الدخول (للسوبر أدمن والمدير العام).
5. لو اللوحة فيها `pages-redirect` أو تحويل لـ github.io — يتشال من النسخة دي (التحويل بيبقى في الريبو القديم بس).
6. المساعد الذكي (Edge Functions `dashboard-ai` و`operations-relay`) ممكن ما يكونش موجود على السيرفر: لازم الفشل يبان كرسالة جوه المساعد بس، والصفحة تكمل.

الاختبار: `node tests/sono-dashboard-session.cjs`.

## اللي اتعدّل في نسخة اللوحة هنا (عن ريبو sono-dashboard)
- `index.html`: تحميل `ssmpd-session.js` بعد `config.js`، زرار «→ الداشبورد» في الهيدر، رسالة «الدخول من الداشبورد» بدل فورم الدخول/الحساب الجديد (الفورم موجود بس مخفي بـCSS).
- `assets/js/auth.js` (`restore`/`afterAuth`): مفيش جلسة ← دخول الداشبورد؛ حساب مش مصرّح له ← الرسالة تظهر ومن غير `signOut` للجلسة المشتركة.
- اختبار المتصفح: `tests/sono-dashboard-ui.cjs` (صور في `docs/ui-references/screens/sono-dashboard/`).

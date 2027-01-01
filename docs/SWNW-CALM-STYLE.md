# ستايل سونو الهادي (Swnw Calm) — المرجع الوحيد للشكل

> المالك (2026-12-25): «ستايل واحد ثابت لكل شاشات الداشبورد، وهو ستايل سونو الهادي بطريقة كروت إشعارات الحجوزات. دي آخر مرة نشتغل في الشكل.»
> القرار بنصه: `docs/owner-decisions/01-look-and-use/2026-12-25-one-calm-style.md`. الستايل نفسه معتمد من 2026-12-06.

**على مين:** كل شاشة جديدة، وكل مسودة (draft) لسه ما نزلتش. **الشاشات الشغالة ما تتغيّرش دلوقتي**: ترتيبها بعد ما المالك
يختار نبدأ بإيه، وأي تغيير شكل يشوف صوره الأول. يعني ما تبدّلش شكل شاشة شغالة وانت بتعدّل فيها حاجة تانية.

لو أي ملف أو تصوّر أو كود قديم قال حاجة تانية عن الشكل، الملف ده هو اللي يمشي.

## 1. القواعد
1. الخلفية رمادي فاتح والكروت بيضا. **اللون كلمة أو أيقونة، مش مساحة.**
2. زرار أزرق مليان **واحد بالكتير** في الشاشة أو النافذة، ومش جوه القوايم. الخطوة الجاية كلمة غامقة وسهم `←`.
3. لون خفيف في الركن لكارت **واحد** بس، الأهم دلوقتي، وللإشعارات.
4. الحالة كلمة ملونة من غير خلفية: البرتقالي للمتأخر أو المحتاج انتباه، والتركواز لخلص، والأحمر للغلط أو الرفض.
5. ممنوع مربعات أو حدود أو خلفيات ملونة ورا الأرقام والحالات.
6. القايمة كارت واحد بخطوط خفيفة بين الصفوف، مش كارت لكل صف.
7. الأيقونة خطوط غامقة في دايرة بيضا.
8. المبالغ لونها غامق وجنبها «ج.م»، والمتأخر بس برتقالي.
9. رقم كبير واحد في الشاشة، والخطوات تحته في نفس الكارت.
10. سهم الرجوع `→` يمين في كل شاشة، والفلاتر كلها ورا زرار واحد.
11. رسالة الغلط كلام مفهوم وزرار يحل، مش نص تقني.
12. الخط BigVesta للعربي وHiragino للإنجليزي والأرقام، ومقاسات 12 و13 و14 و16 و20 و28 بس.
13. الستايل الزجاجي والهيدر الأزرق المتدرج مش لأي شاشة جديدة.
14. تغيير الشكل ما يشيلش أي زرار أو معلومة.

**ولسه ماشي من القواعد الثابتة:** ✕ أو رجوع في كل شاشة ونافذة · الأرقام إنجليزي 0-9 · بحث بالكتابة في القوايم الكبيرة ·
المبلغ من `window.SSMPDMoney.format` (`assets/js/money-format.js`) · ممنوع كروت جوه كروت وظل تقيل وتخبية حاجة مهمة ·
الشرح الطويل ورا لينك «إزاي؟».

## 2. القيم بالظبط

### الألوان
المتغيرات في `assets/css/swnw-calm.css`. استخدم المتغير، ما تكتبش الكود.

| الاستخدام | المتغير | القيمة |
|---|---|---|
| خلفية الشاشة | `--calm-canvas` | `#EEF0F3` |
| الكارت والنافذة | `--calm-surface` | `#FFFFFF` |
| خانة البحث والملاحظة الرمادي | `--calm-sunk` | `#F6F7F9` |
| الكلام الأساسي والمبالغ والخطوة الجاية | `--calm-ink` | `#16212E` |
| أيقونات الهيدر | `--calm-ink-2` | `#4A5261` |
| السطر التاني والكلام الهادي | **ناقص** (`--calm-mut` في قسم 5) | `#6B7480` |
| كلام زرار مقفول وخطوة لسه ما جتش | `--calm-ink-3` | `#8A919C` |
| عدّاد صفر وخط الإجمالي | `--calm-ink-4` | `#B8BDC6` |
| الخط بين الصفوف | `--calm-line` | `#E9ECF1` |
| الزرار الأساسي وحد الخانة وهي متفعّلة | `--calm-blue` (الماوس: `--calm-blue-hover`) | `#0F369D` (`#0B2A7D`) |
| متأخر / محتاج انتباه: كلمة أو مبلغ 16 فأكبر | `--calm-orange` | `#F15A22` |
| نفس المعنى في كلام 14 فأصغر (علشان يتقري) | `--calm-orange-ink` | `#B8410F` |
| خلص وتم | `--calm-green` ← `var(--c-positive)` | `#00B0BD` |
| غلط أو رفض | `--calm-red` | `#D0402A` |

- **التركواز ممنوع يتكتب صريح**: `var(--c-positive)` أو `--calm-green` بس، ومن غير درجة أغمق (قرار المالك 2026-11-30، والحارس `tests/positive-colour-guard.cjs`).
- المتغيرات اللي آخرها `-tint` و`-soft` و`--calm-violet` موجودة للشاشات الشغالة بس. ممنوعة في الشاشات الجديدة.
- لون الركن (20% ويختفي عند 70%): الأهم دلوقتي `#F9B79C`، إشعار عادي `#8B95A1`، خلص `--calm-green`، غلط `--calm-red`.

### المقاسات والمسافات

| الحاجة | القيمة |
|---|---|
| استدارة الكارت / الإشعار والكارت المهم والنافذة | `20px` (`--calm-r-card`) / `24px` |
| استدارة ملاحظة جوه الكارت / الزرار والخانة | `14px` (`--calm-r-inner`) / `12px` (`--calm-r-ctl`) |
| ظل الكارت (`--calm-shadow`) | `0 1px 2px rgba(22,33,46,.04), 0 12px 32px rgba(22,33,46,.06)` |
| ظل الكارت المهم | `0 1px 2px rgba(22,33,46,.05), 0 12px 30px rgba(22,33,46,.09)` |
| ظل الإشعار العايم | `0 1px 2px rgba(22,33,46,.06), 0 14px 34px rgba(22,33,46,.16)` |
| ظل النافذة / الغطا وراها | `0 18px 40px rgba(22,33,46,.16)` / `rgba(22,33,46,.32)` |
| عرض الشاشة / بين الكروت / الحواف | `1080px` بالكتير / `14px` / `16px` |
| جوه الكارت | `18px 20px`، وعلى الموبايل (≤600) `16px` من الجنب |
| صف القايمة | `12px 20px`، وخط `1px` فوقه |
| أقل ارتفاع لأي زرار / الزرار الأزرق في النافذة / الخانة | `44px` / `48px` / `46px` |
| دايرة الأيقونة | `48px` (الموبايل `42px`)، بيضا، ظل `0 2px 8px rgba(22,33,46,.12)` |
| الأيقونة | `20px`، خط `1.75`، أطراف مدوّرة، من غير تعبئة |
| عرض النافذة / أقصى طول | `520px` بالكتير / `92dvh` |

### الكلام
`font-family:var(--font)` (الخطوط المحلية بس). سطر `1.6`.

| المقاس | لإيه | الوزن |
|---|---|---|
| 28 | الرقم الكبير، واحد في الشاشة | 800 |
| 20 | اسم الشاشة، عدّاد الخطوات، مبلغ الكارت المهم، الإجمالي | 700 للاسم و800 للأرقام |
| 16 | عنوان الكارت والصف والنافذة، مبلغ الصف، الكتابة جوه الخانات | 700 (جوه الخانة 400) |
| 14 | الكلام العادي والزراير | 400، والزرار 700 |
| 13 | السطر التاني، كلمة الحالة في الصف، اسم الخطوة | 400، والحالة 700 |
| 12 | «ج.م»، والملاحظات الصغيرة | 400 |

### الحركة
من 120 لـ 240ms بمنحنى `--calm-ease`. سهم الخطوة الجاية بيتحرك `4px` شمال مع الماوس. مفيش صوت على الوقوف بالماوس،
و`prefers-reduced-motion` بيوقّف الحركة كلها.

## 3. اعمل / ما تعملش

| اعمل | ما تعملش |
|---|---|
| كلمة ملونة: «متأخرة» | شارة بخلفية أو نقطة أو حد ملون |
| أيقونة خطوط غامقة في دايرة بيضا | دايرة ملونة ورا الأيقونة، أو أيقونة مليانة لون |
| كارت مهم واحد عليه لون في الركن | كارتين ملونين، أو هيدر أزرق متدرج، أو زجاج |
| «جهّز المطالبة ←» كلمة غامقة وسهم | زرار أزرق في كل صف، أو زرار مليان غامق، أو زرار أزرق فاتح |
| كارت واحد وخط خفيف بين الصفوف | كارت لكل صف، أو كارت جوه كارت |
| رقم 28 واحد، والعدّادات تحته في نفس الكارت | 4 مربعات أرقام جنب بعض |
| زرار «فلترة» واحد يفتح نافذة | صف فلاتر وتواريخ فوق القايمة |
| «النت اتقطع. اللي كتبته لسه موجود.» + «جرّب تاني» | `Error 500` أو اسم جدول أو دالة |
| الحاجات القليلة الاستخدام في «المزيد» | شيل زرار أو معلومة علشان الشكل يبقى أهدى |

## 4. القطع

كل شاشة بتتبني من القطع دي بس. الجذر `class="calm calm-one"`: `calm` موجود في `swnw-calm.css`، و`calm-one` **لسه ناقص** (قسم 5).

| القطعة | الكلاس | في `swnw-calm.css`؟ |
|---|---|---|
| الكارت | `calm-card` | موجود |
| الزرار الأزرق / العادي / الهادي من غير خلفية | `calm-btn primary` / `outline` / `quiet` | موجود (ارتفاعه 40، و`calm-one` بيخليه 44) |
| خانة / بحث | `calm-input` / `calm-search` | موجود (`calm-one` بيظبط الارتفاع والاستدارة) |
| زرار أيقونة | `calm-icon-btn` | موجود (`calm-one` بيشيل الخلفية الرمادي) |
| الخطوة الجاية | `calm-go` | ناقص |
| رأس الشاشة | `calm-top` | ناقص |
| الرقم الكبير والخطوات | `calm-hero` و`calm-steps` | ناقص |
| الكارت المهم والإشعار | `calm-note` | ناقص (الإشعار الشغال هو `.atx` في `assets/js/app-toasts.js`) |
| دايرة الأيقونة البيضا | `calm-cir` | ناقص، وبديل `calm-halo` |
| كلمة الحالة | `calm-word` | ناقص، وبديل `calm-status` |
| القايمة والصف | `calm-lh` و`calm-row` | ناقص |
| مفيش بيانات | `calm-empty` | ناقص |
| النافذة | `calm-dlg` | ناقص |

**ممنوع في الشاشات الجديدة** وموجودين للشاشات الشغالة بس: `calm-status` (شارة بخلفية)، `calm-halo` (دايرة ملونة)،
`calm-btn soft` (أزرق فاتح)، `calm-btn dark` (مليان غامق).

### رأس الشاشة
الرجوع أول عنصر، يعني أقصى اليمين. الفترة كلمة، والباقي في «المزيد».
```html
<header class="calm-top">
  <button class="calm-icon-btn" aria-label="رجوع"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg></button>
  <h2>اسم الشاشة</h2>
  <button class="calm-btn quiet">ديسمبر</button>
  <button class="calm-icon-btn" aria-label="المزيد"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/></svg></button>
</header>
```

### الرقم الكبير والخطوات
رقم 28 واحد في الشاشة. الخطوة المختارة تحتها خط غامق، مش لون. الصفر رمادي (`zero`).
```html
<section class="calm-card calm-hero">
  <small>لينا عند الشركات</small>
  <b>9,700 <span class="calm-u">ج.م</span></b>
  <p>منهم <em>3,200 ج.م</em> متأخرين</p>
  <div class="calm-steps">
    <button aria-pressed="true"><b>2</b>تتجهّز</button>
    <button aria-pressed="false"><b>1</b>عند الشركة</button>
    <button aria-pressed="false" class="zero"><b>0</b>متأخرة</button>
  </div>
</section>
```

### الكارت المهم
للحاجة الأهم دلوقتي بس، وواحد في الشاشة. `wait` للمتأخر أو المحتاج انتباه، ومن غيرها الركن رمادي.
```html
<section class="calm-note wait">
  <span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/></svg></span>
  <h3>شركة تجريبية <em>متأخرة 41 يوم</em></h3>
  <div class="calm-amt late">3,200 <span class="calm-u">ج.م</span></div>
  <p>اتبعتت والشركة لسه ما دفعتش</p>
  <div class="calm-acts"><button class="calm-go">سجّل الفلوس</button></div>
</section>
```

### الإشعار
نفس الكارت ومعاه ✕. `ok` لخلص، `no` للغلط. في الداشبورد استخدم الإشعار الشغال من `assets/js/app-toasts.js`، ما تعملش واحد جديد.
العايم على الكمبيوتر عرضه لحد 420، وعلى الموبايل من تحت بهامش 12.
```html
<section class="calm-note" role="status">
  <span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="5" width="16" height="15" rx="3"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/></svg></span>
  <h3>حجز جديد من <em>جهة تجريبية</em></h3>
  <button class="calm-icon-btn" aria-label="قفل"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button>
  <p>مريض تجريبي · جلدية<br>النهارده 6:30 م · كشف</p>
  <div class="calm-acts"><button class="calm-go">فتح التفاصيل</button></div>
</section>
```
الإشعار اللي بيتحرك (رفع ملف): الركن رمادي وهو شغال، والكلمة بتقول وصل لفين، ولما يخلص يبقى `ok`، وعليه ✕ دايماً.

### القايمة
كارت واحد. مفيش زرار أزرق جواه: زرار الإضافة فوق في رأس الشاشة أو تحت القايمة. الصف: الاسم والحالة، المبلغ، السبب، الخطوة الجاية، التفاصيل.
```html
<section class="calm-card">
  <div class="calm-lh"><h3>وبعدها <span class="calm-u">2</span></h3><button class="calm-btn quiet">إزاي؟</button></div>
  <div class="calm-row">
    <h4>شركة تجريبية 1 <span class="calm-word wait">راجعة</span></h4>
    <div class="calm-amt">900 <span class="calm-u">ج.م</span></div>
    <p>السبب: جواب الموافقة ناقص</p>
    <div class="calm-acts"><button class="calm-go">صلّحها</button><button class="calm-btn quiet">التفاصيل</button></div>
  </div>
  <div class="calm-row">
    <h4>شركة تجريبية 2 <span class="calm-word wait">متأخرة 12 يوم</span></h4>
    <div class="calm-amt late">1,500 <span class="calm-u">ج.م</span></div>
    <p>اتبعتت والشركة لسه ما دفعتش</p>
    <div class="calm-acts"><button class="calm-go">سجّل الفلوس</button><button class="calm-btn quiet">التفاصيل</button></div>
  </div>
</section>
```
الجدول (ميزان مثلاً): جوه `calm-card`، نفس الخط الخفيف، العناوين 13 رمادي، والأرقام على الشمال، والإجمالي 700 فوقه خط `--calm-ink-4`.

### الحالة
```html
<span class="calm-word wait">متأخرة</span>
<span class="calm-word ok">اتدفعت</span>
<span class="calm-word no">مرفوضة</span>
<span class="calm-word">مستنية موافقة</span>
```

### الزراير
الأزرق للحفظ والتأكيد. لو الزرار مقفول، سطر جنبه يقول ليه.
```html
<button class="calm-btn primary">احفظ</button>
<button class="calm-btn outline">رجّعها</button>
<button class="calm-go">جهّز المطالبة</button>
<button class="calm-btn quiet">التفاصيل</button>
<button class="calm-btn primary" disabled>لسه ناقص</button>
```

### البحث والفلاتر
بحث واحد، وزرار «فلترة» واحد يفتح نافذة فيها كل الفلاتر («اعرض» و«امسح»).
```html
<label class="calm-search"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg><input placeholder="ابحث باسم الشركة" aria-label="بحث"></label>
<button class="calm-btn outline"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M7 12h10M10 17h4"/></svg>فلترة</button>
```

### مفيش بيانات
جملة واضحة، من غير صورة كبيرة.
```html
<div class="calm-card calm-empty">
  <span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 3h7l4 4v14H7zM14 3v4h4M10 12h5M10 16h5"/></svg></span>
  <b>مفيش حاجة مستنياك</b>كل المطالبات ماشية.
</div>
```

### حصل غلط
إيه اللي حصل، وإيه اللي اتحفظ، وزرار يحل. الكارت ده بياخد مكان الكارت المهم، علشان يفضل كارت ملون واحد في الشاشة. النص التقني يروح للـconsole.
```html
<section class="calm-note no" role="alert">
  <span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/></svg></span>
  <h3>ما قدرناش نفتح <em>المطالبات</em></h3>
  <p>النت اتقطع. اللي كتبته لسه موجود.</p>
  <div class="calm-acts"><button class="calm-go">جرّب تاني</button></div>
</section>
```

### النافذة
الرجوع يمين و✕ شمال، والزراير تحت خط خفيف. على الموبايل بتطلع من تحت وفيها مقبض. زرار أزرق واحد. افتحها بـ`showModal()`.
```html
<dialog class="calm-dlg" aria-labelledby="dlg-t">
  <div class="calm-dlg-h">
    <button class="calm-icon-btn" aria-label="رجوع"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg></button>
    <h3 id="dlg-t">عنوان النافذة</h3>
    <button class="calm-icon-btn" aria-label="قفل"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button>
  </div>
  <div class="calm-dlg-b">
    <p>سطر واحد يقول هيحصل إيه.</p>
    <label>المبلغ<input class="calm-input" inputmode="decimal" value="1,500"></label>
  </div>
  <div class="calm-dlg-f"><button class="calm-btn primary">احفظ</button><button class="calm-btn outline">إلغاء</button></div>
</dialog>
```

### الخطوات ورا بعض
- **تايم لاين الرحلة**: دواير 12px موصولة بخط 1px. اللي خلص غامق مليان، واللي دلوقتي دايرة بيضا بحد أزرق 3px واسمها 700، واللي جاي منقّط رمادي. الكلام 12.
- **شاشات ورا بعض**: شريط تقدّم مقسوم بعدد الخطوات، ورجوع يمين و✕ شمال. الانتقال «كمّل ←»، والأزرق للحفظ في آخر خطوة بس.

## 5. الناقص في `swnw-calm.css`

الملف ده توثيق بس وما غيّرش الـCSS. أول شاشة جديدة تضيف القواعد دي **مرة واحدة** في `swnw-calm.css`، واللي بعدها تستخدمها.
كلها تحت `.calm-one` علشان **ولا شاشة شغالة تتغيّر**، فما تعدّلش قواعد `calm-*` القديمة. الأسامي دي مقترحة هنا، والقيم من تبويب «الستايل».
```css
.calm-one{--calm-mut:#6B7480;font-family:var(--font);font-size:14px;line-height:1.6;display:grid;gap:14px;grid-template-columns:minmax(0,1fr);max-width:1080px;margin:auto;padding:14px 16px 90px}
.calm-one :is(h2,h3,h4,p){margin:0}
.calm-one svg{width:20px;height:20px;flex:none;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round}
.calm-one .calm-u{font-size:12px;font-weight:400;color:var(--calm-mut)}
/* controls */
.calm-one .calm-btn{height:auto;min-height:44px}
.calm-one .calm-btn.quiet{color:var(--calm-mut);padding:0 10px}
.calm-one .calm-btn[disabled]{color:var(--calm-ink-3)}
.calm-one .calm-icon-btn{width:44px;height:44px;background:none}
.calm-one :is(.calm-btn.quiet,.calm-icon-btn,.calm-go):hover{background:#F1F2F4}
.calm-one .calm-go{display:inline-flex;align-items:center;gap:8px;min-height:44px;padding:0 10px;margin-inline-start:-10px;border:0;border-radius:var(--calm-r-ctl);background:none;color:var(--calm-ink);font-size:14px;font-weight:700}
.calm-one .calm-go::after{content:"←";transition:transform .15s var(--calm-ease)}
.calm-one .calm-go:hover::after{transform:translateX(-4px)}
.calm-one .calm-input{height:46px;font-size:16px;width:100%}
.calm-one .calm-search{border-radius:var(--calm-r-ctl);padding:0 14px;color:var(--calm-mut)}
.calm-one .calm-search input{flex:1;min-width:0;border:0;outline:0;background:none;font-size:16px;color:var(--calm-ink)}
.calm-one :is(.calm-input:focus,.calm-search:focus-within){box-shadow:none}
/* head */
.calm-one .calm-top{display:flex;align-items:center;gap:6px}
.calm-one .calm-top h2{flex:1;font-size:20px;line-height:1.35}
/* one word, one amount */
.calm-one .calm-word{font-size:13px;font-weight:700;color:var(--calm-mut)}
.calm-one .calm-word.wait{color:var(--calm-orange-ink)}
.calm-one .calm-word.ok{color:var(--calm-green)}
.calm-one .calm-word.no{color:var(--calm-red)}
.calm-one .calm-amt{font-weight:700;white-space:nowrap}
.calm-one .calm-amt.late{color:var(--calm-orange)}
/* the big number + steps */
.calm-one .calm-hero{padding:18px 20px 0}
.calm-one .calm-hero>small{display:block;font-size:13px;color:var(--calm-mut)}
.calm-one .calm-hero>b{font-size:28px;font-weight:800;line-height:1.35}
.calm-one .calm-hero>p{font-size:13px;color:var(--calm-mut);padding-bottom:16px}
.calm-one .calm-hero em{font-style:normal;font-weight:700;color:var(--calm-orange-ink)}
.calm-one .calm-steps{display:flex;margin:0 -20px;padding:0 12px;border-top:1px solid var(--calm-line)}
.calm-one .calm-steps button{flex:1;padding:12px 6px 10px;border:0;border-bottom:2px solid transparent;background:none;text-align:start;font-size:13px;line-height:1.35;color:var(--calm-mut)}
.calm-one .calm-steps b{display:block;font-size:20px;font-weight:800;color:var(--calm-ink)}
.calm-one .calm-steps .zero b{color:var(--calm-ink-4)}
.calm-one .calm-steps [aria-pressed=true]{font-weight:700;color:var(--calm-ink);border-bottom-color:var(--calm-ink)}
/* the important card = the notification card */
.calm-one .calm-cir{width:48px;height:48px;border-radius:50%;display:grid;place-items:center;background:#fff;color:var(--calm-ink);box-shadow:0 2px 8px rgba(22,33,46,.12)}
.calm-one .calm-note{--tint:#8B95A1;--word:var(--calm-orange);position:relative;overflow:hidden;display:grid;grid-template-columns:48px minmax(0,1fr) auto;gap:2px 14px;padding:18px 18px 12px;border-radius:24px;background:var(--calm-surface);box-shadow:0 1px 2px rgba(22,33,46,.05),0 12px 30px rgba(22,33,46,.09)}
.calm-one .calm-note.wait{--tint:#F9B79C}
.calm-one .calm-note.ok{--tint:var(--calm-green);--word:var(--calm-green)}
.calm-one .calm-note.no{--tint:var(--calm-red);--word:var(--calm-red)}
.calm-one .calm-note::before{content:"";position:absolute;top:0;inset-inline-start:0;width:220px;height:170px;pointer-events:none;background:radial-gradient(circle at 100% 0,color-mix(in srgb,var(--tint) 20%,transparent),transparent 70%)}
.calm-one .calm-note>*{position:relative}
.calm-one .calm-note .calm-cir{grid-row:1/4}
.calm-one .calm-note h3{grid-column:2;font-size:16px;line-height:1.5;padding-top:2px}
.calm-one .calm-note em{font-style:normal;color:var(--word)}
.calm-one .calm-note .calm-amt{font-size:20px;font-weight:800}
.calm-one .calm-note .calm-icon-btn{margin:-8px 0 0 -8px}
.calm-one .calm-note>p{grid-column:2/4;color:var(--calm-mut)}
.calm-one .calm-note .calm-acts{grid-column:2/4;display:flex;gap:8px;margin-top:4px}
/* the list */
.calm-one .calm-lh{display:flex;align-items:center;gap:8px;padding:12px 20px 6px}
.calm-one .calm-lh h3{flex:1;font-size:16px}
.calm-one .calm-row{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:0 12px;align-items:baseline;padding:12px 20px 6px;border-top:1px solid var(--calm-line)}
.calm-one .calm-row h4{font-size:16px;line-height:1.5}
.calm-one .calm-row .calm-amt{font-size:16px}
.calm-one .calm-row>p{grid-column:1/-1;font-size:13px;color:var(--calm-mut)}
.calm-one .calm-row .calm-acts{grid-column:1/-1;display:flex;justify-content:space-between}
/* nothing here */
.calm-one .calm-empty{padding:30px 20px;text-align:center;color:var(--calm-mut)}
.calm-one .calm-empty .calm-cir{margin:0 auto 10px}
.calm-one .calm-empty b{display:block;font-size:16px;color:var(--calm-ink)}
/* the window */
.calm-one .calm-dlg{border:0;padding:0;width:min(520px,100%);max-height:92dvh;border-radius:24px;background:var(--calm-surface);color:var(--calm-ink);box-shadow:0 18px 40px rgba(22,33,46,.16)}
.calm-one .calm-dlg::backdrop{background:rgba(22,33,46,.32)}
.calm-one .calm-dlg-h{position:sticky;top:0;z-index:1;display:flex;align-items:center;gap:4px;padding:10px 10px 4px;background:var(--calm-surface)}
.calm-one .calm-dlg-h h3{flex:1;font-size:16px}
.calm-one .calm-dlg-b{display:grid;gap:16px;padding:4px 20px 18px}
.calm-one .calm-dlg-b label{display:grid;gap:4px;font-size:13px;color:var(--calm-mut)}
.calm-one .calm-dlg-f{position:sticky;bottom:0;display:flex;flex-wrap:wrap;gap:8px;padding:12px 20px 16px;border-top:1px solid var(--calm-line);background:var(--calm-surface)}
.calm-one .calm-dlg-f .primary{flex:1;min-height:48px}
@media(min-width:760px){
  .calm-one .calm-row{grid-template-columns:minmax(0,1fr) 130px 290px;align-items:center;padding:12px 20px}
  .calm-one .calm-row>p{grid-column:1;grid-row:2}
  .calm-one .calm-row .calm-amt{grid-column:2;grid-row:1/3}
  .calm-one .calm-row .calm-acts{grid-column:3;grid-row:1/3}
}
@media(max-width:600px){
  .calm-one .calm-note{grid-template-columns:42px minmax(0,1fr) auto;padding:14px 14px 8px}
  .calm-one .calm-note .calm-cir{width:42px;height:42px}
  .calm-one :is(.calm-row,.calm-lh){padding-inline:16px}
  .calm-one .calm-hero{padding:16px 16px 0}
  .calm-one .calm-steps{margin:0 -16px;padding:0 8px}
  .calm-one .calm-dlg{margin:auto 0 0;max-width:none;border-radius:24px 24px 0 0}
  .calm-one .calm-dlg-h{padding-top:18px}
  .calm-one .calm-dlg-h::before{content:"";position:absolute;top:8px;left:50%;width:36px;height:4px;margin-left:-18px;border-radius:9px;background:#DDE1E7}
}
```

## 6. قبل ما تقول الشاشة جاهزة
- [ ] الجذر `calm calm-one`، ومفيش كود لون صريح لحاجة ليها متغير.
- [ ] زرار أزرق مليان واحد بالكتير في الشاشة، وواحد في كل نافذة، ومفيش ولا واحد جوه قايمة.
- [ ] كارت واحد بس عليه لون في الركن (غير الإشعارات).
- [ ] رقم 28 واحد، والخطوات تحته في نفس الكارت.
- [ ] مفيش خلفية أو حد ملون ورا رقم أو حالة أو أيقونة.
- [ ] المبالغ غامقة وجنبها «ج.م»، والمتأخر بس برتقالي، والأرقام 0-9.
- [ ] القايمة كارت واحد بخطوط، ولو كبيرة فيها بحث بالكتابة.
- [ ] الرجوع `→` أقصى اليمين، وكل نافذة فيها ✕، والاتنين اتداسوا في الاختبار.
- [ ] الفلاتر كلها ورا زرار «فلترة» واحد.
- [ ] حالة «مفيش بيانات» وحالة «حصل غلط» موجودين، وكل غلط معاه زرار يحل.
- [ ] المقاسات 12 و13 و14 و16 و20 و28 بس، والخط من `--font`.
- [ ] مفيش زرار أو معلومة اختفت.
- [ ] الموبايل 390 و360 والكمبيوتر 1280: مفيش كلام مقصوص ولا سكرول بالعرض (`docs/ui-references/tools/layout-check.cjs`).
- [ ] الكيبورد: التركيز باين (`--calm-orange`)، والحركة بتقف مع `prefers-reduced-motion`.
- [ ] المالك شاف الصور قبل التنفيذ.

## 7. الكلام القديم اللي قرار 2026-12-25 بدّله

| القديم في الملف ده | دلوقتي |
|---|---|
| الحالة شارة بخلفية (`calm-status`) | كلمة ملونة من غير خلفية |
| سهم الرجوع في أقصى الشمال (2026-11-26) | يمين في كل شاشة (وكان اتغيّر فعلاً بقرار 2026-11-30 «الرجوع يمين») |
| أيقونة جوه دايرة فاتحة بلون المعنى (`calm-halo`)، أو دايرة مليانة | خطوط غامقة في دايرة بيضا |
| زرار «هادي» بالأزرق الفاتح (`calm-btn soft`) | اتلغى: «عادي» بحد خفيف، أو كلمة من غير خلفية |
| زرار غامق مليان للخطوة الجاية (`calm-btn dark`) | كلمة غامقة وسهم |
| التايم لاين: أزرق فاتح للي خلص، وهالة للي دلوقتي | غامق للي خلص، وحد أزرق من غير هالة للي دلوقتي |
| الإشعار المتحرك: أزرق وهو شغال | الركن رمادي، وتركواز لما يخلص |
| النافذة: أيقونة فوق | الرجوع والعنوان و✕ في سطر واحد |
| الستايل بيتطبق لما المالك يطلبه على شاشة | هو الأساس لكل شاشة جديدة |

الكلاسات القديمة فاضلة في الـCSS علشان الشاشات الشغالة. الصورة المرجعية: تبويب «الستايل» في عينة المالك
(https://claude.ai/artifact/VXkg7Ct22DBLj3ufPJf9fF، بيفتح عند المالك بس)، ولو اختلفت مع الملف ده، الملف هو اللي يمشي.
التصوّر الأول (2026-12-06) `docs/ui-references/mockups/swnw-calm-design-system.html` للتاريخ بس.

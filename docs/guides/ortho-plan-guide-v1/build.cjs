// «خطة التقويم بالأقساط» — the «دليل النظام» guide for the orthodontic installment plan (owner 2026-12-16, mig 20261216570000,
// help article assets/help/articles/ortho-installment-plan.json, screen code assets/js/reception/reception-ortho-plan.js +
// reception-services.js attachOrthodonticSchedule). As the code works today:
//   1. the contract: «الباكجز وأرصدة المرضى» ← «+ تعاقد على باكج» ← the ortho plan ← «احتساب المقدم والأقساط على عدد زيارات الباكج»,
//      the agreed price and visits, the deposit (25% pre-filled, the agreed one typed over it), «تكلفة التقويم من المعمل» (taken off
//      the doctor's share, never asked from the patient), «إنشاء جدول الدفعات» (the deposit line + one line a visit), and the total of
//      the lines must equal the agreed price («إجمالي الأقساط يجب أن يساوي سعر الباكج»);
//   2. the plan card («كشف الباكج»): the lab-cost line (how much the doctor's share has absorbed, what is left), the visits, the payments;
//   3. collecting per visit («تحصيل للباكج» — the oldest owed amount is settled first);
//   4. a plan visit executed with nothing prepaid: the warning + the required tick, the amount stays on the patient;
//   5. «التقويم خلص بدري» (manage permission: the confirming doctor + reason, the remaining visits merge into the next one) and, for a
//      patient who stops, the existing «طلب إيقاف وتسوية».
// Owner request (relayed by the main chat) «واعمل «إرجاع سعر باكدج» و «التقويم» في الأدلة برضو، مش بس في المساعد». A REAL phone screen with numbered
// call-outs on every page (owner rule 2026-12-09, docs/guides/README.md). Written by the guides thread and handed to the main chat for
// the pictures and the release. Test data only.
// Run from the repo root:
//   node docs/guides/ortho-plan-guide-v1/build.cjs        (SKIP_SHOTS=1 reuses .guide-out/ortho-plan-src/shots)
//   PLACEHOLDERS=1 … builds a DRAFT with a grey box naming the screen for every missing picture — never publish that one.
// → .guide-out/ortho-plan-src/guide.html + دليل-خطة-التقويم.pdf (git-ignored) + scripts/guides/ortho-plan.titles.json.
// Publish (main chat, service role). Roles: reception sells the plan and collects; the accountant / financial manager follow the plan's
// money and the doctor's share; GM / super admin manage the space («التقويم خلص بدري»). There is no dental-doctor role in
// assets/js/roles.js (only sono_doctor / doctor_assistant), so no doctor role here:
//   node scripts/publish-guide.mjs .guide-out/ortho-plan-src/دليل-خطة-التقويم.pdf --slug ortho-plan --title "خطة التقويم بالأقساط"
//   --summary "عقد التقويم بالمقدم والأقساط، تكلفة المعمل من نصيب الدكتور، جدول الدفعات، التحصيل مع كل زيارة، تنبيه الزيارة غير المدفوعة، والتقويم خلص بدري"
//   --roles reception,financial_manager,accountant,super_admin,general_manager --titles scripts/guides/ortho-plan.titles.json --sort 24 --publish
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const K = require('../_lib/guide-kit.cjs');
const D = path.join(K.ROOT, '.guide-out', 'ortho-plan-src'), SHOTS = path.join(D, 'shots');
if (!process.env.SKIP_SHOTS) {
  try { execFileSync(process.execPath, [path.join(__dirname, 'shots.cjs')], { stdio: 'inherit', cwd: K.ROOT }); }
  catch (e) { if (!process.env.PLACEHOLDERS) throw e; console.log('shots failed — building a draft with placeholders'); }
}
const k = n => `<span class="k">${n}</span>`, b = t => `<b>«${t}»</b>`;
const P = [];
// page(title, shot, what the picture must show (for whoever takes it), items, box, n)
const page = (title, shot, need, items, box, n) => P.push({ title, shot, need, items, box: box || {}, n });

// ── 1. where it is, and the idea
page('افتح «الباكجز وأرصدة المرضى»', 'home', '«خدمات العيادات الخارجية» على الموبايل وأقسامها، وكارت «الباكجز وأرصدة المرضى» (1).', [
  `من القائمة افتح ${b('خدمات العيادات الخارجية')}.`,
  `${k(1)} دوس ${b('الباكجز وأرصدة المرضى')}.`,
  'الفكرة كلها في سطرين:',
  'التقويم خدمة واحدة بسعرها الكامل، والمريض بيدفعها <b>مقدم + قسط مع كل زيارة</b>.',
  'الإيراد ونصيب الدكتور بيتسجلوا مع كل زيارة بتتنفذ، مش يوم العقد. وتمن جهاز التقويم من المعمل بيتخصم من نصيب الدكتور، مش من المريض.'],
  { tip: 'الدليل ده للاستقبال اللي بيعمل العقد ويحصّل، وللحسابات اللي بتتابع فلوس الخطة ونصيب الدكتور.' }, 1);
page('الباكجز — خطة كل مريض', 'pk-list', 'قسم «الباكجز وأرصدة المرضى»: زرار «+ تعاقد على باكج» (1)، كارت خطة «مريض تجربة 1» (2)، زرار «تحصيل 1,500» على الكارت (3).', [
  `${k(1)} ${b('+ تعاقد على باكج')}: عقد خطة تقويم جديدة.`,
  `${k(2)} كارت الخطة: اسم المريض، الزيارات اللي اتعملت من كام، ${b('التعاقد')} و${b('اتدفع')} و${b('مطلوب دلوقتي')}.`,
  `${k(3)} ${b('تحصيل …')}: بيظهر لما يكون على الخطة فلوس مطلوبة دلوقتي.`,
  `${b('⋯')} جنب الكارت فيها ${b('كشف الباكج')} وباقي أدوات الخطة.`]);

// ── 2. the contract
page('عقد الخطة — المريض والتقويم', 'sell-1', 'نافذة «تعاقد باكج»: «رقم الملف — المريض» (1)، «الباكج» = خطة تقويم تجربة (2)، خانة «احتساب المقدم والأقساط على عدد زيارات الباكج» متعلّمة (3)، «تاريخ المقدم المتفق عليه» (4).', [
  `دوس ${b('+ تعاقد على باكج')}.`,
  `${k(1)} ${b('رقم الملف — المريض')}.`,
  `${k(2)} ${b('الباكج')}: اختار خطة التقويم.`,
  `${k(3)} علّم ${b('احتساب المقدم والأقساط على عدد زيارات الباكج')}.`,
  `${k(4)} ${b('تاريخ المقدم المتفق عليه')}: اليوم اللي المريض هيدفع فيه المقدم.`],
  { tip: 'خانات التقويم بتشتغل بس لما الخطة المختارة متعرّفة كخطة تقويم. لو مش لاقي الخطة في القائمة، ارجع للي بيعرّف الباكجات.' }, 2);
page('السعر والمقدم وتكلفة المعمل', 'sell-2', 'نفس النافذة: «السعر المتفق عليه» = 12000 (1)، «عدد الزيارات» = 6 (2)، «المقدم (المقترح 25% — اكتب المتفق عليه)» = 3000 (3)، «تكلفة التقويم من المعمل» = 4000 (4).', [
  `${k(1)} ${b('السعر المتفق عليه')}: بيتملى من الخطة. اكتب السعر اللي اتفقت عليه مع المريض.`,
  `${k(2)} ${b('عدد الزيارات')}.`,
  `${k(3)} ${b('المقدم (المقترح 25% — اكتب المتفق عليه)')}: بيتملى لوحده 25% من السعر — 3,000 من 12,000. لو اتفقتوا على مقدم تاني اكتبه.`,
  `${k(4)} ${b('تكلفة التقويم من المعمل (بتتخصم من نصيب الدكتور)')}: تمن جهاز التقويم من المعمل. لو مفيش، سيبها فاضية.`],
  { warn: 'تكلفة المعمل مش بتتطلب من المريض ومش بتزوّد السعر — بتتخصم من نصيب الدكتور. ومينفعش تكون أكبر من سعر الخطة.' });
page('«إنشاء جدول الدفعات»', 'sell-3', 'نفس النافذة: «الاستحقاق» = عند الزيارة (1)، سطر «المقدم …، والقسط حسب 6 زيارة حوالي …» (2)، زرار «إنشاء جدول الدفعات» (3).', [
  `${k(1)} ${b('الاستحقاق')}: ${b('عند الزيارة')} — القسط بيتطلب مع كل زيارة. أو ${b('بتواريخ ثابتة')}.`,
  `${k(2)} السطر ده بيوريك المقدم والقسط التقريبي قبل ما تعمل الجدول.`,
  `${k(3)} دوس ${b('إنشاء جدول الدفعات')}.`,
  `لو فيه جدول قبل كده هيسألك ${b('استبدال جدول الدفعات الحالي؟')} — وافق.`]);
page('جدول الدفعات — المقدم والأقساط', 'sell-4', 'نفس النافذة عند «البنود»: مبلغ أول سطر = 3000 (1)، مبلغ تاني سطر = 1500 (2)، مبلغ تالت سطر = 1500 (3).', [
  `${k(1)} أول سطر هو <b>المقدم</b>، بتاريخ المقدم.`,
  `${k(2)} ${k(3)} بعده سطر لكل زيارة: الباقي بعد المقدم متقسّم على الزيارات — هنا 9,000 ÷ 6 = 1,500.`,
  `كل سطر فيه ${b('تاريخ القسط')} و${b('المبلغ')}.`],
  { tip: `تقدر تعدّل مبلغ أو تاريخ أي سطر، تمسح سطر بـ${b('إزالة')}، أو تزوّد سطر بـ${b('إضافة بند')}.` });
page('المجموع لازم يساوي السعر — وبعدين «حفظ»', 'sell-5', 'نفس النافذة تحت: مبلغ آخر قسط = 1500 (1)، زرار «حفظ» (2).', [
  `${k(1)} آخر قسط.`,
  `${k(2)} ${b('حفظ')}.`,
  'المقدم + كل الأقساط = السعر المتفق عليه بالظبط: 3,000 + 6 × 1,500 = 12,000.'],
  { warn: `لو المجموع مش مساوي للسعر، السيستم بيرفض الحفظ: ${b('إجمالي الأقساط يجب أن يساوي سعر الباكج')}. لو عدّلت سطر، عدّل سطر تاني بنفس الفرق.`,
    ok: 'بعد الحفظ الخطة بتبقى شغالة. الإيراد ونصيب الدكتور مش بيتسجلوا يوم العقد — بيتسجلوا مع كل زيارة بتتنفذ.' });

// ── 3. the plan card
page('كارت الخطة وتكلفة المعمل', 'plan-card', 'نافذة «كشف الباكج» لخطة «مريض تجربة 1»: سطر «تكلفة التقويم (المعمل) 4,000 · اتخصمت من نصيب الدكتور 2,000 · باقي 2,000…» (1)، «قيمة التعاقد / اتدفع / مطلوب دلوقتي» (2)، الزيارة «الجاية» (3).', [
  `من كارت الخطة دوس ${b('⋯')} ← ${b('كشف الباكج')}.`,
  `${k(1)} ${b('تكلفة التقويم (المعمل)')}: قد إيه اتخصم منها من نصيب الدكتور لحد دلوقتي، والباقي اللي هيتخصم من الزيارات الجاية.`,
  `${k(2)} ${b('قيمة التعاقد')} و${b('اتدفع')} و${b('مطلوب دلوقتي')}.`,
  `${k(3)} الزيارات: ✓ للي اتنفذت، و${b('الجاية')}، و${b('لسه')}.`],
  { tip: 'تكلفة المعمل بتتخصم من نصيب الدكتور من أول زيارة. لو أكبر من قيمة الزيارة، الباقي بيتخصم من الزيارات اللي بعدها لحد ما تخلص. في المثال: الزيارة بـ2,000، فأول زيارة خدت 2,000 من الـ4,000 وفاضل 2,000.' }, 3);
page('الدفعات على الكارت', 'plan-pay', 'نفس النافذة تحت عند «الدفعات»: سطر «مقدم» عليه «اتدفع» (1)، سطر «زيارة 2» وجنبه «تحصيل» (2)، زرار «تحصيل للباكج» (3).', [
  `${k(1)} ${b('مقدم')}: ${b('اتدفع')}.`,
  `${k(2)} قسط زيارة اتعملها فاتورة ولسه متدفعتش — جنبه ${b('تحصيل')}.`,
  `باقي الأقساط ${b('جاي')}: بتتطلب لما المريض يحضر زيارتها.`,
  `${k(3)} ${b('تحصيل للباكج')}: تحصّل أي مبلغ على الخطة.`]);

// ── 4. collecting per visit
page('تحصيل القسط مع كل زيارة', 'collect', 'نافذة «تسجيل تحصيل» لخطة «مريض تجربة 1»: «المتبقي من الخطة 7,500 · المتأخر حسب الجدول 1,500» (1)، «المبلغ بالجنيه» = 1500 (2)، «طريقة السداد» (3)، «وردية الكاش أو الفيزا» (4)، «حفظ» (5).', [
  `من كارت الخطة دوس ${b('تحصيل …')} أو ${b('تحصيل للباكج')}.`,
  `${k(1)} ${b('المتبقي من الخطة')} و${b('المتأخر حسب الجدول')}.`,
  `${k(2)} ${b('المبلغ بالجنيه')}: بيتملى بالمطلوب دلوقتي. تقدر تغيّره.`,
  `${k(3)} ${b('طريقة السداد')}. ${k(4)} ${b('وردية الكاش أو الفيزا')}: ورديتك المفتوحة.`,
  `${k(5)} ${b('حفظ')}.`],
  { ok: 'الدفعة بتسدد أقدم مبلغ متأخر على المريض الأول، والكارت بيبين المتبقي بعدها.' }, 4);

// ── 5. a visit with nothing prepaid
page('زيارة من الخطة — «تنفيذ»', 'visit-open', 'نافذة «تفاصيل الزيارة» لـ«مريض تجربة 2»: سطر خدمة التقويم «مستنية تنفيذ» (1)، زرار «تنفيذ» (2).', [
  `في ${b('الزيارات والخدمات')} دوس ${b('افتح الزيارة')} جنب المريض.`,
  `${k(1)} خدمة التقويم بتاعة الزيارة دي: ${b('مستنية تنفيذ')}.`,
  `${k(2)} ${b('تنفيذ')} بعد ما الدكتور يخلص.`],
  { tip: 'الأحسن تحصّل قسط الزيارة الأول (الصفحة اللي فاتت)، وبعدين تنفّذ.' }, 5);
page('الزيارة مش مدفوعة — التنبيه', 'unpaid', 'نافذة «تنفيذ تقويم أسنان ثابت…»: صندوق «⚠ الزيارة دي مش مدفوعة بالكامل» (1)، خانة «فهّمت المريض إن الباقي هيتسجل عليه» متعلّمة (2)، «حفظ» (3).', [
  `لو المدفوع المتاح في الخطة أقل من قيمة الزيارة، هيظهر ${k(1)} ${b('⚠ الزيارة دي مش مدفوعة بالكامل')}: قيمة الزيارة، والمدفوع المتاح، والمبلغ اللي هيتسجل على المريض.`,
  `${k(2)} فهّم المريض وعلّم ${b('فهّمت المريض إن الباقي هيتسجل عليه')} — من غيرها مش هتقدر تكمّل.`,
  `${k(3)} ${b('حفظ')}: الزيارة بتتنفذ عادي.`],
  { ok: 'المبلغ بيفضل على المريض، وبيتخصم من أول دفعة جاية.' });

// ── 6. finishing early / stopping
page('«التقويم خلص بدري» و«طلب إيقاف وتسوية»', 'plan-tools', 'نافذة «كشف الباكج» بحساب مسؤول المساحة: زرار «التقويم خلص بدري» (1)، زرار «طلب إيقاف وتسوية» (2).', [
  `من ${b('كشف الباكج')}:`,
  `${k(1)} ${b('التقويم خلص بدري')}: الدكتور قال إن التقويم خلص قبل الزيارات المتفق عليها.`,
  `${k(2)} ${b('طلب إيقاف وتسوية')}: المريض وقّف العلاج. الفلوس اللي اتدفعت ومتصرفتش بترجع للمريض أو تفضل رصيد له.`],
  { warn: `${b('التقويم خلص بدري')} بيظهر بس للي عنده صلاحية إدارة المساحة، ولو فاضل زيارتين أو أكتر في الخطة.` }, 6);
page('التقويم خلص بدري — الدكتور والسبب', 'finish', 'نافذة «التقويم خلص بدري»: الشرح «الزيارات المتبقية (5) هتتجمع في زيارة 2…» (1)، «الدكتور اللي أكّد إن التقويم خلص» (2)، «السبب» (3)، «حفظ» (4).', [
  `${k(1)} الزيارات اللي فاضلة بتتجمع في الزيارة الجاية بنفس قيمتها — السعر مش بيتغيّر.`,
  `${k(2)} ${b('الدكتور اللي أكّد إن التقويم خلص')}.`,
  `${k(3)} ${b('السبب')}: 5 حروف على الأقل.`,
  `${k(4)} ${b('حفظ')}.`],
  { ok: 'لما الزيارة المجمّعة تتنفذ، الباقي كله بيتسجل إيراد ونصيب للدكتور.',
    warn: 'لو المريض مدفعش الباقي: يا يتحصّل، يا يتشال بإشعار دائن بموافقة الإدارة (مراجعة شخصين).' });

// ── pictures: missing ones are an error unless this is a placeholder draft
const missing = P.filter(p => !fs.existsSync(path.join(SHOTS, p.shot + '.png')));
if (missing.length && !process.env.PLACEHOLDERS) throw new Error('missing screenshots: ' + missing.map(p => p.shot).join(', ') + ' — run without SKIP_SHOTS (or PLACEHOLDERS=1 for a draft)');
const hole = p => `<div class="hole"><b>صورة ناقصة — ${p.shot}.png</b><br>${p.need}</div>`;
const sections = P.map(p => {
  const has = !missing.includes(p);
  const html = K.step({ img: has ? 'shots/' + p.shot + '.png' : '', n: p.n, title: p.title, items: p.items, ...p.box });
  return has ? html : html.replace('<div class="step">', '<div class="step">' + hole(p));
});
const titles = ['الغلاف', 'المحتوى'].concat(P.map(p => p.title));
fs.mkdirSync(D, { recursive: true });
fs.writeFileSync(path.join(D, 'guide.html'), K.html('خطة التقويم بالأقساط', 'العقد بالمقدم والأقساط، تكلفة المعمل من نصيب الدكتور، جدول الدفعات، التحصيل مع كل زيارة، والتقويم خلص بدري<br>دليل الاستقبال والحسابات — ديسمبر 2026', P.map(p => p.title), sections)
  .replace('</style>', '.toc{font-size:11pt;line-height:1.5}.toc li{margin-bottom:0.4mm}.toc ol{padding-right:13mm}.num{width:auto;min-width:9mm;padding:0 1.6mm;border-radius:4.5mm;box-sizing:border-box}'
    + '.hole{width:88mm;min-height:150mm;flex:none;border:2px dashed #f15a22;border-radius:4mm;background:#fff6f1;color:#9a3a10;font-size:10.5pt;padding:6mm;box-sizing:border-box}</style>'));
fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/ortho-plan.titles.json'), JSON.stringify(titles, null, 1) + '\n');
fs.writeFileSync(path.join(D, 'shots-needed.txt'), P.map(p => p.shot + '.png — ' + p.need).join('\n') + '\n');
(async () => {
  let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const br = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await K.pdf(br, path.join(D, 'guide.html'), path.join(D, process.env.PLACEHOLDERS && missing.length ? 'دليل-خطة-التقويم-مسودة.pdf' : 'دليل-خطة-التقويم.pdf')); } finally { await br.close(); }
  console.log('pdf ok — ' + titles.length + ' titles' + (missing.length ? ' — DRAFT, ' + missing.length + ' pictures missing' : ''));
})();

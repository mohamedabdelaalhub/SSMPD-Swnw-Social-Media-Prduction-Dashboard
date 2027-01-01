// «إرجاع سعر باكدج مدفوع» — the «دليل النظام» guide for giving a patient back the money of a paid package (a medical reason or a cancel).
// As the code works today (assets/help/articles/package-refund-steps.json, #1528), two requests one after the other:
//   1. «إيقاف باكج وتسوية غير المستخدم» (from the package card «⋯» ← «طلب إيقاف وتسوية», or «التحصيل والمستلزمات» ← «التعاقدات والتصحيحات» ←
//      «طلب مالي / استرداد»): the amount is the unused sessions, computed and locked; after the approval the package stops, its bookings are
//      cancelled and the amount becomes the patient's credit — no money leaves yet;
//   2. «استرداد عبر وسيلة التحصيل الأصلية», one request per receipt: amount ≤ the receipt and ≤ the credit, a reference, and for a cash receipt
//      your OPEN shift; after the approval cash leaves your shift's drawer (so the shift must still be open), card / InstaPay / wallet go back to
//      the same account, the main treasury is not involved;
//   plus the two cases where the money was already handed over (shift still open / shift already closed).
// Both requests are decided by the financial manager or the general manager (reception-controls.js financeReviewer), never by whoever filed it.
// Owner request 2026-12-16 «واعمل «إرجاع سعر باكدج» و «التقويم» في الأدلة برضو، مش بس في المساعد». A REAL phone screen with numbered
// call-outs on every page (owner rule 2026-12-09, docs/guides/README.md). Written by the guides thread and handed to the main chat for the
// pictures and the release. Test data only.
// Run from the repo root:
//   node docs/guides/package-refund-guide-v1/build.cjs        (SKIP_SHOTS=1 reuses .guide-out/package-refund-src/shots)
//   PLACEHOLDERS=1 … builds a DRAFT with a grey box naming the screen for every missing picture — never publish that one.
// → .guide-out/package-refund-src/guide.html + إرجاع-سعر-باكدج.pdf (git-ignored) + scripts/guides/package-refund.titles.json.
// Publish (main chat, service role) — reception files the requests, the financial manager / GM / super admin decide them, the accountant
// follows the money:
//   node scripts/publish-guide.mjs .guide-out/package-refund-src/إرجاع-سعر-باكدج.pdf --slug package-refund --title "إرجاع سعر باكدج مدفوع"
//   --summary "إيقاف الباكدج وتسوية الجلسات اللي متعملتش، وبعدين استرداد الفلوس بنفس طريقة الدفع لكل إيصال، والموافقات، وكاش الوردية"
//   --roles reception,financial_manager,accountant,super_admin,general_manager --titles scripts/guides/package-refund.titles.json --sort 93 --publish
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const K = require('../_lib/guide-kit.cjs');
const D = path.join(K.ROOT, '.guide-out', 'package-refund-src'), SHOTS = path.join(D, 'shots');
if (!process.env.SKIP_SHOTS) {
  try { execFileSync(process.execPath, [path.join(__dirname, 'shots.cjs')], { stdio: 'inherit', cwd: K.ROOT }); }
  catch (e) { if (!process.env.PLACEHOLDERS) throw e; console.log('shots failed — building a draft with placeholders'); }
}
const k = n => `<span class="k">${n}</span>`, b = t => `<b>«${t}»</b>`;
const P = [];
// page(title, shot, what the picture must show (for whoever takes it), items, box, n)
const page = (title, shot, need, items, box, n) => P.push({ title, shot, need, items, box: box || {}, n });

// ── 1. where it is
page('افتح «خدمات العيادات الخارجية»', 'rx-home', 'أقسام «خدمات العيادات الخارجية» بحساب الاستقبال: «الباكجز وأرصدة المرضى» (1) و«التحصيل والمستلزمات» (2).', [
  `من القائمة افتح ${b('خدمات العيادات الخارجية')}.`,
  `${k(1)} ${b('الباكجز وأرصدة المرضى')}: كارت كل باكدج، ومنه تبدأ الطلب على طول.`,
  `${k(2)} ${b('التحصيل والمستلزمات')}: فيه ${b('التعاقدات والتصحيحات')} وزرار ${b('طلب مالي / استرداد')}، والطلبات اللي مستنية موافقة.`,
  'إرجاع سعر الباكدج بيتعمل على طلبين ورا بعض:',
  `<b>1.</b> ${b('إيقاف باكج')}: قيمة الجلسات اللي متعملتش بتبقى رصيد للمريض. مفيش فلوس بتخرج.`,
  `<b>2.</b> ${b('استرداد')}: الفلوس بتخرج فعلاً، بنفس طريقة الدفع الأصلية.`],
  { tip: 'الطلبين بيوافق عليهم المدير المالي أو المدير العام. واللي قدّم الطلب مايقدرش يوافق عليه بنفسه.' }, 1);
page('«طلب مالي / استرداد»', 'rx-controls', '«التحصيل والمستلزمات» بحساب الاستقبال: تاب «التعاقدات والتصحيحات» (1) وزرار «طلب مالي / استرداد» (2).', [
  `في ${b('التحصيل والمستلزمات')} دوس ${k(1)} ${b('التعاقدات والتصحيحات')}.`,
  `${k(2)} ${b('طلب مالي / استرداد')}: بيفتح نافذة ${b('طلب مالي — مراجعة شخص آخر مطلوبة')}.`,
  'من هنا بتعمل الطلبين: الإيقاف الأول، وبعد موافقته الاسترداد.'],
  { tip: `في الطلب الأول فيه طريق أقصر من كارت الباكدج نفسه (الصفحة الجاية).` });
page('أو من كارت الباكدج', 'pkg-menu', '«الباكجز وأرصدة المرضى»: كارت «باكج ليزر 6 جلسات» لـ«مريض تجربة 1»، و«⋯» (1) مفتوح وفيه «طلب إيقاف وتسوية» (2).', [
  `في ${b('الباكجز وأرصدة المرضى')} دوّر على المريض أو الباكدج.`,
  `${k(1)} دوس ${b('⋯')} على كارت الباكدج.`,
  `${k(2)} ${b('طلب إيقاف وتسوية')}: بيفتح نفس النافذة، والنوع والباكدج متختارين جاهز.`],
  { tip: `${b('طلب إيقاف وتسوية')} بيظهر بس للباكدج اللي لسه شغال.` });

// ── 2. the first request: stop the package
page('إيقاف باكج — اختار الباكدج', 'cancel-form', 'نافذة «طلب مالي — مراجعة شخص آخر مطلوبة»: «نوع الطلب» = إيقاف باكج وتسوية غير المستخدم (1)، «الفاتورة / الباكج / الإيصال / الطرف» = باكج ليزر 6 جلسات (2)، صندوق «باكدج عادي» بالأرقام (3)، «المبلغ» = 3000 مقفول (4).', [
  `${k(1)} ${b('نوع الطلب')}: ${b('إيقاف باكج وتسوية غير المستخدم')}.`,
  `${k(2)} ${b('الفاتورة / الباكج / الإيصال / الطرف')}: اختار الباكدج.`,
  `${k(3)} السيستم بيحسب لوحده قيمة الجلسات اللي متعملتش: ${b('المبلغ اللي يرجع رصيد للمريض')}.`,
  `${k(4)} ${b('المبلغ')} بيتملى لوحده ومينفعش يتغيّر.`],
  { tip: `في ${b('باكدج بعرض مشروط')} الصندوق بيوري كمان الجلسات اللي اتعملت بسعر الباكدج وبسعرها المنفرد، والخصم اللي سقط. شوف الأرقام قبل ما تبعت.` }, 2);
page('السبب والمستند — وابعت', 'cancel-send', 'نفس النافذة تحت: «سبب الطلب» = ظرف طبي (1)، «رقم المستند» (2)، «حفظ» (3).', [
  `${k(1)} ${b('سبب الطلب')}: مثلاً ${b('ظرف طبي')}.`,
  `${k(2)} ${b('رقم المستند')}: رقم أي ورقة، زي التقرير الطبي.`,
  `${k(3)} ${b('حفظ')}.`],
  { ok: 'الطلب بيروح للمدير المالي أو المدير العام. لحد هنا مفيش فلوس خرجت.' });
page('استنى الموافقة', 'cancel-wait', '«التعاقدات والتصحيحات» بحساب الاستقبال: عنوان «طلبات مستنية موافقة (1)» (1) وخانة «الحالة» = بانتظار المراجعة لطلب «إيقاف باكج» (2).', [
  `${k(1)} ${b('طلبات مستنية موافقة')}: طلبك هنا لحد ما حد يقرر.`,
  `${k(2)} الحالة ${b('بانتظار المراجعة')}. الجدول عريض — اسحبه يمين وشمال عشان تشوف كل الأعمدة.`,
  `بعد القرار الطلب بينزل لجدول الطلبات تحت، بالحالة ${b('معتمد')} أو ${b('مرفوض')} واسم اللي قرر وسببه.`],
  { ok: `بعد الموافقة: الباكدج بيقف، والمواعيد المحجوزة عليه بتتلغي، والمبلغ بيبقى رصيد للمريض. لسه مفيش فلوس خرجت — ده شغل الطلب التاني.` });
page('المدير المالي: «مراجعة مستقلة»', 'cancel-review', '«التعاقدات والتصحيحات» بحساب المدير المالي: «طلبات مستنية موافقة» (1) و«مراجعة مستقلة» جنب طلب «إيقاف باكج» (2).', [
  'الصفحة دي للمدير المالي أو المدير العام.',
  `في ${b('التحصيل والمستلزمات')} ← ${b('التعاقدات والتصحيحات')}: ${k(1)} ${b('طلبات مستنية موافقة')}.`,
  `${k(2)} ${b('مراجعة مستقلة')} جنب الطلب.`],
  { tip: `نفس الطلبات بتظهر كمان في ${b('تشغيل اليوم')} ← ${b('طلبات مستنية موافقة')}. اللي مالوش يقرر بيشوف ${b('للمدير المالي أو الإدارة')} مكان الزرار.`,
    warn: 'اللي قدّم الطلب مايقدرش يوافق عليه بنفسه.' });
page('قرار الإيقاف', 'cancel-decide', 'نافذة «قرار المراجعة المالية»: صندوق الأرقام (1)، «القرار» = اعتماد (2)، «سبب القرار ونتيجة المراجعة» (3)، «حفظ» (4).', [
  `${k(1)} فوق الأرقام اللي اتحسبت: ${b('المبلغ اللي يرجع رصيد للمريض')}.`,
  `${k(2)} ${b('القرار')}: ${b('اعتماد')} أو ${b('رفض')}.`,
  `${k(3)} ${b('سبب القرار ونتيجة المراجعة')}.`,
  `${k(4)} ${b('حفظ')}.`],
  { tip: 'الأرقام بتتحسب تاني لحظة الاعتماد. لو اتغيّرت، الطلب بيترفض ويتعمل من جديد.' });

// ── 3. the second request: the refund, one per receipt
page('الطلب التاني: «استرداد»', 'refund-form', 'نافذة «طلب مالي» تاني: «نوع الطلب» = استرداد عبر وسيلة التحصيل الأصلية (1)، الإيصال RC-T-101 (2)، «المبلغ» = 1000 (3)، «مرجع التحويل / المستند» (4).', [
  `بعد موافقة الإيقاف دوس ${b('طلب مالي / استرداد')} تاني.`,
  `${k(1)} ${b('نوع الطلب')}: ${b('استرداد عبر وسيلة التحصيل الأصلية')}.`,
  `${k(2)} اختار إيصال الدفع بتاع الباكدج (برقم الإيصال).`,
  `${k(3)} ${b('المبلغ')}: مش أكتر من الإيصال، ولا من رصيد المريض.`,
  `${k(4)} ${b('مرجع التحويل / المستند')}.`],
  { tip: 'الباكدج اتدفع على أكتر من إيصال؟ اعمل «استرداد» لكل إيصال لوحده. مثال: رصيد 3,000 = 2,000 على إيصال الفيزا + 1,000 على إيصال الكاش.' }, 3);
page('الكاش من درج ورديتك', 'refund-cash', 'نفس النافذة تحت: «وردية الكاش» = درج تجربة 1 (1)، «سبب الطلب» (2)، «رقم المستند» (3)، «حفظ» (4).', [
  `${k(1)} ${b('وردية الكاش')}: لو الإيصال كاش، اختار ورديتك المفتوحة.`,
  `${k(2)} ${b('سبب الطلب')}. ${k(3)} ${b('رقم المستند')}.`,
  `${k(4)} ${b('حفظ')}.`],
  { warn: 'الكاش بيخرج من درج ورديتك لحظة موافقة المدير المالي — فلازم ورديتك تكون لسه مفتوحة وقت الموافقة.',
    ok: 'الفيزا وإنستا باي والمحفظة بترجع على نفس الحساب اللي اتدفع منه. الخزينة الرئيسية مالهاش دعوة.' });
page('طلب لكل إيصال — والفلوس اللي اتسلّمت قبل الطلب', 'refund-each', '«التعاقدات والتصحيحات» بحساب الاستقبال: «طلبات مستنية موافقة (2)» (1)، وخانة «الحالة» = بانتظار المراجعة لطلب «استرداد» 2,000 (2) و«استرداد» 1,000 (3).', [
  `${k(1)} ${b('طلبات مستنية موافقة')}: طلب ${b('استرداد')} لكل إيصال.`,
  `${k(2)} ${k(3)} كل طلب بمبلغه، وحالته ${b('بانتظار المراجعة')} لحد ما المدير المالي يقرر.`,
  'ماتقفلش ورديتك قبل موافقة الاسترداد الكاش.'],
  { tip: 'الفلوس اتسلّمت للمريض قبل الطلب وورديتك لسه مفتوحة؟ اعمل الطلبين دلوقتي، وخلّي الموافقة تحصل قبل ما تقفل الوردية. كده الدرج يطلع مظبوط.',
    warn: `الفلوس اتسلّمت قبل الطلب والوردية اتقفلت خلاص؟ ماتعملش ${b('استرداد')} كاش من وردية النهارده — كده هيتخصم مرتين. بلّغ الحسابات بالمبلغ واسم المريض ووقت الدفع، وهما يسوّوها. شاشة ${b('فلوس رجعت لمريض خلاص — سجّلها')} بتشتغل على فاتورة خدمة بس، مش على باكدج.` });
page('المدير المالي يعتمد الاسترداد', 'refund-review', '«التعاقدات والتصحيحات» بحساب المدير المالي: «مراجعة مستقلة» على طلب الاسترداد الأول (1) والتاني (2).', [
  'الصفحة دي للمدير المالي أو المدير العام.',
  `${k(1)} ${k(2)} ${b('مراجعة مستقلة')} على كل طلب لوحده.`,
  `نفس نافذة ${b('قرار المراجعة المالية')}: ${b('القرار')}، و${b('سبب القرار ونتيجة المراجعة')}، و${b('حفظ')}.`],
  { ok: 'بعد الموافقة الفلوس بتخرج بنفس طريقة الدفع الأصلية: الكاش من درج وردية الموظف اللي عمل الطلب، والفيزا وإنستا باي والمحفظة على نفس الحساب.',
    warn: 'لو الطلب كاش، اعتمده والوردية لسه مفتوحة. واللي قدّم الطلب مايقدرش يوافق عليه.' });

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
fs.writeFileSync(path.join(D, 'guide.html'), K.html('إرجاع سعر باكدج مدفوع', 'إيقاف الباكدج وتسوية الجلسات اللي متعملتش، وبعدين الاسترداد بنفس طريقة الدفع لكل إيصال<br>دليل الاستقبال والحسابات — ديسمبر 2026', P.map(p => p.title), sections)
  .replace('</style>', '.toc{font-size:12pt;line-height:1.6}.num{width:auto;min-width:9mm;padding:0 1.6mm;border-radius:4.5mm;box-sizing:border-box}'
    + '.hole{width:88mm;min-height:150mm;flex:none;border:2px dashed #f15a22;border-radius:4mm;background:#fff6f1;color:#9a3a10;font-size:10.5pt;padding:6mm;box-sizing:border-box}</style>'));
fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/package-refund.titles.json'), JSON.stringify(titles, null, 1) + '\n');
fs.writeFileSync(path.join(D, 'shots-needed.txt'), P.map(p => p.shot + '.png — ' + p.need).join('\n') + '\n');
(async () => {
  let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const br = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await K.pdf(br, path.join(D, 'guide.html'), path.join(D, process.env.PLACEHOLDERS && missing.length ? 'إرجاع-سعر-باكدج-مسودة.pdf' : 'إرجاع-سعر-باكدج.pdf')); } finally { await br.close(); }
  console.log('pdf ok — ' + titles.length + ' titles' + (missing.length ? ' — DRAFT, ' + missing.length + ' pictures missing' : ''));
})();

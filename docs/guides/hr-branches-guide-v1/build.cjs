// «فرع الموظف الجديد والمستخدمين حسب الفرع» — the «دليل النظام» guide for the owners and the HR managers, a REAL phone screen with
// numbered call-outs on every page (owner rule 2026-12-09, docs/guides/README.md). Owner 2026-12-10 (via main chat 8): «وعند تسجيل
// موظف جديد نحط اوبشن الفروع … وكمان عايز تصنيف الفروع في المستخدمين بحيث يبقي كل فرع ليه زرار جواه الموظفين». Test data only.
// Run from the repo root:
//   node docs/guides/hr-branches-guide-v1/build.cjs        (SKIP_SHOTS=1 reuses .guide-out/hr-branches-src/shots)
// → .guide-out/hr-branches-src/guide.html + فرع-الموظف-والمستخدمين.pdf (git-ignored) + scripts/guides/hr-branches.titles.json.
// Publish (main chat, service role):
//   node scripts/publish-guide.mjs .guide-out/hr-branches-src/فرع-الموظف-والمستخدمين.pdf --slug hr-branches --title "فرع الموظف الجديد والمستخدمين حسب الفرع"
//   --summary "تختار فرع الموظف وإنت بتسجله، وتشوف المستخدمين فرع فرع" --roles super_admin,financial_manager --titles scripts/guides/hr-branches.titles.json --sort 70 --publish
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const K = require('../_lib/guide-kit.cjs');
const D = path.join(K.ROOT, '.guide-out', 'hr-branches-src'), SHOTS = path.join(D, 'shots');
if (!process.env.SKIP_SHOTS) execFileSync(process.execPath, [path.join(__dirname, 'shots.cjs')], { stdio: 'inherit', cwd: K.ROOT });
const k = n => `<span class="k">${n}</span>`, b = t => `<b>«${t}»</b>`;
const P = [];
const page = (title, shot, items, box, n) => P.push([title, shot, n, items, box || {}]);

page('موظف جديد — من «الموظفون والأطباء»', 'hr-new-button', [
  `في ${b('الموارد البشرية')} افتح ${b('شؤون الموظفين')} ← ${b('الموظفون والأطباء')}.`,
  `${k(1)} دوس ${b('إضافة موظف أو طبيب')} — بيفتح ${b('ملف موظف أو طبيب')}.`,
  `اكتب ${b('البيانات الأساسية')} زي العادة، وبعدين ${b('التالي')}.`],
  { tip: 'اختيار الفرع بيظهر للملاك والمدير المالي ومدير الموارد البشرية بس. أي حد تاني بيسجل الموظف زي الأول، والموظف بيتسجل على فرعه هو.' }, 1);
page('اختار الفرع اللي الموظف تابع ليه', 'hr-new-branch', [
  `في خطوة ${b('الوظيفة والعمل')} هتلاقي تحت خانة ${b('الفرع')}:`,
  `${k(2)} ${b('الفرع الأساسي (المرتب والحسابات)')}: اختار الفرع — مثلًا ${b('زمزم')}. بيبدأ على الفرع اللي إنت شغال عليه دلوقتي.`,
  `كمّل الخطوات لحد ${b('الاستكمال والمراجعة')} ودوس ${b('حفظ')}.`,
  'الموظف بيتسجل على الفرع ده، ومرتبه وحساباته كلها عليه.'],
  { tip: `لو عملت للموظف ${b('حساب دخول جديد')} في نفس الخطوة، الحساب كمان بيشتغل على نفس الفرع.`, ok: `التسجيل على فرع غير الرئيسي بيظهر في ${b('سجل النقل')} في ملف الموظف: مين، وإمتى، و«فرع الموظف عند تسجيله».` }, 2);
page('مدير الموارد البشرية بتاع فرع واحد', 'hr-new-branch-locked', [
  `${k(1)} لو إنت شغال على فرع واحد، الخانة بتبان مقفولة على فرعك — والموظف بيتسجل عليه.`,
  'مدير الموارد البشرية بيختار من الفروع اللي يشوفها بس.'],
  { tip: `الموظف الموجود مايتغيرش فرعه من هنا — من ملفه ← ${b('نقل لفرع تاني')} (بسبب).` }, 3);
page('المستخدمين حسب الفرع — من «لوحة التحكم»', 'users-open', [
  `افتح ${b('لوحة التحكم')}.`,
  `${k(1)} دوس ${b('المستخدمون والصلاحيات')}.`], {}, 4);
page('زرار لكل فرع', 'users-bar', [
  `فوق كروت المستخدمين فيه زرار لكل فرع وجنبه العدد:`,
  `${k(2)} ${b('كل الفروع')}: كل المستخدمين زي ما كانوا.`,
  `${k(3)} زرار الفرع — مثلًا ${b('زمزم')}: المستخدمين اللي شغالين على الفرع ده بس.`],
  { tip: 'الفرع بيشتغل مع البحث ومع «حالة الحساب» مع بعض. والزرار اللي اخترته بيفضل متختار على الجهاز ده.' });
page('فرع واحد — مثلًا زمزم', 'users-zamzam', [
  `${k(1)} دوس ${b('زمزم')} — الكروت بتعرض اللي على زمزم بس، والعدد فوق بيتغير.`,
  `${k(2)} تحت اسم كل مستخدم مكتوب فرعه.`,
  `المالك والمدير المالي بيظهروا في كل فرع، ومكتوب تحت اسمهم ${b('كل الفروع')}.`,
  'دوس على الكارت يفتح صلاحياته زي الأول — مفيش حاجة اتشالت.']);
page('تنبيه: ملفه في الموارد البشرية على فرع تاني', 'users-warn', [
  `${k(1)} لو فرع حساب الدخول غير فرع ملف الموظف في الموارد البشرية، بيظهر بالبرتقاني: ${b('ملفه في الموارد البشرية على زمزم')}.`,
  'ده معناه إن الحساب لسه شايف بيانات الفرع الرئيسي، والمرتب على زمزم.'],
  { warn: `ظبّط واحد منهم: يا إما تنقل ملف الموظف من ${b('نقل لفرع تاني')} في ملفه، يا إما تخلي فروع حسابه زي فرع ملفه.` });

for (const p of P) if (!fs.existsSync(path.join(SHOTS, p[1] + '.png'))) throw new Error('missing screenshot ' + p[1] + ' — run without SKIP_SHOTS');
const sections = P.map(p => K.step({ img: 'shots/' + p[1] + '.png', n: p[2], title: p[0], items: p[3], ...p[4] }));
const titles = ['الغلاف', 'المحتوى'].concat(P.map(p => p[0]));
fs.mkdirSync(D, { recursive: true });
fs.writeFileSync(path.join(D, 'guide.html'), K.html('فرع الموظف الجديد والمستخدمين حسب الفرع', 'تختار فرع الموظف وإنت بتسجله، وتشوف المستخدمين فرع فرع<br>دليل الموارد البشرية والمستخدمين — ديسمبر 2026', P.map(p => p[0]), sections)
  .replace('</style>', '.toc{font-size:12pt;line-height:1.6}.toc li{margin-bottom:0.6mm}.toc ol{padding-right:13mm}.num{width:auto;min-width:9mm;padding:0 1.6mm;border-radius:4.5mm;box-sizing:border-box}</style>'));
fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/hr-branches.titles.json'), JSON.stringify(titles, null, 1) + '\n');
(async () => {
  const { chromium } = require('playwright'), exe = fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const br = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await K.pdf(br, path.join(D, 'guide.html'), path.join(D, 'فرع-الموظف-والمستخدمين.pdf')); } finally { await br.close(); }
  console.log('pdf ok — ' + titles.length + ' titles');
})();

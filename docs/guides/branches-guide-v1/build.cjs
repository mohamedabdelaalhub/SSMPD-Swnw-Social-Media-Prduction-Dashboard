// «الفروع» — the «دليل النظام» guide for Zamzam step 1 (owner 2026-12-09 «نفذ وابعتلي»; standing rule: phone screenshots with numbered markers).
// The REAL assets/js/branch-selector.js + assets/css/styles.css on a minimal shell (top bar + finance view), fake backend, TEST data only,
// 390 × 844 at 2x, numbered call-outs (_lib/guide-kit.cjs). Roles as public.branches_context answers them after 20261210120000:
// financial manager / owners see every branch; everyone else (general manager, accountant, reception …) is locked to their branch.
// Run: node docs/guides/branches-guide-v1/build.cjs → .guide-out/branches-src/{guide.html, *.png, الفروع.pdf} (git-ignored)
//      + scripts/guides/branches.titles.json (committed).
// Publish (main chat, service role): node scripts/publish-guide.mjs .guide-out/branches-src/الفروع.pdf --slug branches --title "الفروع"
//   --summary "اختيار الفرع، مين يشوف إيه، تقرير الفروع وترقيم زمزم" --roles super_admin,financial_manager,general_manager,accountant,reception
//   --titles scripts/guides/branches.titles.json --sort 80 --publish
const fs = require('fs'), path = require('path'), K = require('../_lib/guide-kit.cjs'), { chromium } = require('playwright');
const D = path.join(K.ROOT, '.guide-out', 'branches-src'), b = t => `<b>«${t}»</b>`, k = n => `<span class="k">${n}</span>`;
fs.mkdirSync(D, { recursive: true });
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const B = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }, { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', is_default: false }];
const REP = { branches: [{ id: SONO, name_ar: B[0].name_ar, kind: 'branch', income: 112000, expense: 70770, profit: 41230, interbranch_balance: 3800 },
  { id: ZM, name_ar: 'زمزم', kind: 'branch', income: 294000, expense: 205130, profit: 88870, interbranch_balance: -3800 },
  { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', income: 0, expense: 8640, profit: -8640, interbranch_balance: 0 }],
  accounts: [{ branch_id: SONO, code: '4111', name: 'إيراد الخدمات', kind: 'income', amount: 112000 }, { branch_id: ZM, code: '4111', name: 'إيراد الخدمات', kind: 'income', amount: 294000 },
    { branch_id: SONO, code: '5111', name: 'أتعاب الأطباء', kind: 'expense', amount: 70770 }, { branch_id: ZM, code: '5111', name: 'أتعاب الأطباء', kind: 'expense', amount: 205130 },
    { branch_id: GR, code: '5201', name: 'رواتب الإدارة', kind: 'expense', amount: 8640 }],
  treasuries: [{ id: 't1', name: 'الخزينة الرئيسية — زمزم', branch_id: ZM, treasury_kind: 'main' }, { id: 't2', name: 'الخزينة الرئيسية', branch_id: SONO, treasury_kind: 'main' }],
  company: { income: 406000, expense: 284540, interbranch_total: 0 } };
function page(all, mine) {
  const ctx = all ? { branches: B, active_branch_id: null, can_switch: true, sees_all: true, can_report: true, company: {} } : { branches: [mine], active_branch_id: mine.id, can_switch: false, sees_all: false, can_report: true, company: {} };
  const rep = all ? REP : { branches: [REP.branches.find(x => x.id === mine.id)], accounts: REP.accounts.filter(a => a.branch_id === mine.id), treasuries: REP.treasuries.filter(t => t.branch_id === mine.id), company: null };
  return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="file://${K.ROOT}/assets/css/styles.css"></head>
<body><div class="app-shell"><div class="topbar"><div class="brand"><img src="file://${K.ROOT}/assets/img/mark.svg" alt="" style="height:28px"><span>الحسابات</span></div><div class="topbar-tools"><button class="btn ghost sm header-icon" type="button">🔔</button><div class="who"><button class="btn ghost sm">خروج</button></div></div></div>
<main id="view-container" style="padding:16px"><div id="acc-sub-view"></div></main></div><script>
var ctx=${JSON.stringify(ctx)},REP=${JSON.stringify(rep)};
window.SSMPDDb={client:{rpc:function(n,a){var d=null;if(n==='branches_context')d=ctx;else if(n==='set_active_branch'){ctx.active_branch_id=a.p_branch;d=ctx;}else if(n==='clinic_finance_branch_report')d=REP;return Promise.resolve({data:JSON.parse(JSON.stringify(d)),error:null});}}};
window.SSMPDFinanceCash={render:function(r){r.innerHTML='<div class="card" style="padding:16px"><h3 style="margin:0 0 8px">الخزينة والدورة المالية</h3><p style="margin:0;color:#5b6577">الخزن والطلبات والتقارير — بيانات تجربة</p></div>';}};
</script><script>${fs.readFileSync(path.join(K.ROOT, 'assets/js/branch-selector.js'), 'utf8')}</script><script>window.SSMPDFinanceCash.render(document.getElementById('acc-sub-view'));</script></body></html>`;
}
async function shots(browser) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2 });
  const snap = async (p, name, marks) => { await K.mark(p, marks); await p.waitForTimeout(150); await p.screenshot({ path: path.join(D, name) }); await K.clear(p); };
  let p = await ctx.newPage(); fs.writeFileSync(path.join(D, 'all.html'), page(true)); await p.goto('file://' + path.join(D, 'all.html')); await p.waitForSelector('#br-top [data-br-top]'); await p.waitForSelector('#br-bar');
  await snap(p, 's1-top.png', [{ sel: '#br-top [data-br-top]', n: 1 }, { sel: '#br-bar .br-pills', n: 2 }, { sel: '[data-br-report]', n: 3 }]);
  await p.click('#br-top [data-br-top]'); await p.waitForSelector('.br-menu');
  await snap(p, 's2-menu.png', [{ sel: '.br-menu [data-br-pick=""]', n: 1 }, { sel: '.br-menu [data-br-pick="' + ZM + '"]', n: 2 }, { sel: '[data-br-menu-x]', n: 3, side: 'left' }]);
  await p.click('.br-menu [data-br-pick="' + ZM + '"]'); await p.waitForFunction(() => /زمزم/.test(document.querySelector('#br-top').textContent));
  await snap(p, 's3-picked.png', [{ sel: '#br-top [data-br-top]', n: 1 }]);
  await p.click('#br-top [data-br-top]'); await p.click('.br-menu [data-br-pick=""]'); await p.waitForFunction(() => /كل الفروع/.test(document.querySelector('#br-top').textContent));
  await p.click('[data-br-report]'); await p.waitForSelector('[data-br-pivot]');
  await snap(p, 's4-report.png', [{ sel: '.br-net', n: 1 }, { sel: '.br-md .br-k > div', n: 2 }, { sel: '[data-br-close]', n: 3, side: 'left' }]);
  await p.evaluate(() => document.querySelector('[data-br-pivot]').scrollIntoView({ block: 'start' }));
  await snap(p, 's5-pivot.png', [{ sel: '[data-br-pivot] tr:first-child th:last-child', n: 1 }, { sel: '[data-br-pivot] .br-tot', n: 2 }]);
  await p.close();
  p = await ctx.newPage(); fs.writeFileSync(path.join(D, 'one.html'), page(false, B[1])); await p.goto('file://' + path.join(D, 'one.html')); await p.waitForSelector('#br-top [data-br-top-lock]');
  await snap(p, 's6-locked.png', [{ sel: '#br-top [data-br-top-lock]', n: 1 }]);
  await p.close(); await ctx.close();
}
const P = [];
P.push(['اختيار الفرع من فوق', K.step({ img: 's1-top.png', n: 1, title: 'اختيار الفرع من فوق', items: [
  `${k(1)} زرار الفرع في الشريط اللي فوق — موجود في كل شاشات الداشبورد، ومكتوب عليه الفرع اللي إنت شغّال عليه دلوقتي.`,
  `${k(2)} نفس الاختيار فوق ${b('الخزينة والدورة المالية')}.`,
  `${k(3)} ${b('تقرير الفروع')} بيفتح أرباح كل فرع.`],
  tip: 'الزرار ده بيظهر للملاك والمدير المالي بس — هما الوحيدين اللي بيشوفوا كل الفروع.' })]);
P.push(['تغيير الفرع', K.step({ img: 's2-menu.png', n: 2, title: 'تغيير الفرع', items: [
  `${k(1)} ${b('كل الفروع')} = المجمّع: كل الأرقام للمجموعة كلها.`,
  `${k(2)} فرع واحد (مثلاً ${b('زمزم')}): التقارير والخزن الجديدة بتبقى على الفرع ده.`,
  `${k(3)} ✕ (أو Esc) بيقفل القايمة من غير تغيير.`] })]);
P.push(['الفرع اللي اخترته', K.step({ img: 's3-picked.png', n: 3, title: 'الفرع اللي اخترته', items: [
  `${k(1)} الزرار بيكتب الفرع اللي اخترته، والشاشة اللي إنت فيها بتتحدّث لوحدها.`,
  'فرع أي حركة فلوس بيتاخد من الخزنة نفسها، مش من الاختيار ده — ومبيتغيرش بعد التسجيل.'] })]);
P.push(['تقرير الفروع — الصافي', K.step({ img: 's4-report.png', n: 4, title: 'تقرير الفروع — الصافي', items: [
  `${k(1)} ${b('صافي المجموعة (صافي ربح الشركة) = سونو + زمزم − الإدارة')}.`,
  `${k(2)} ربح كل فرع لوحده، ومصروفات ${b('إدارة المجموعة')}.`,
  `${k(3)} ✕ بيقفل التقرير.`],
  ok: 'الحساب الجاري بين الفروع (1180) مجموعه صفر في المجمّع — بيظهر «بيتلغي في المجمّع ✓».' })]);
P.push(['تقرير الفروع — حسب البند', K.step({ img: 's5-pivot.png', n: 5, title: 'تقرير الفروع — حسب البند', items: [
  `كل بند إيراد ومصروف لكل فرع، و${k(1)} عمود ${b('المجمّع')}.`,
  `${k(2)} سطر ${b('الصافي')} لكل فرع وللمجموعة.`,
  'على الموبايل الجدول بيتحرك يمين وشمال بإصبعك.'] })]);
P.push(['الموظف — فرعه بس', K.step({ img: 's6-locked.png', n: 6, title: 'الموظف — فرعه بس', items: [
  `${k(1)} أي حد غير الملاك والمدير المالي (المدير العام، المحاسب، الاستقبال …) بيلاقي فرعه مكتوب جنب قفل 🔒 ومبيختارش.`,
  'التقارير بتطلعله أرقام فرعه بس، حتى لو طلب «كل الفروع».'],
  warn: 'المدير العام كان بيشوف كل الفروع — اتشال بأمر المالك: «كل واحد يشوف فرعه … الناس الوحيدة اللي بتشوف كل الفروع الملاك والمدير المالي».' })]);
P.push(['ترقيم زمزم', K.step({ n: 7, title: 'ترقيم فواتير وإيصالات زمزم', items: [
  `سونو حدائق الأهرام فاضل زي ما هو: ${b('RC-2026-000204')} للإيصال و${b('INV-2026-000009')} لفاتورة الزيارة.`,
  `زمزم ليه عدّاد لوحده بنفس الشكل: ${b('ZM-RC-2026-000001')} و${b('ZM-INV-2026-000001')}.`,
  'العدّ بيبدأ من الأول كل سنة، ومستحيل رقمين يتكرروا في المجموعة.'] })]);
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    await shots(browser);
    const toc = P.map(x => x[0]);
    const html = K.html('الفروع', 'مجموعة سونو الطبية — اختيار الفرع، مين يشوف إيه، تقرير الفروع وترقيم زمزم', toc, P.map(x => x[1]).map(s => s.replace(/src="(s\d[^"]+)"/g, (m, f) => 'src="file://' + path.join(D, f) + '"')));
    fs.writeFileSync(path.join(D, 'guide.html'), html);
    await K.pdf(browser, path.join(D, 'guide.html'), path.join(D, 'الفروع.pdf'));
    fs.writeFileSync(path.join(K.ROOT, 'scripts/guides/branches.titles.json'), JSON.stringify(['الغلاف', 'المحتوى', ...toc], null, 1) + '\n');
    console.log('guide: ' + path.join(D, 'الفروع.pdf'));
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });

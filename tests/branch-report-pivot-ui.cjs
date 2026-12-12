// Zamzam step 1 / PR 2 (mockup b): «تقرير الفروع» as super_admin (sees all) at 1280 / 390 — «صافي المجموعة (صافي ربح الشركة) = سونو + زمزم −
// الإدارة», the «حسب البند» table (every income / expense account per branch + المجمّع, the net row), the 1180 line «بيتلغي في المجمّع ✓»
// when it nets to 0, ✕ closes, no sideways scroll, English digits. A one-branch employee gets no consolidated parts. RPC mocked like
// public.clinic_finance_branch_report (real one: tests/branch-report-source-sql.cjs + tests/branch-report-source-live-rollback.sql).
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('assert/strict');
const root = path.resolve(__dirname, '..'), src = f => fs.readFileSync(path.join(root, f), 'utf8');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const B = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', license_label: '', license_no: '', doc_prefix: '', is_default: true },
  { id: ZM, name_ar: 'زمزم', kind: 'branch', license_label: '', license_no: '', doc_prefix: 'ZM', is_default: false },
  { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', license_label: '', license_no: '', doc_prefix: 'GR', is_default: false }];
const REP = { branches: [{ id: SONO, name_ar: B[0].name_ar, kind: 'branch', income: 1120000, expense: 707700, profit: 412300, interbranch_balance: 38000 },
  { id: ZM, name_ar: 'زمزم', kind: 'branch', income: 2940000, expense: 2051300, profit: 888700, interbranch_balance: -38000 },
  { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', income: 0, expense: 86400, profit: -86400, interbranch_balance: 0 }],
  accounts: [{ branch_id: SONO, code: '4111', name: 'إيراد الخدمات', kind: 'income', amount: 1120000 }, { branch_id: ZM, code: '4111', name: 'إيراد الخدمات', kind: 'income', amount: 2940000 },
    { branch_id: SONO, code: '5111', name: 'أتعاب الأطباء', kind: 'expense', amount: 707700 }, { branch_id: ZM, code: '5111', name: 'أتعاب الأطباء', kind: 'expense', amount: 2051300 },
    { branch_id: GR, code: '5201', name: 'رواتب الإدارة', kind: 'expense', amount: 86400 }],
  treasuries: [], company: { income: 4060000, expense: 2845400, interbranch_total: 0 } };
function page(owner) {
  return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="host"><div id="acc-sub-view"></div></div><script>
var OWNER=${owner},B=${JSON.stringify(B)},REP=${JSON.stringify(REP)},calls=[];
var ctx=OWNER?{branches:B,active_branch_id:null,can_switch:true,sees_all:true,can_report:true,company:{commercial_register:'',tax_number:''}}:{branches:[B[1]],active_branch_id:B[1].id,can_switch:false,sees_all:false,can_report:true,company:{}};
window.SSMPDDb={client:{rpc:function(n,a){calls.push([n,a]);var d=null;if(n==='branches_context')d=ctx;
 else if(n==='clinic_finance_branch_report'){d=OWNER?REP:{branches:[REP.branches[1]],accounts:REP.accounts.filter(function(x){return x.branch_id===B[1].id;}),treasuries:[],company:null};}
 return Promise.resolve({data:JSON.parse(JSON.stringify(d)),error:null});}}};
window.SSMPDFinanceCash={render:function(r){r.innerHTML='<p>الخزينة</p>';}};
</script><script>${src('assets/js/swnw-print.js')}</script><script>${src('assets/js/branch-selector.js')}</script><script>window.SSMPDFinanceCash.render(document.getElementById('acc-sub-view'));</script></body></html>`;
}
(async () => {
  const b = await chromium.launch(fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium', args: ['--no-sandbox'] } : { args: ['--no-sandbox'] });
  const SHOTS = process.env.BRP_SHOTS;
  try {
    for (const w of [1280, 390]) {
      let p = await b.newPage({ viewport: { width: w, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }); await p.setContent(page(true)); await p.waitForSelector('[data-br-report]');
      await p.click('[data-br-report]'); await p.waitForSelector('[data-br-pivot]');
      const t = await p.textContent('.br-md');
      assert.match(t, /صافي المجموعة \(صافي ربح الشركة\) = سونو \+ زمزم − الإدارة/); assert.match(t, /1,214,600\.00/);
      assert.match(t, /بيتلغي في المجمّع ✓/); assert.doesNotMatch(t, /[٠-٩]/, 'English digits');
      const rows = await p.$$eval('[data-br-pivot] tr', r => r.map(x => [...x.children].map(c => c.textContent.trim())));
      assert.deepEqual(rows[0], ['البند', B[0].name_ar, 'زمزم', 'إدارة المجموعة', 'المجمّع']);
      assert.deepEqual(rows[1], ['إيراد الخدمات 4111', '1,120,000.00', '2,940,000.00', '0.00', '4,060,000.00']);
      assert.deepEqual(rows[2], ['أتعاب الأطباء 5111', '-707,700.00', '-2,051,300.00', '0.00', '-2,759,000.00']);
      assert.deepEqual(rows[4], ['الصافي', '412,300.00', '888,700.00', '-86,400.00', '1,214,600.00'], 'net row = Sono + Zamzam − office');
      assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll @' + w);
      if (SHOTS) await p.screenshot({ path: path.join(SHOTS, 'branch-report-' + w + '.png'), fullPage: true });
      await p.click('[data-br-close]'); assert.equal(await p.$('.br-md'), null, '✕ closes'); await p.close();
      // a one-branch employee: no consolidated parts
      p = await b.newPage({ viewport: { width: w, height: 900 } }); await p.setContent(page(false));
      if (await p.$('[data-br-report]')) { await p.click('[data-br-report]'); await p.waitForSelector('.br-md table');
        const t2 = await p.textContent('.br-md'); assert.doesNotMatch(t2, /صافي المجموعة/); assert.equal(await p.$('[data-br-pivot]'), null); }
      await p.close();
    }
  } finally { await b.close(); }
  console.log('PASS branch report pivot UI: super_admin 1280 / 390 — «صافي المجموعة» hero, «حسب البند» per branch + المجمّع with the net row, 1180 eliminated ✓, ✕, no overflow, English digits; one-branch employee without consolidated parts.');
})().catch(e => { console.error(e); process.exit(1); });

// Finance branch separation PR A (owner 2026-12-10 «عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني»): real Chromium
// 1280 / 390, the real finance-cash chain + treasury accordion + branch-selector.js + accounting-overview.js, LIVE mode with a mocked
// server that answers per branch exactly like 20261210150000 does (the server filters; the screen only asks again):
//   - super_admin on «كل الفروع» → «الخزائن والورديات» shows the Sono shift + register, badges «طلبات 1 / ورديات 1»;
//   - the top-bar picker (✕ closes it) → «زمزم» → set_active_branch(زمزم) → the snapshot is asked again → no Sono row on screen, badges 0,
//     «خزن التحصيل المفتوحة» empty; the overview («نظرة عامة») on screen asks the server again too (ssmpd:branch-change);
//   - back to «كل الفروع» → Sono rows and badges again;
//   - a Sono accountant: locked badge «🔒 سونو», Sono rows, no set_active_branch call;
//   - no sideways scroll, no page errors.
const fs = require('node:fs'), path = require('node:path'), http = require('node:http'), assert = require('node:assert/strict'); const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const B = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }];
const ME = '00000000-0000-4000-8000-000000000001', REC = '00000000-0000-4000-8000-000000000004';
const SONO_SNAP = { can_create: true, can_review: true, me: ME, treasury_main: { id: 'sm', name: 'الخزينة الرئيسية' },
  registers: [{ id: 'sm', name: 'الخزينة الرئيسية', treasury_kind: 'main', branch_id: SONO }, { id: 'sc', name: 'خزينة استقبال سونو', treasury_kind: 'collection', branch_id: SONO }],
  shifts: [{ id: 'ss1', register_id: 'sc', register_name: 'خزينة استقبال سونو', cashier_id: REC, cashier_name: 'مريم سونو', status: 'submitted', opened_at: '2026-12-09T08:00:00Z', closed_at: '2026-12-09T16:00:00Z', counted: 900, expected: 900, difference: 0, branch_id: SONO }],
  requests: [{ id: 'rq1', kind: 'expense', amount: 50, reason: 'مصروف سونو', status: 'pending', created_by: REC, creator_name: 'مريم سونو', created_at: '2026-12-10T09:00:00Z', branch_id: SONO }],
  treasury_transfers: [{ id: 'tt1', from_shift: 'ss1', from_register: 'خزينة استقبال سونو', to_register_name: 'الخزينة الرئيسية', amount: 900, reference: 'SHIFT-SONO-1', status: 'pending', created_by: REC, created_at: '2026-12-10T09:30:00Z', branch_id: SONO }],
  invoices: [], payments: [], trial: [], entries: [], audit: [], cash_cases: [], doctor_contracts: [] };
const EMPTY_SNAP = Object.assign({}, SONO_SNAP, { treasury_main: null, registers: [], shifts: [], requests: [], treasury_transfers: [] });
const html = role => `<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/finance-cash.css"></head><body>
<div class="app-shell"><div class="topbar"><div class="brand"><span>مجموعة سونو الطبية</span></div><div class="topbar-tools"><span class="who">أنا</span></div></div><main><div class="acs"><div id="root"></div></div><div id="ov"></div></main></div><script>
var ROLE=${JSON.stringify(role)},calls=[],badges=[],act=null,SONO=${JSON.stringify(SONO)},ZM=${JSON.stringify(ZM)};
var SAll=${JSON.stringify(SONO_SNAP)},SEmpty=${JSON.stringify(EMPTY_SNAP)},BR=${JSON.stringify(B)};
function ctx(){return ROLE==='super_admin'?{branches:BR,active_branch_id:act,can_switch:true,sees_all:true,can_report:false,company:{}}:{branches:[BR[0]],active_branch_id:SONO,can_switch:false,sees_all:false,can_report:false,company:{}};}
function scoped(){return ROLE==='super_admin'&&act===ZM?SEmpty:SAll;}
function clone(x){return JSON.parse(JSON.stringify(x));}
window.SSMPDAuth={currentAdmin:{id:${JSON.stringify(ME)}}};window.SSMPDToast={show(){},error(){}};
window.SSMPDDb={financeSnapshot:async function(f,t,o){calls.push(['clinic_finance_snapshot',act]);return clone(scoped());},
 client:{rpc:async function(n,a){calls.push([n,act]);
  if(n==='branches_context')return {data:ctx()};
  if(n==='set_active_branch'){if(ROLE!=='super_admin')return {data:null,error:{message:'ليس لديك صلاحية على هذا الفرع'}};act=a.p_branch;return {data:ctx()};}
  if(n==='clinic_finance_open_drawers')return {data:{main_register:act===ZM?null:{id:'sm',name:'الخزينة الرئيسية'},my_main_shift:null,drawers:act===ZM?[]:[{shift_id:'ss2',register:'خزينة استقبال سونو',cashier_id:REC,cashier:'مريم سونو',opened_at:'2026-12-10T08:00:00Z',ended_at:null,cash:1200,pending:null,rejected:false}]}};
  if(n==='clinic_finance_overview')return {data:{generated_at:'2026-12-10T10:00:00Z',today:'2026-12-10',can_review:true,cash_on_hand:{amount:act===ZM?0:5000,registers:act===ZM?0:2,trend7:[0,0,0,0,0,0,0]},today_collections:{amount:act===ZM?0:1200,receipts:act===ZM?0:3,registers:act===ZM?0:1,trend7:[0,0,0,0,0,0,0]},doctor_dues_now:null,pending_requests:{count:act===ZM?0:1,older_than_day:0,amount:act===ZM?0:50},collections_14d:[],needs:act===ZM?[]:[{kind:'shift_review',section:'shifts',count:1,label:'ورديات مستنية مراجعة',detail:'1'}],expenses_month:[]}};
  return {data:null};}}};
document.addEventListener('ssmpd:accounting-active',function(e){badges.push(e.detail.badges||{});});
</script>${['finance/finance-controls', 'finance/finance-treasury', 'finance/ledger-editor', 'finance/accountant-workspace', 'finance/finance-statement-import', 'finance/finance-account-statements', 'finance/finance-labels', 'finance/finance-cash', 'finance/treasury-accordion', 'branch-selector', 'finance/accounting-overview'].map(f => '<script src="/assets/js/' + f + '.js"></script>').join('')}</body></html>`;
(async () => {
  let role = 'super_admin';
  const server = http.createServer((req, res) => { const u = req.url.split('?')[0]; if (u === '/') { res.setHeader('content-type', 'text/html; charset=utf-8'); return res.end(html(role)); } const p = path.join(root, u); if (!p.startsWith(root) || !fs.existsSync(p)) { res.statusCode = 404; return res.end(); } res.setHeader('content-type', p.endsWith('.css') ? 'text/css; charset=utf-8' : 'text/javascript; charset=utf-8'); res.end(fs.readFileSync(p)); });
  await new Promise(r => server.listen(0, r));
  const browser = await chromium.launch(fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium', args: ['--no-sandbox'] } : { args: ['--no-sandbox'] });
  const tick = (p, ms = 250) => p.waitForTimeout(ms);
  try {
    for (const width of [1280, 390]) {
      for (role of ['super_admin', 'accountant']) {
        const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; page.on('pageerror', e => errors.push(e.message));
        await page.goto('http://localhost:' + server.address().port);
        await page.evaluate(() => { SSMPDFinanceCash.render(document.getElementById('root')); SSMPDAccountingOverview.render(document.getElementById('ov'), {}); });
        await tick(page, 400); await page.evaluate(() => SSMPDFinanceCash.navigate('shifts')); await tick(page, 500);
        const text = () => page.evaluate(() => document.getElementById('root').textContent);
        const lastBadges = () => page.evaluate(() => badges[badges.length - 1] || {});
        assert.match(await text(), /خزينة استقبال سونو/, role + ' @' + width + ': Sono shift on screen');
        assert.deepEqual(await lastBadges(), { requests: 1, shifts: 1 }, role + ': Sono badges');
        assert.match(await page.textContent('#ov'), /5,000/, 'overview: Sono cash on hand');
        if (role === 'accountant') {
          assert.match(await page.textContent('#br-top'), /🔒/); assert.equal(await page.$('[data-br-top]'), null, 'no picker for a one-branch person');
          assert.equal((await page.evaluate(() => calls.filter(c => c[0] === 'set_active_branch').length)), 0);
        } else {
          await page.click('[data-br-top]'); await page.waitForSelector('.br-menu'); await page.click('[data-br-menu-x]'); assert.equal(await page.$('.br-menu'), null, '✕ closes the picker');
          const snaps0 = await page.evaluate(() => calls.filter(c => c[0] === 'clinic_finance_snapshot').length), ov0 = await page.evaluate(() => calls.filter(c => c[0] === 'clinic_finance_overview').length);
          await page.click('[data-br-top]'); await page.click('[data-br-pick="' + ZM + '"]'); await tick(page, 700);
          assert.equal(await page.evaluate(() => act), ZM, 'set_active_branch(زمزم)');
          assert.ok(await page.evaluate(n => calls.filter(c => c[0] === 'clinic_finance_snapshot').length > n, snaps0), 'the treasury screen asked the server again');
          assert.ok(await page.evaluate(n => calls.filter(c => c[0] === 'clinic_finance_overview' && c[1] === ZM).length > 0, ov0), 'the overview asked the server again for Zamzam');
          await page.evaluate(() => SSMPDFinanceCash.navigate('shifts')); await tick(page, 500);
          const zt = await text(); assert.doesNotMatch(zt, /خزينة استقبال سونو|مريم سونو|SHIFT-SONO-1/, 'Zamzam: no Sono row on the treasury screen');
          assert.deepEqual(await lastBadges(), {}, 'Zamzam: badges 0');
          assert.doesNotMatch(await page.textContent('#ov'), /5,000/, 'Zamzam: overview no longer shows Sono cash');
          assert.match(await page.textContent('#br-top'), /زمزم/);
          await page.click('[data-br-top]'); await page.click('[data-br-pick=""]'); await tick(page, 700); await page.evaluate(() => SSMPDFinanceCash.navigate('shifts')); await tick(page, 500);
          assert.match(await text(), /خزينة استقبال سونو/, 'back to «كل الفروع»: Sono rows again'); assert.deepEqual(await lastBadges(), { requests: 1, shifts: 1 });
        }
        const size = await page.evaluate(() => ({ w: innerWidth, s: document.documentElement.scrollWidth })); assert(size.s <= size.w + 1, 'no sideways scroll @' + width);
        assert.deepEqual(errors, []); await page.close();
      }
    }
    console.log('PASS finance branch scope A UI 1280/390: SA «all» Sono rows + badges 1/1 → picker (✕ closes) → Zamzam: snapshot + overview asked again, no Sono row, badges 0 → «all» again; Sono accountant locked badge with Sono rows; no overflow, no page errors.');
  } finally { await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });

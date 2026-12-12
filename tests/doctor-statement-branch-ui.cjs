// «حساب كل فرع لوحده» (owner 2026-12-09; migration 20261210140000): the doctor statement and «صرف مستحقات بالفواتير» follow the top-bar branch.
// Real Chromium, REAL db.js (fake Supabase client), branch-selector.js, finance-cash.js modal, finance-doctors.js and finance-doctor-dues.js, at 1280 and 390:
//   - the financial manager (sees all): «كل الفروع» → the 4-arg RPC with p_branch = null; picking «زمزم» in the top bar reloads the open statement with
//     p_branch = Zamzam (only Zamzam's money), the branch name is shown; the dues window reopens for the picked branch; ✕ closes each window;
//   - a branch-scoped accountant: a locked «حدائق الأهرام» badge, the statement asks for Sono only;
//   - before the migration is live (4-arg RPC missing, PGRST202) the same 3-arg call as before.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) for (const role of ['financial_manager', 'accountant']) {
      const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
      page.on('pageerror', e => errors.push(e.message));
      await page.route('https://sb.test/', r => r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><header class="topbar"><div class="topbar-tools"></div></header><main id="view-container"></main></body></html>' }));
      await page.route('**/*.woff2', r => { const f = 'assets/fonts/' + path.basename(new URL(r.request().url()).pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: 'font/woff2' }) : r.abort(); });
      await page.goto('https://sb.test/');
      for (const f of ['styles', 'finance-cash', 'finance-doctor-dues', 'dashboard-theme']) await page.addStyleTag({ content: fs.readFileSync('assets/css/' + f + '.css', 'utf8') });
      await page.evaluate(({ role, SONO, ZM }) => {
        window.calls = []; window.missing4 = false;
        const fm = role === 'financial_manager', all = [{ id: SONO, name_ar: 'حدائق الأهرام', is_default: true }, { id: ZM, name_ar: 'زمزم', is_default: false }];
        let active = fm ? null : SONO;
        const ctx = () => ({ branches: fm ? all : [all[0]], active_branch_id: active, can_switch: fm, sees_all: fm, can_report: false, company: {} });
        const bal = b => b === ZM ? 500 : b === SONO ? 1100 : 1600;
        const client = { rpc: async (n, a) => {
            calls.push([n, a || {}]);
            if (n === 'branches_context') return { data: ctx(), error: null };
            if (n === 'set_active_branch') { active = a.p_branch; return { data: ctx(), error: null }; }
            if (/^clinic_finance_doctor_(statement|statement_detail|dues)$/.test(n) && 'p_branch' in a && window.missing4) return { data: null, error: { code: 'PGRST202', message: 'Could not find the function public.' + n } };
            const b = 'p_branch' in a ? a.p_branch : (fm ? null : SONO);
            if (n === 'clinic_finance_doctor_dues') {
              if (window.duesForStatement !== true && !window.wantDues) return { data: null, error: { code: 'XX', message: 'use the statement' } };
              return { data: { invoices: [{ invoice_id: 'i-' + (b || 'all'), reference: 'RX-' + bal(b), patient_ref: 'م', date: '2026-12-01', fee: bal(b), net: bal(b), collected: bal(b), dues_status: 'payable', selectable: true, lines: [{ service_name: 'كشف' }] }],
                dues: { payable_total: bal(b), waiting_total: 0, available_now: bal(b) } }, error: null };
            }
            if (n === 'clinic_finance_doctor_statement_detail' || n === 'clinic_finance_doctor_statement')
              return { data: { summary: { accrued: 0, payable_invoices: 0, pending: 0, paid_out: 0, balance: bal(b), available_to_pay: bal(b), other_credits: bal(b) }, invoices: [], uncovered: [], has_active_contract: true }, error: null };
            return { data: [], error: null };
          }, from: () => ({ select() { return this; }, eq() { return this; }, then(ok) { return Promise.resolve({ data: [], error: null }).then(ok); } }),
          functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {}, auth: { onAuthStateChange() { return { data: { subscription: { unsubscribe() {} } } }; }, getSession: async () => ({ data: { session: null } }) } };
        window.__client = client;
        window.supabase = { createClient: () => client };
        window.SSMPD_CONFIG = { supabase: { url: 'https://x.test', anonKey: 'k' } };
        window.SSMPDAuth = { currentAdmin: { id: 'A1', name: 'موظف', role, roles: [role], active: true } };
      }, { role, SONO, ZM });
      await page.addScriptTag({ path: 'assets/js/db.js' });
      await page.evaluate(() => { window.SSMPDDb.client = window.__client; });
      for (const f of ['branch-selector', 'finance/finance-cash', 'finance/finance-controls', 'finance/finance-doctors', 'finance/finance-doctor-dues']) await page.addScriptTag({ path: 'assets/js/' + f + '.js' });
      await page.evaluate(() => window.SSMPDBranches.load(true).then(() => window.SSMPDBranches.topPicker()));
      const data = { today: '2026-12-10', can_create: true, can_review: true, active_shifts: [{ id: 'sh1', register_name: 'الخزنة' }], doctor_contracts: [{ doctor_key: 'EMP-1', doctor_name: 'د. واحد', status: 'active' }], doctor_allocations: [], invoices: [], doctor_payouts: [], doctor_balances: [] };
      const lastCall = n => page.evaluate(n => { const c = window.calls.filter(x => x[0] === n); return c.length ? c[c.length - 1][1] : null; }, n);
      const openStmt = () => page.evaluate(d => window.SSMPDFinanceControls.act('doctor-statement', 'EMP-1', d, window.SSMPDFinanceCash.helpers), data);
      const body = () => page.locator('.fc-modal form').innerText();
      const flat = s => s.replace(/[,٬]/g, '');
      const pick = v => page.evaluate(v => { document.querySelector('[data-br-top]').click(); document.querySelector('.br-menu [data-br-pick="' + v + '"]').click(); }, v);
      const noOverflow = async tag => { const o = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth); assert(o <= 1, 'no sideways page scroll @' + width + ' ' + tag + ' ' + o); };

      await openStmt(); await page.waitForSelector('.fc-modal [data-stmt-branch]');
      const first = await lastCall('clinic_finance_doctor_statement_detail');
      if (role === 'financial_manager') {
        assert.equal(first.p_branch, null, 'FM on «كل الفروع» asks for every branch');
        assert.match(await body(), /الفرع: كل الفروع/); assert(flat(await body()).includes('1600.00'), 'all branches balance');
        await noOverflow('statement all');
        // the branch changes while the statement is open (the window's backdrop covers the top bar, so the change is clicked from script) → it reloads for Zamzam only
        await pick(ZM);
        await page.waitForFunction(() => /زمزم/.test((document.querySelector('.fc-modal [data-stmt-branch]') || {}).textContent || ''));
        assert.equal((await lastCall('clinic_finance_doctor_statement_detail')).p_branch, ZM, 'reloaded with p_branch = Zamzam');
        const zt = flat(await body()); assert(zt.includes('500.00') && !zt.includes('1600.00'), 'only Zamzam money: ' + zt.slice(0, 200));
        assert.match(await page.locator('[data-br-top]').innerText(), /زمزم/);
        await noOverflow('statement zamzam');
        // ✕ closes the statement
        await page.locator('.fc-modal .modal-close').click(); assert.equal(await page.locator('.fc-modal').count(), 0, '✕ closes the statement');
        // the normal way: with no window open, pick «كل الفروع» then Zamzam in the top bar (real clicks, ✕ of the menu too), open the statement again
        await page.locator('[data-br-top]').click(); await page.locator('.br-menu [data-br-menu-x]').click(); assert.equal(await page.locator('.br-menu').count(), 0, 'menu ✕ closes');
        await page.locator('[data-br-top]').click(); await page.locator('.br-menu [data-br-pick="' + ZM + '"]').click();
        await page.waitForFunction(() => !document.querySelector('.br-menu'));
        await openStmt(); await page.waitForSelector('.fc-modal [data-stmt-branch]');
        assert.equal((await lastCall('clinic_finance_doctor_statement_detail')).p_branch, ZM); assert.match(await body(), /الفرع: زمزم/);
        await page.locator('.fc-modal .modal-close').click();
        // the dues window follows the branch too and reopens when the branch changes
        await page.evaluate(() => { window.wantDues = true; });
        await page.evaluate(d => window.SSMPDFinanceControls.act('doctor-dues', 'EMP-1', d, window.SSMPDFinanceCash.helpers), data);
        await page.waitForSelector('.fc-dues-modal [data-dues-row]');
        assert.equal((await lastCall('clinic_finance_doctor_dues')).p_branch, ZM, 'dues for Zamzam');
        assert.match(await page.locator('.fc-dues-modal [data-stmt-branch]').innerText(), /زمزم/);
        await pick('');
        await page.waitForFunction(() => /كل الفروع/.test((document.querySelector('.fc-dues-modal [data-stmt-branch]') || {}).textContent || ''));
        assert.equal((await lastCall('clinic_finance_doctor_dues')).p_branch, null, 'dues reopened for every branch');
        assert.equal(await page.locator('.fc-modal').count(), 1, 'one window');
        await noOverflow('dues');
        await page.locator('.fc-modal .modal-close').click(); assert.equal(await page.locator('.fc-modal').count(), 0, '✕ closes the dues window');
        await page.evaluate(() => { window.wantDues = false; });
        // before the migration is live: the 4-arg RPC is missing → the old 3-arg call
        await page.evaluate(() => { window.missing4 = true; window.calls = []; });
        await openStmt(); await page.waitForSelector('.fc-modal [data-stmt-branch]');
        const det = await page.evaluate(() => window.calls.filter(x => x[0] === 'clinic_finance_doctor_statement_detail').map(x => 'p_branch' in x[1]));
        assert.deepEqual(det, [true, false], 'retried without p_branch'); assert(flat(await body()).includes('1600.00'));
        await page.locator('.fc-modal .modal-close').click();
      } else {
        assert.equal(first.p_branch, SONO, 'a branch-scoped accountant asks for their branch');
        assert.equal(await page.locator('[data-br-top-lock]').count(), 1, 'locked badge, no picker'); assert.equal(await page.locator('[data-br-top]').count(), 0);
        assert.match(await body(), /الفرع: حدائق الأهرام/); assert(flat(await body()).includes('1100.00'));
        await noOverflow('accountant statement');
        await page.locator('.fc-modal .modal-close').click(); assert.equal(await page.locator('.fc-modal').count(), 0, '✕ closes the statement');
      }
      if (process.env.DBPB_QA) await page.screenshot({ path: process.env.DBPB_QA + '/stmt-' + role + '-' + width + '.png' });
      assert.deepEqual(errors, [], 'no page errors'); await page.close();
    }
    console.log('PASS doctor statement per branch UI: FM all → Zamzam reloads with p_branch, dues window follows the branch, scoped accountant locked to Sono, ✕ closes, 3-arg fallback, 1280/390.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });

// Real browser + real accounting shell + the real supplier screens, with the RPCs answered by PGlite (tests/fixtures/supplier-page.cjs). Shared by the two DOM tests.
const fs = require('fs'), path = require('path'), root = path.join(__dirname, '..', '..');
const { U } = require('./supplier-invoices.cjs');
const TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' };
const JS = ['lazy-load', 'back-nav', 'money-format', 'latin-digits', 'swnw-print', 'reception/reception-minicards', 'finance/finance-labels', 'finance/finance-controls', 'finance/finance-doctors', 'finance/finance-suppliers', 'finance/finance-supplier-invoices', 'finance/finance-supplier-pay',
  'finance/finance-supplier-return', 'finance/finance-bank', 'finance/finance-business', 'finance/finance-reports', 'finance/finance-advances', 'finance/finance-treasury', 'finance/entity-claims-print', 'finance/entity-claims', 'inventory/inventory-direct-invoice', 'finance/finance-cash', 'finance/accounting-shell', 'finance/render-accounting'];
const CSS = ['styles', 'inventory', 'finance-cash', 'finance-section-template', 'accounts-cards', 'accounting-shell', 'back-nav', 'reception-minicards', 'entity-claims'];
// opts: store (the real store screen and the type-to-search lists too), width, me (admin id), role, set (extra session settings), extra (page script run before the screens)
async function open(browser, db, opts) {
  const page = await browser.newPage({ viewport: { width: opts.width, height: opts.width < 861 ? 844 : 900 }, deviceScaleFactor: opts.scale || 1 }), errors = [], calls = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', r => {
    const u = new URL(r.request().url()); if (u.host !== 'sp.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.filter(f => fs.existsSync(path.join(root, 'assets/css', f + '.css'))).map(f => '<link rel="stylesheet" href="assets/css/' + f + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px"><div id="root"></div></main></body></html>' });
    const f = path.join(root, u.pathname); return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' });
  });
  let line = Promise.resolve();   // one connection: one call at a time
  await page.exposeFunction('__rpc', (fn, a) => (line = line.then(async () => {
    calls.push(fn + ':' + (a.p_action || ''));
    try {
      await db.exec(`set t.me='${opts.me}';${opts.set || ''}`); const ks = Object.keys(a);
      const v = (await db.query(`select public.${fn}(${ks.map((k, i) => k + '=>$' + (i + 1) + (k === 'p' || k === 'p_payload' ? '::jsonb' : '')).join(',')}) v`, ks.map(k => a[k] && typeof a[k] === 'object' ? JSON.stringify(a[k]) : a[k]))).rows[0].v;
      return JSON.parse(JSON.stringify({ data: v }));
    } catch (e) { await db.exec('rollback').catch(() => {}); return { error: { message: e.message } }; }
  })));
  await page.exposeFunction('__put', (name) => (line = line.then(async () => { await db.exec(`set t.me='${opts.me}';set role authenticated`); try { await db.query(`insert into storage.objects(bucket_id,name) values('payment-proofs',$1) returning id`, [name]); return {}; } catch (e) { return { error: { message: e.message } }; } finally { await db.exec('reset role'); } })));
  const sups = (await db.query(`select id,name,clinic_finance.supplier_balance(id) balance from public.inventory_suppliers where active order by name`)).rows.map(s => ({ ...s, balance: Number(s.balance) }));
  const snap = { can_create: opts.role !== 'viewer', can_review: ['financial_manager', 'super_admin'].includes(opts.role), can_receive: true, me: opts.me, closed_through: null, registers: [], shifts: [], active_shifts: [{ id: U(600), register_name: 'خزينة تجربة' }], invoices: [], payments: [], requests: [], trial: [], entries: [], audit: [], disbursements: [],
    suppliers: sups, supplier_actions: [], supplier_invoices: [], purchase_orders: [], stock_receipts: [], stock_sales: [], doctor_contracts: [], employment_contracts: [], insurance_claims: [], insurance_actions: [], insurance_aging: [], claim_tracking: [] };
  await page.goto('https://sp.test/');
  await page.evaluate(({ snap, me, role }) => {
    window.SSMPDAuth = { currentAdmin: { id: me, role } }; window.SSMPDRoles = { canSeeTab: () => true, canModuleAction: () => true }; window.toasts = []; window.SSMPDToast = { show: (t, k) => window.toasts.push([k, t]) }; window.printed = []; window.opened = [];
    window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}), storage: { from: () => ({ upload: n => window.__put(n), createSignedUrl: p => Promise.resolve({ data: { signedUrl: 'https://sp.test/file?' + p } }) }) } }, financeSnapshot: async () => JSON.parse(JSON.stringify(snap)),
      financeSupplierCommand: (a, p, t) => window.__rpc('clinic_finance_supplier_command', { p_action: a, p_payload: p, p_token: t }).then(r => { if (r.error) throw Error(r.error.message); return r.data; }), listPricingSupplies: async () => ({ data: [] }), listPricingServices: async () => ({ data: [] }), listPricingPackages: async () => ({ data: [] }) };
    window.SSMPDRenderInventory = { go() {}, group() { return 'overview'; }, render(el) { el.innerHTML = '<div></div>'; } };
    window.open = u => { window.opened.push(u); return { document: { body: {}, write() {} }, close() {}, location: { set href(v) { window.opened.push(v); } } }; };
  }, { snap, me: opts.me, role: opts.role });
  for (const f of JS.concat(opts.store ? ['select-search', 'inventory/inventory-batch-dates', 'inventory/inventory-tracking', 'inventory/inventory-workspace', 'inventory/render-inventory'] : [])) await page.addScriptTag({ url: 'https://sp.test/assets/js/' + f + '.js' });
  await page.evaluate(() => { window.SSMPDPrint.open = h => window.printed.push(h); window.SSMPDBackNav.record('accounting'); window.SSMPDRenderAccounting.render(document.getElementById('root')); });
  await page.waitForSelector('.acs [data-acs-go]', { state: 'attached' });
  const go = async id => { if (opts.width < 861) { await page.click('[data-acs-open]'); await page.waitForTimeout(450); } await page.click('[data-acs-go="' + id + '"]'); };
  return { page, errors, calls, go };
}
module.exports = { open };

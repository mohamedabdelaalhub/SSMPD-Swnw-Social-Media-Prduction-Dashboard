// «الفروع في الموارد البشرية والمستخدمين» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone
// screen with numbered call-outs, docs/guides/README.md). The REAL screens at 390 × 844, scale 2, with every stylesheet of index.html:
//   * HR «ملف موظف أو طبيب» (workforce-prices.js + hr-new-employee-branch.js) — the owner (every branch) and a Sono-only HR manager;
//   * «المستخدمون والصلاحيات» (render-admin.js + admin-users-branches.js) — the owner.
// Fake server answering like hr_new_employee_branches / admin_users_branches (migration 20261210600000). Test data only: fake names
// («موظف تجربة 1»), no patient, no live database. Writes <name>.png into .guide-out/hr-branches-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/hr-branches-guide-v1/shots.cjs
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'hr-branches-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const W = 390, H = 844, DPR = 2, failed = [];
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const BR = [{ id: SONO, name: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name: 'زمزم' }, { id: GR, name: 'إدارة المجموعة' }];
function css() { const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8'); return [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]); }
async function shot(page, name, marks, fn) {
  try {
    if (fn) await fn();
    await page.waitForTimeout(300); await mark(page, marks || []);
    const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.sel), marks || []);
    if (miss.length) throw new Error('no element for ' + miss.join(' | '));
    await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
  } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); }
}
async function open(browser, host, body) {
  const page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: DPR, isMobile: true, hasTouch: true, timezoneId: 'Africa/Cairo', locale: 'ar-EG' }), errors = [];
  page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => d.accept().catch(() => {}));
  await page.route('https://' + host + '/**', r => { const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>' + body + '</body></html>' });
    const f = path.join(ROOT, decodeURIComponent(u.pathname)); if (f.startsWith(path.join(ROOT, 'assets') + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); return r.fulfill({ status: 404, body: '' }); });
  await page.goto('https://' + host + '/');
  for (const c of css()) await page.addStyleTag({ url: '/' + c });
  page.errors = errors; return page;
}
async function hr(browser, who) {
  const page = await open(browser, 'ghrb.test', '<main id="view-container" style="padding:12px"></main>');
  const people = [1, 2, 3].map(i => ({ id: 'p' + i, admin_id: 'a' + i, full_name: 'موظف تجربة ' + i, code: 'EMP-00010' + i, kind: 'employee', department: 'الاستقبال', status: 'active', revision: 1, leave_balance: 5 }));
  const nb = who === 'owner' ? { can_pick: true, branches: BR, default_branch_id: SONO } : { can_pick: true, branches: [BR[0]], default_branch_id: SONO };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'me',name:'تجربة',role:${JSON.stringify(who === 'owner' ? 'super_admin' : 'reception')},has_hr_access:true}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};
    window.HRD={can_manage:true,people:${JSON.stringify(people)},requests:[],attendance:[],documents:[],accounts:[],doctor_keys:[],employee_keys:[]};window.NB=${JSON.stringify(nb)};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{
      if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_new_employee_branches')return {data:NB};
      if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
      return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};` });
  for (const f of ['latin-digits', 'roles', 'hr/workforce-prices', 'hr/hr-new-employee-branch', 'hr/hr-navigation']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
  await page.waitForTimeout(1000);
  await page.evaluate(() => { const g = document.querySelector('[data-hr-group="people"]'); if (g) g.click(); const o = document.querySelector('[data-hr-open="people"]'); if (o) o.click(); });
  await page.waitForTimeout(400);
  if (who === 'owner') await shot(page, 'hr-new-button', [{ sel: '[data-wp=new]', n: 1 }], async () => { await page.locator('[data-wp=new]').first().evaluate(e => e.scrollIntoView({ block: 'center' })); });
  await page.locator('[data-wp=new]').first().evaluate(b => b.click()); await page.waitForSelector('.wp-modal form [data-hr-newbranch]:not([hidden])', { state: 'attached' });
  await page.fill('.wp-modal [name=full_name]', 'موظف تجربة جديد');
  await page.locator('.wp-modal [name=account_mode]').evaluate(el => { el.value = 'none'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  if (who === 'owner') await page.locator('.wp-modal select[name=branch_pick]').evaluate(el => { el.value = 'b0000000-0000-4000-8000-000000000002'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  const sel = '.wp-modal [data-hr-newbranch]';
  await page.click('.wp-modal [data-step="1"]'); await page.waitForTimeout(200);
  await shot(page, who === 'owner' ? 'hr-new-branch' : 'hr-new-branch-locked', [{ sel, n: who === 'owner' ? 2 : 1, pad: 2 }],
    async () => { await page.locator(sel).evaluate(e => e.scrollIntoView({ block: 'center' })); });
  if (page.errors.length) console.log(who, 'errors', page.errors.slice(0, 5));
  await page.close();
}
async function users(browser) {
  const page = await open(browser, 'gusr.test', '<main id="view-container" style="padding:12px"></main>');
  const admins = [['a-o', 'مالك تجربة', 'super_admin'], ['a-f', 'مدير مالي تجربة', 'financial_manager'], ['a-1', 'موظف تجربة 1', 'reception'], ['a-2', 'موظف تجربة 2', 'reception'], ['a-3', 'موظف تجربة 3', 'nursing'], ['a-4', 'موظف تجربة 4', 'reception']]
    .map(([id, name, role], i) => ({ id, name, email: 'user' + (i + 1) + '@example.invalid', role, active: true, user_id: 'u' + i, extra_roles: [] }));
  const ans = { default_branch_id: SONO, branches: BR, rows: [
    { admin_id: 'a-o', branch_ids: [SONO], sees_all: true }, { admin_id: 'a-f', branch_ids: [SONO], sees_all: true },
    { admin_id: 'a-1', branch_ids: [SONO], person_branch_id: SONO }, { admin_id: 'a-2', branch_ids: [ZM], explicit: true, person_branch_id: ZM },
    { admin_id: 'a-3', branch_ids: [SONO], person_branch_id: ZM }, { admin_id: 'a-4', branch_ids: [ZM], explicit: true }] };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'a-o',name:'مالك تجربة',role:'super_admin'}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};window.ADM=${JSON.stringify(admins)};window.ANS=${JSON.stringify(ans)};
    window.SSMPDDb={listAdmins:async()=>ADM.map(a=>Object.assign({},a)),getAppSettings:async()=>({}),listBrandLogos:async()=>[],client:{rpc:async(fn)=>fn==='admin_users_branches'?{data:ANS}:{data:null}}};` });
  for (const f of ['latin-digits', 'roles', 'render-admin', 'management/admin-workspace', 'admin-users-branches']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { try { localStorage.removeItem('ssmpd-admin-users-branch'); } catch (e) {} SSMPDRenderAdmin.render(document.querySelector('main')); });
  await page.waitForSelector('[data-admin-view=users]'); await page.waitForTimeout(300);
  await shot(page, 'users-open', [{ sel: '[data-admin-view=users]', n: 1 }], async () => { await page.locator('[data-admin-view=users]').evaluate(e => e.scrollIntoView({ block: 'center' })); });
  await page.click('[data-admin-view=users]'); await page.waitForSelector('[data-aub-bar]'); await page.waitForTimeout(400);
  const bar = '[data-aub-bar]', up = async () => { await page.locator(bar).evaluate(e => e.scrollIntoView({ block: 'start' })); await page.evaluate(() => scrollBy(0, -150)); };
  await shot(page, 'users-bar', [{ sel: '[data-aub-branch=""]', n: 2 }, { sel: `[data-aub-branch="${ZM}"]`, n: 3 }], up);
  await page.click(`[data-aub-branch="${ZM}"]`);
  await shot(page, 'users-zamzam', [{ sel: `[data-aub-branch="${ZM}"]`, n: 1 }, { sel: '.aw-person-card[data-select-person="a-2"] [data-aub-tag]', n: 2 }], up);
  await page.click(`[data-aub-branch="${SONO}"]`);
  await shot(page, 'users-warn', [{ sel: '[data-aub-warn]', n: 1 }], async () => { await page.locator('[data-aub-warn]').evaluate(e => e.scrollIntoView({ block: 'center' })); });
  if (page.errors.length) console.log('users errors', page.errors.slice(0, 5));
  await page.close();
}
(async () => {
  const exe = fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  await hr(browser, 'owner'); await hr(browser, 'hr'); await users(browser);
  await browser.close();
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})();

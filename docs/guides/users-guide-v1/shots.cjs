// «دليل المستخدمين والصلاحيات» — real phone screenshots for the guide (owner rule 2026-12-09: every guide has the phone screen with
// numbered call-outs, docs/guides/README.md). The REAL screens at 390 × 844, scale 2, with every stylesheet of index.html:
//   * «لوحة التحكم ← المستخدمون والصلاحيات» (render-admin.js + management/admin-workspace.js + admin-users-branches.js, plus the
//     «صلاحيات الأقسام» modal of finance/finance-permissions.js and the «طلب المستلزمات» modal of inventory/inventory-supplies.js) — the owner;
//   * HR «ملف موظف أو طبيب» → «حساب الدخول» (hr/workforce-prices.js + hr/hr-navigation.js) — the owner.
// Same harness as docs/guides/hr-branches-guide-v1/shots.cjs (page.route on a fake host, fake SSMPDDb answering like listAdmins /
// admin_users_branches / hr_workspace / inventory_supply_permissions / listModulePermissions). Test data only: fake names
// («موظف تجربة 1»), example.invalid e-mails, no password, no invite link, no patient, no network, no live database.
// Writes <name>.png into .guide-out/users-src/shots/ (git-ignored).
// Run from the repo root: node docs/guides/users-guide-v1/shots.cjs   (PW_CHROMIUM=/path/to/chrome if playwright has no browser)
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
let chromium; try { ({ chromium } = require('playwright')); } catch (e) { ({ chromium } = require('/opt/node-tools/node_modules/playwright')); }
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'users-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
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
const center = (page, sel) => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
const top = (page, sel) => page.locator(sel).first().evaluate(e => { e.scrollIntoView({ block: 'start' }); scrollBy(0, -90); });
const closeModals = page => page.evaluate(() => document.querySelectorAll('.modal-backdrop').forEach(m => m.remove()));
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

// ── «لوحة التحكم ← المستخدمون والصلاحيات» (the owner)
async function users(browser) {
  const page = await open(browser, 'gusers.test', '<main id="view-container" style="padding:12px"></main>');
  const mk = (id, name, role, n, extra) => Object.assign({ id, name, email: 'user' + n + '@example.invalid', role, active: true, user_id: 'u' + n, extra_roles: [], created_at: '2026-12-0' + (n % 9 + 1) + 'T08:00:00Z' }, extra || {});
  const admins = [
    mk('a-o', 'مالك تجربة', 'super_admin', 1),
    mk('a-1', 'موظف تجربة 1', 'reception', 2, { has_archive_reception_access: true }),
    mk('a-2', 'موظف تجربة 2', 'customer_service', 3, { extra_roles: ['reception'] }),
    mk('a-3', 'موظف تجربة 3', 'nursing', 4, { has_archive_access: true }),
    mk('a-5', 'محاسب تجربة', 'accountant', 5),
    mk('a-6', 'موظف تجربة 6', 'reception', 6, { user_id: null }),
    mk('a-8', 'موظف تجربة 8', 'designer', 8, { active: false }),
  ];
  const ans = { default_branch_id: SONO, branches: BR, rows: [
    { admin_id: 'a-o', branch_ids: [SONO], sees_all: true }, { admin_id: 'a-1', branch_ids: [SONO], person_branch_id: SONO },
    { admin_id: 'a-2', branch_ids: [ZM], explicit: true, person_branch_id: ZM }, { admin_id: 'a-3', branch_ids: [SONO], person_branch_id: SONO },
    { admin_id: 'a-5', branch_ids: [SONO] }, { admin_id: 'a-6', branch_ids: [SONO] }, { admin_id: 'a-8', branch_ids: [SONO] }] };
  const supply = { locations: [{ id: 'l1', name: 'المخزن الرئيسي المركزي', enabled: false }, { id: 'l2', name: 'التمريض', enabled: true }, { id: 'l3', name: 'الثلاجة', enabled: false }] };
  const modperm = [{ module_key: 'accounting', can_view: true, can_create: true, can_update: false, can_delete: false }];
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'a-o',name:'مالك تجربة',role:'super_admin',roles:['super_admin']}};window.SSMPDToast={show(){},error(){},success(){}};window.SSMPD_CONFIG={};
    window.ADM=${JSON.stringify(admins)};window.ANS=${JSON.stringify(ans)};window.SUP=${JSON.stringify(supply)};window.MODP=${JSON.stringify(modperm)};
    window.SSMPDDb={listAdmins:async()=>ADM.map(a=>Object.assign({},a,{extra_roles:(a.extra_roles||[]).slice(),roles:[a.role].concat(a.extra_roles||[])})),getAppSettings:async()=>({}),listBrandLogos:async()=>[],
      inviteAdmin:async(email,name,role)=>{ADM.push({id:'a-7',name:name,email:email,role:role,active:true,user_id:null,extra_roles:[],created_at:'2026-12-16T08:00:00Z'});},
      updateAdmin:async(id,patch)=>{Object.assign(ADM.find(a=>a.id===id),patch);},deleteAdmin:async()=>{},adminSetUserPassword:async()=>{},
      addAdminExtraRole:async(id,role)=>{ADM.find(a=>a.id===id).extra_roles.push(role);},removeAdminExtraRole:async(id,role)=>{var a=ADM.find(x=>x.id===id);a.extra_roles=a.extra_roles.filter(r=>r!==role);},
      listModulePermissions:async()=>MODP,saveModulePermissions:async()=>{},
      client:{rpc:async(fn)=>fn==='admin_users_branches'?{data:ANS}:fn==='inventory_supply_permissions'?{data:SUP}:{data:null}}};` });
  for (const f of ['latin-digits', 'roles', 'render-admin', 'management/admin-workspace', 'admin-users-branches', 'finance/finance-permissions', 'inventory/inventory-supplies'])
    await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => { try { localStorage.removeItem('ssmpd-admin-users-branch'); } catch (e) {} SSMPDRenderAdmin.render(document.querySelector('main')); });
  await page.waitForSelector('[data-admin-view=users]'); await page.waitForTimeout(300);
  const P = id => `[data-admin-person="${id}"]`;

  // 1. getting in: the control-panel home
  await shot(page, 'home', [{ sel: '[data-admin-view=users]', n: 1 }, { sel: '.aw-stats', n: 2, pad: 2 }], () => center(page, '[data-admin-view=users]'));
  await page.click('[data-admin-view=users]'); await page.waitForSelector('[data-select-person="a-1"]'); await page.waitForTimeout(500);
  await shot(page, 'users-list', [{ sel: '.aw-user-tools input[type=search]', n: 1 }, { sel: '.aw-user-tools select', n: 2 }, { sel: '[aria-controls=admin-add-user]', n: 3 }, { sel: '[data-select-person="a-1"]', n: 4 }],
    () => top(page, '.aw-user-tools'));

  // 2. new user
  await page.click('[aria-controls=admin-add-user]'); await page.waitForTimeout(200);
  await page.fill('#new-email', 'user7@example.invalid'); await page.fill('#new-name', 'موظف تجربة 7'); await page.selectOption('#new-role', 'reception');
  await shot(page, 'add-form', [{ sel: '#new-email', n: 1 }, { sel: '#new-name', n: 2 }, { sel: '#new-role', n: 3 }, { sel: '#add-admin-btn', n: 4 }], () => top(page, '#admin-add-user'));
  await page.click('#add-admin-btn'); await page.waitForSelector('[data-select-person="a-7"]'); await page.waitForTimeout(500);
  await page.click('[aria-controls=admin-add-user]').catch(() => {}); // fold the form again
  await page.selectOption('.aw-user-tools select', 'pending'); await page.waitForTimeout(200);
  await shot(page, 'add-pending', [{ sel: '.aw-user-tools select', n: 1 }, { sel: '[data-select-person="a-7"]', n: 2 }], () => top(page, '.aw-user-tools'));
  await page.selectOption('.aw-user-tools select', 'all'); await page.waitForTimeout(200);

  // 3. one employee: header, primary role, extra roles
  await page.click('[data-select-person="a-1"]'); await page.waitForSelector(P('a-1') + ' .aw2-state'); await page.waitForTimeout(300);
  await shot(page, 'person-open', [{ sel: P('a-1') + ' .aw2-state', n: 1 }, { sel: P('a-1') + ' .aw2-sum', n: 2 }, { sel: P('a-1') + ' .aw-person-head .btn', n: 3 }], () => top(page, P('a-1')));
  await shot(page, 'person-role', [{ sel: P('a-1') + ' select[data-role]', n: 1 }], () => center(page, P('a-1') + ' select[data-role]'));
  await shot(page, 'person-extra', [{ sel: P('a-1') + ' .aw2-col > .aw2-card:nth-child(2) .aw2-ch', n: 1 }, { sel: P('a-1') + ' label.aw2-chip:has([data-extra-role-value=customer_service])', n: 2 }],
    () => top(page, P('a-1') + ' .aw2-col > .aw2-card:nth-child(2)'));

  // 4. special permissions (switch rows)
  const row = (id, attr) => P(id) + ` .aw2-row:has([${attr}])`;
  await shot(page, 'perms-admin', [{ sel: row('a-1', 'data-workforce-key=has_hr_access'), n: 1 }, { sel: row('a-1', 'data-workforce-key=has_price_lists_access'), n: 2 }, { sel: row('a-1', 'data-workforce-key=can_approve_doctor_payouts'), n: 3 }],
    () => top(page, P('a-1') + ' .aw2-perms'));
  await shot(page, 'perms-archive', [{ sel: row('a-1', 'data-archive'), n: 1 }, { sel: row('a-1', 'data-archive-view-only'), n: 2 }, { sel: row('a-1', 'data-archive-review'), n: 3 }, { sel: row('a-1', 'data-verification-access'), n: 4 }],
    () => center(page, row('a-1', 'data-archive-view-only')));
  await shot(page, 'perms-more', [{ sel: row('a-1', 'data-archive-reception'), n: 1 }, { sel: row('a-1', 'data-delete-leads'), n: 2 }, { sel: row('a-1', 'data-delete-nutrition-visits'), n: 3 }],
    () => center(page, row('a-1', 'data-delete-nutrition-visits')));

  // 5. account actions — on the accountant (the only kind with «صلاحيات الأقسام»)
  await page.click('[data-select-person="a-5"]'); await page.waitForSelector(P('a-5') + ' [data-finance-permissions]'); await page.waitForTimeout(300);
  await shot(page, 'person-actions', [{ sel: P('a-5') + ' [data-finance-permissions]', n: 1 }, { sel: P('a-5') + ' [data-supply-permissions]', n: 2 }, { sel: P('a-5') + ' [data-set-pass]', n: 3 }, { sel: P('a-5') + ' .aw2-danger-zone', n: 4 }],
    () => center(page, P('a-5') + ' .aw2-actions'));
  await page.click(P('a-5') + ' [data-finance-permissions]'); await page.waitForSelector('[data-permission-module=accounting]'); await page.waitForTimeout(300);
  await shot(page, 'finance-perms', [{ sel: '[data-permission-module=accounting]', n: 1 }, { sel: '[data-permission-module=accounting] [data-permission-action=view]', n: 2, pad: 6 }, { sel: '[data-permission-save]', n: 3 }]);
  await page.evaluate(() => document.querySelectorAll('.modal-backdrop').forEach(m => m.remove()));
  await page.click(P('a-5') + ' [data-supply-permissions]'); await page.waitForSelector('[data-supply-location]'); await page.waitForTimeout(300);
  await shot(page, 'supply-perms', [{ sel: '.inv-modal .inv-form', n: 1, pad: 2 }, { sel: '.inv-modal [data-save]', n: 2 }]);
  await closeModals(page);
  await page.click(P('a-5') + ' [data-set-pass]'); await page.waitForSelector('#sp-pass1'); await page.waitForTimeout(200);
  await shot(page, 'set-password', [{ sel: '#sp-pass1', n: 1 }, { sel: '#sp-pass2', n: 2 }, { sel: '#sp-save', n: 3 }]); // left empty on purpose: never a password in the pictures
  await closeModals(page);

  // 6. stop / start an account (the state switch runs the original «إيقاف» action) — on موظف تجربة 1
  await page.click('[data-select-person="a-1"]'); await page.waitForSelector(P('a-1') + ':not([hidden]) .aw2-state');
  await page.click(P('a-1') + ' .aw2-state'); await page.waitForTimeout(800);
  await page.waitForSelector(P('a-1') + ':not([hidden]) .aw2-state[aria-pressed=false]');
  await page.fill('.aw-user-tools input[type=search]', 'تجربة 1'); await page.waitForTimeout(200); // one card left, its details right under it
  await shot(page, 'deactivate', [{ sel: P('a-1') + ' .aw2-state', n: 1 }, { sel: '[data-select-person="a-1"] .aw-person-state', n: 2 }], () => top(page, '[data-select-person="a-1"]'));
  if (page.errors.length) console.log('users errors', page.errors.slice(0, 5));
  await page.close();
}

// ── HR «ملف موظف أو طبيب» → «حساب الدخول» (the owner)
async function hr(browser) {
  const page = await open(browser, 'gusershr.test', '<main id="view-container" style="padding:12px"></main>');
  const people = [1, 2, 3].map(i => ({ id: 'p' + i, admin_id: 'a-' + i, full_name: 'زميل تجربة ' + i, code: 'EMP-00010' + i, kind: 'employee', department: 'الاستقبال', status: 'active', revision: 1, leave_balance: 5 }));
  const accounts = [{ id: 'a-6', name: 'موظف تجربة 6' }, { id: 'a-9', name: 'موظف تجربة 9' }].concat(people.map(p => ({ id: p.admin_id, name: p.full_name })));
  const nb = { can_pick: true, branches: BR, default_branch_id: SONO };
  await page.addScriptTag({ content: `window.SSMPDAuth={currentAdmin:{id:'a-o',name:'مالك تجربة',role:'super_admin',has_hr_access:true}};window.SSMPDToast={show(){}};window.SSMPD_CONFIG={};
    window.HRD={can_manage:true,people:${JSON.stringify(people)},requests:[],attendance:[],documents:[],accounts:${JSON.stringify(accounts)},doctor_keys:[],employee_keys:[]};window.NB=${JSON.stringify(nb)};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},client:{rpc:async(fn,a)=>{
      if(fn==='hr_workspace')return {data:HRD};if(fn==='hr_new_employee_branches')return {data:NB};
      if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
      return {data:null};},from:()=>{const q={select:()=>q,eq:()=>q,in:()=>q,order:()=>q,gte:()=>q,lte:()=>q,limit:()=>q,maybeSingle:async()=>({data:null}),then:(f)=>Promise.resolve({data:[]}).then(f)};return q;}}};` });
  for (const f of ['latin-digits', 'roles', 'hr/workforce-prices', 'hr/hr-new-employee-branch', 'hr/hr-navigation']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.evaluate(() => SSMPDHumanResources.render(document.querySelector('main')));
  await page.waitForTimeout(1000);
  await page.evaluate(() => { const g = document.querySelector('[data-hr-group="people"]'); if (g) g.click(); const o = document.querySelector('[data-hr-open="people"]'); if (o) o.click(); });
  await page.waitForTimeout(400);
  await page.locator('[data-wp=new]').first().evaluate(b => b.click()); await page.waitForSelector('.wp-modal [name=account_mode]');
  const M = '.wp-modal', mode = v => page.locator(M + ' [name=account_mode]').evaluate((el, v) => { el.value = v; el.dispatchEvent(new Event('change', { bubbles: true })); }, v);
  await page.fill(M + ' [name=full_name]', 'موظف تجربة 6'); await mode('existing');
  // modal scrolled to its top: the step buttons stay visible under the sticky header and the field still fits
  await shot(page, 'hr-account-mode', [{ sel: M + ' [name=account_mode]', n: 1 }], () => page.evaluate(() => { scrollTo(0, 0); document.querySelectorAll('.wp-modal, .wp-modal *').forEach(e => { if (e.scrollTop) e.scrollTop = 0; }); }));
  await page.click(M + ' [data-step="2"]'); await page.waitForTimeout(200);
  await page.locator(M + ' [name=admin_id]').evaluate(el => { el.value = 'a-6'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await shot(page, 'hr-account-existing', [{ sel: M + ' [name=admin_id]', n: 1 }], () => center(page, M + ' [name=admin_id]'));
  await page.click(M + ' [data-step="0"]'); await page.waitForTimeout(200);
  await page.fill(M + ' [name=full_name]', 'موظف تجربة 9'); await mode('new');
  await page.fill(M + ' [name=phone]', '01000000009'); await page.fill(M + ' [name=email]', 'user9@example.invalid');
  await page.click(M + ' [data-step="2"]'); await page.waitForTimeout(200);
  await page.locator(M + ' [name=account_role]').evaluate(el => { el.value = 'reception'; el.dispatchEvent(new Event('change', { bubbles: true })); });
  await shot(page, 'hr-account-new', [{ sel: M + ' [name=account_role]', n: 1 }, { sel: M + ' .wn-wizard-step:not([hidden]) > p.wp-wide', n: 2 }], () => center(page, M + ' [name=account_role]'));
  if (page.errors.length) console.log('hr errors', page.errors.slice(0, 5));
  await page.close();
}

(async () => {
  const exe = process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {};
  const browser = await chromium.launch({ ...exe, args: ['--no-sandbox'] });
  try { await users(browser); await hr(browser); } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED', failed); process.exitCode = 1; }
})().catch(e => { console.error(e); process.exit(1); });

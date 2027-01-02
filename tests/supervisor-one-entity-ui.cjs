// «مشرف النظام»: one entity for each supervisor, in a real browser at 390 and 1280. The role list opens the window; one entity must be chosen; the role and the entity are
// saved by ONE call; a refusal is shown in the window; closing it changes nothing; the box shows his entity and moves him. SHOTS=<folder> writes the pictures.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), ROOT = path.join(__dirname, '..');
const { chromium } = require('./helpers/page-playwright.cjs');
const rd = f => fs.readFileSync(path.join(ROOT, 'assets', f), 'utf8');
(async () => {
  const b = await chromium.launch({ args: ['--no-sandbox'] });
  for (const width of [390, 1280]) {
    const p = await b.newPage({ viewport: { width, height: 844 }, deviceScaleFactor: process.env.SHOTS ? 2 : 1 }), errors = []; p.on('pageerror', e => errors.push(e.message));
    await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"></head><body><main id="root"></main></body></html>');
    for (const c of fs.readdirSync(path.join(ROOT, 'assets/css')).filter(f => /^(styles|swnw-calm)\.css$/.test(f))) await p.addStyleTag({ content: rd('css/' + c) });
    await p.evaluate(() => {
      const A = [{ id: 's1', name: 'موظف تجريبي', email: 's1@example.invalid', role: 'nursing', active: true, extra_roles: [] }, { id: 'o1', name: 'مالك تجريبي', email: 'o@example.invalid', role: 'super_admin', active: true, extra_roles: [] }];
      const S = window.S = { calls: [], branch: null, fail: '', admins: A };
      window.SSMPDAuth = { currentAdmin: A[1] };
      window.SSMPDLazy = { script: () => Promise.resolve(), css: () => Promise.resolve() };
      window.SSMPDDb = { listAdmins: async () => A, getAppSettings: async () => ({}), listBrandLogos: async () => [], updateAdmin: async (id, x) => { S.calls.push(['update', id, x]); },
        client: { rpc: async (fn, a) => { S.calls.push([fn, a.p_branch]); if (a.p_branch) { if (S.fail) { const m = S.fail; S.fail = ''; return { error: { message: m } }; } S.branch = a.p_branch; A[0].role = 'system_supervisor'; }
          return { data: { branch_id: S.branch, branches: [{ id: 'b1', name: 'سونو' }, { id: 'b2', name: 'زمزم' }] } }; } } };
    });
    for (const f of ['roles', 'render-admin', 'system-supervisor-entity']) await p.addScriptTag({ content: rd('js/' + f + '.js') });
    const D = '[data-sup-entity-dlg]', saves = () => p.evaluate(() => S.calls.filter(c => c[0] === 'update' || c[1]));
    await p.evaluate(() => window.SSMPDRenderAdmin.render(document.getElementById('root'))); await p.waitForSelector('select[data-role=s1]');
    assert.equal(await p.locator('#new-role option[value=system_supervisor]').count(), 0, 'a new account gets the role only with an entity');
    // closed without saving: nothing changed
    await p.selectOption('select[data-role=s1]', 'system_supervisor'); await p.waitForSelector(D + ' input[type=radio]'); assert.equal(await p.locator(D + ' input:checked').count(), 0); assert.equal(await p.locator(D + ' [data-save]').isDisabled(), true);
    const box = await p.locator(D).boundingBox(); assert.ok(box.x >= 0 && box.x + box.width <= width + 1, 'fits the screen'); assert.equal(await p.evaluate(d => document.querySelector(d).scrollWidth <= document.querySelector(d).clientWidth + 1, D), true, 'no sideways scroll');
    if (process.env.SHOTS) await p.screenshot({ path: path.join(process.env.SHOTS, 'choose-' + width + '.png') });
    await p.click(D + ' [aria-label="إغلاق"]'); await p.waitForFunction(() => !document.querySelector('[data-sup-entity-dlg]') && document.querySelector('select[data-role=s1]').value === 'nursing'); assert.deepEqual(await saves(), []);
    // a refusal stays in the window, then one call saves both
    await p.selectOption('select[data-role=s1]', 'system_supervisor'); await p.waitForSelector(D + ' input[type=radio]'); await p.check(D + ' input[value=b2]'); await p.evaluate(() => { S.fail = 'احذف الأدوار الإضافية أولًا'; }); await p.click(D + ' [data-save]');
    await p.waitForFunction(() => /احذف الأدوار/.test(document.querySelector('[data-sup-entity-dlg] [data-err]').textContent)); await p.click(D + ' [data-save]'); await p.waitForSelector('[data-sup-entity-go]');
    assert.deepEqual(await saves(), [['system_supervisor_set', 'b2'], ['system_supervisor_set', 'b2']], 'no separate change of the role'); assert.equal(await p.locator('[data-sup-entity-name]').innerText(), 'زمزم');
    if (process.env.SHOTS) { await p.locator('[data-supervisor-box]').scrollIntoViewIfNeeded(); await p.screenshot({ path: path.join(process.env.SHOTS, 'box-' + width + '.png') }); }
    // moving him
    await p.click('[data-sup-entity-go]'); await p.waitForSelector(D + ' input:checked'); assert.equal(await p.locator(D + ' input:checked').getAttribute('value'), 'b2'); assert.equal(await p.locator(D + ' [data-save]').isDisabled(), true);
    await p.check(D + ' input[value=b1]'); await p.click(D + ' [data-save]'); await p.waitForFunction(() => (document.querySelector('[data-sup-entity-name]') || {}).textContent === 'سونو');
    assert.deepEqual(errors, []); await p.close();
  }
  await b.close(); console.log('PASS supervisor one entity screens: the window, one call for role and entity, refusal, close without saving, moving, at 390 / 1280');
})().catch(e => { console.error(e); process.exit(1); });

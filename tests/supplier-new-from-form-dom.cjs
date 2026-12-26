// «+ مورد جديد» beside the supplier list (staff request 30, 2026-12-24): a real browser at 390 and 1280, the real store and payment screens, the real supplier saves in PGlite.
// The button and «الموردون» follow the supplier right (inventory_can_manage), not the selected store's: the financial manager has them on a sub-store too. What was typed stays, the new
// supplier is chosen, a close name is shown first. Without the right there is no button and the server refuses (rule 9). ✕ and Esc close the small window only (rule 10).
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict'), { chromium } = require('./helpers/page-playwright.cjs');
const F = require('./fixtures/supplier-page.cjs'), B = require('./fixtures/supplier-page-browser.cjs'), { U, S } = F, ACC = U(1), FM = U(2), DESK = U(3), CENTRAL = '00000000-0000-4000-8000-000000000001', SUB = U(77);
// the store's own save, and the fixture's store right with the live argument names
const SAVE = F.read('supabase/migrations/202610160003_inventory_locations_transfers.sql').match(/create or replace function public\.inventory_save_catalog[\s\S]*?\n(?:end )?\$\$;/)[0];
const NAMED = `create or replace function public.inventory_location_can(p_location uuid,p_action text) returns boolean language sql as $$select p_location='${CENTRAL}' and exists(select 1 from public.admins where id=public.my_admin_id() and role in ('store_keeper','financial_manager','super_admin'))$$;`;
(async () => {
  const br = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [1280, 390]) {
      const db = await F.stand(new PGlite(), [F.read('supabase/migrations/20261224400000_supplier_page.sql')]); await db.exec(F.drawn().sql + ';' + NAMED + SAVE);
      const names = async () => (await db.query(`select name from public.inventory_suppliers where name like '%تجربة%' order by name`)).rows.map(r => r.name);
      // ---- the payment form, as the financial manager
      let s = await B.open(br, db, { width, me: FM, role: 'financial_manager', store: true }), page = s.page;
      await s.go('suppliers'); await page.waitForSelector('[data-sup]'); await page.click('[data-sup="' + S.noor + '"]'); await page.waitForSelector('[data-sp="pay"]'); await page.click('[data-sp="pay"]');
      await page.waitForSelector('.spay-back [data-new-supplier]'); assert.equal(await page.locator('.spay-back [data-new-supplier]').count(), 1);
      await page.fill('[data-pay-amt]', '1250'); await page.selectOption('[data-method]', 'instapay'); await page.fill('[data-ref]', 'TRX-9'); await page.fill('.spay-back [data-note]', 'ملاحظة مكتوبة');
      await page.click('.spay-back [data-new-supplier]'); await page.waitForSelector('.inv-modal [name="name"]');
      assert.ok(await page.evaluate(() => { const r = document.querySelector('.inv-modal [data-save]').getBoundingClientRect(); return !!document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2).closest('.inv-modal'); }), 'the small window is on top');
      await page.keyboard.press('Escape'); assert.equal(await page.locator('.inv-modal').count(), 0); assert.equal(await page.inputValue('[data-pay-amt]'), '1250', 'Esc closes the small window only');
      await page.click('.spay-back [data-new-supplier]'); await page.click('.inv-modal .modal-close'); assert.equal(await page.inputValue('[data-ref]'), 'TRX-9', '✕ too');
      // a close name: the existing one can be chosen
      await page.click('.spay-back [data-new-supplier]'); await page.fill('.inv-modal [name="name"]', 'شركة نور للمستلزمات الطبيه'); await page.click('.inv-modal [data-save]'); await page.waitForSelector('[data-close-names]');
      assert.match(await page.innerText('[data-close-names]'), /اسمه قريب[\s\S]*النور للمستلزمات الطبية/); assert.ok(!s.calls.some(c => c.startsWith('inventory_save_')), 'nothing saved before the person decides');
      if (process.env.SHOTS) await page.screenshot({ path: process.env.SHOTS + '/5-new-supplier-pay-' + width + '.png' });
      await page.click('[data-use-supplier="' + S.noor + '"]'); await page.waitForFunction(id => { const e = document.querySelector('.spay-back [data-sup]'); return e && e.value === id && document.querySelector('[data-pay-amt]').value === '1250'; }, S.noor);
      // a really new one
      await page.waitForSelector('.spay-back [data-new-supplier]'); await page.click('.spay-back [data-new-supplier]'); await page.fill('.inv-modal [name="name"]', 'مورد تجربة أول'); await page.click('.inv-modal [data-save]');
      await page.waitForFunction(() => { const e = document.querySelector('.spay-back [data-sup]'); return e && /مورد تجربة أول/.test((e.options[e.selectedIndex] || {}).textContent || '') && document.querySelector('[data-pay-amt]'); });
      await page.waitForFunction(() => document.querySelector('[data-pay-amt]').value === '1250');
      assert.deepEqual([await page.inputValue('[data-method]'), await page.inputValue('[data-ref]'), await page.inputValue('.spay-back [data-note]')], ['instapay', 'TRX-9', 'ملاحظة مكتوبة'], 'what was typed stays'); assert.deepEqual(await names(), ['مورد تجربة أول']);
      assert.deepEqual(s.errors, []); await page.close();
      // ---- the accountant has the same right; once it is taken away there is no button, and the server refuses
      const RIGHT = (await db.query(`select pg_get_functiondef('public.inventory_can_manage()'::regprocedure) d`)).rows[0].d;
      for (const may of [true, false]) {
        await db.exec(may ? RIGHT : 'create or replace function public.inventory_can_manage() returns boolean language sql stable as $$select false$$');
        s = await B.open(br, db, { width, me: ACC, role: 'accountant', store: true }); page = s.page; await s.go('suppliers'); await page.waitForSelector('[data-sup]'); await page.click('[data-sup="' + S.noor + '"]'); await page.waitForSelector('[data-sp="pay"]'); await page.click('[data-sp="pay"]');
        await page.waitForSelector('.spay-back [data-send]'); await page.waitForTimeout(200); assert.ok(s.calls.includes('clinic_finance_supplier_page:rights')); assert.equal(await page.locator('[data-new-supplier]').count(), may ? 1 : 0);
        if (!may) assert.match(await page.evaluate(() => window.__rpc('inventory_save_supplier', { p_id: null, p_name: 'تجربة ممنوع', p_phone: '', p_notes: '', p_active: true }).then(r => r.error.message)), /Not allowed/);
        assert.deepEqual(s.errors, []); await page.close();
      }
      await db.exec(RIGHT);
      // ---- «طلب توريد أو صرف», on the main store; on a sub-store as the financial manager; then as someone without either right
      let added = 1;
      for (const [me, loc] of [[FM, CENTRAL], [FM, SUB], [DESK, SUB]]) {
        const can = loc === CENTRAL, may = me === FM, nm = 'مورد تجربة ' + (can ? 'الشمس' : 'القمر');
        s = await B.open(br, db, { width, me, role: may ? 'financial_manager' : 'reception', store: true, set: '' }); page = s.page;
        const list = (await db.query('select id,name,active from public.inventory_suppliers order by name')).rows;
        await page.evaluate(({ can, list, loc }) => {
          const real = window.SSMPDDb.client.rpc; window.SSMPDDb.taskPeople = () => Promise.resolve([]); window.SSMPDAuth.currentAdmin = { id: 'keeper', role: 'x' };
          const snap = { workspace_version: 2, location_id: loc, me: 'keeper', can_manage: can, items: [{ id: 'i1', name: 'قفازات', base_unit: 'علبة', category: 'مستلزمات', units_per_pack: 1, on_hand: 5 }], suppliers: can ? list : [], requests: [], movements: [], counts: [], alerts: [], schedules: [], lots: [], locations: [{ id: loc, name: 'مخزن تجربة', kind: can ? 'central' : 'branch', can_view: true, can_manager: can, can_storekeeper: can }], branches: [], staff: [], balances: [], transit: [], transfers: [], imports: [] };
          window.SSMPDDb.client.rpc = (fn, a) => fn === 'inventory_workspace_snapshot' ? Promise.resolve({ data: snap }) : fn === 'inventory_people' ? Promise.resolve({ data: [] }) : real(fn, a);
          document.getElementById('root').innerHTML = ''; window.SSMPDRenderInventory.go('requests', true); window.SSMPDRenderInventory.render(document.getElementById('root'));
        }, { can, list, loc });
        await page.waitForSelector('[data-new-request]'); assert.equal(await page.locator('[data-view="suppliers"]').count(), may ? 1 : 0, '«الموردون» by the supplier right');
        await page.click('[data-new-request]'); await page.waitForSelector('[data-request-form]');
        assert.ok(!(await page.locator('[data-purchase-supplier]').isVisible()), 'an internal issue has no supplier'); await page.selectOption('[name="type"]', 'purchase');
        assert.equal(await page.locator('[data-new-supplier]').count(), may ? 1 : 0); if (!may) { await page.close(); continue; }
        await page.fill('[name="note"]', 'محتاجين بسرعة'); await page.fill('[name="qty"]', '7'); await page.fill('[name="cost"]', '12.5');
        // half a search typed in the list's own box must not hide or lose suppliers
        const q = page.locator('[data-purchase-supplier] [data-ss-q]'); if (await q.count()) await q.fill('دلتا'); const before = list.length;
        const box = '.modal-backdrop:last-child ', type = v => page.fill(box + '[name="name"]', v), save = () => page.click(box + '[data-save]'), warned = re => page.waitForFunction(r => { const e = document.querySelector('[data-close-names]'); return e && RegExp(r).test(e.innerText); }, re);
        await page.click('[data-new-supplier]'); await type('مورد تجربة اول'); await save(); await warned('اسمه قريب');
        if (process.env.SHOTS && !can) await page.screenshot({ path: process.env.SHOTS + '/6-new-supplier-request-' + width + '.png' });
        await type('مورد تجربة أول'); await save(); await warned('متسجل قبل كده'); assert.equal((await names()).length, added, 'the same name is never saved twice');
        await type('مورد تجربة أولي'); await save(); await warned('اسمه قريب'); await type(nm); await save();
        await page.waitForFunction(() => document.querySelectorAll('.inv-modal').length === 1); assert.equal(await page.inputValue('[name="supplier"]'), nm, 'the new supplier is chosen');
        assert.ok(s.calls.some(c => c.startsWith(can ? 'inventory_save_catalog' : 'inventory_save_supplier')), 'the store\'s save on the managed store, the supplier save elsewhere');
        assert.deepEqual([await page.inputValue('[name="type"]'), await page.inputValue('[name="note"]'), await page.inputValue('[name="qty"]'), await page.inputValue('[name="cost"]')], ['purchase', 'محتاجين بسرعة', '7', '12.5']);
        assert.equal(await page.locator('[name="supplier"] option:not([value=""])').count(), before + 1); assert.equal((await names()).length, ++added); assert.ok((await page.evaluate(() => document.scrollingElement.scrollWidth)) <= width + 1);
        // «الموردون»: the list opens on this store, and an edit is saved
        await page.click('.inv-modal .modal-close'); await page.click('[data-view="suppliers"]'); await page.waitForSelector('[data-add-supplier]'); await page.locator('tr', { hasText: nm }).locator('[data-edit-supplier]').click();
        await page.fill('.inv-modal [name="notes"]', 'اتعدل'); await page.click('.inv-modal [data-save]'); await page.waitForFunction(() => !document.querySelector('.inv-modal')); assert.equal((await db.query('select notes from public.inventory_suppliers where name=$1', [nm])).rows[0].notes, 'اتعدل');
        assert.deepEqual(s.errors, []); await page.close();
      }
      await db.close();
    }
    console.log('PASS «+ مورد جديد» from the purchase request and the payment form: only who manages suppliers, typed values stay, the new one is chosen, close names shown first, 390 and 1280');
  } finally { await br.close(); }
})().catch(e => { console.error(e); process.exit(1); });

// Zamzam step 1 / PR 3: the branch picker in the app top bar (assets/js/branch-selector.js → .topbar .topbar-tools), Chromium 1280 / 390, roles as
// public.branches_context answers them after 20261210120000 (owner «كل واحد يشوف فرعه … الملاك والمدير المالي»):
//   - financial_manager / super_admin (sees all): button «📍 كل الفروع ▾» → menu with ✕ (and Esc) → «زمزم» → set_active_branch(زمزم), the button
//     shows «زمزم», «ssmpd:branch-change» fires, the finance view re-renders; back to «كل الفروع» → set_active_branch(null);
//   - general_manager / accountant / reception (one branch): a locked badge «🔒 <their branch>», no menu, no set_active_branch call;
//   - no sideways scroll, English digits only; a second shell draw (re-login) re-reads the context.
const { chromium } = require('./helpers/page-playwright.cjs'), fs = require('fs'), path = require('path'), assert = require('assert/strict');
const root = path.resolve(__dirname, '..'), src = f => fs.readFileSync(path.join(root, f), 'utf8');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const B = [{ id: SONO, name_ar: 'الفرع الرئيسي - حدائق الأهرام', kind: 'branch', is_default: true }, { id: ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }, { id: GR, name_ar: 'إدارة المجموعة', kind: 'group_office', is_default: false }];
const SHOTS = process.env.BRT_SHOTS;
function page(role) {
  const all = role === 'financial_manager' || role === 'super_admin';
  const ctx = all ? { branches: B, active_branch_id: null, can_switch: true, sees_all: true, can_report: true, company: {} } : { branches: [role === 'zamzam_reception' ? B[1] : B[0]], active_branch_id: role === 'zamzam_reception' ? ZM : SONO, can_switch: false, sees_all: false, can_report: false, company: {} };
  return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="file://${root}/assets/css/styles.css"></head><body><div id="app"></div><script>
var calls=[],events=[],ctx=${JSON.stringify(ctx)},ROLE=${JSON.stringify(role)};
window.SSMPDDb={client:{rpc:function(n,a){calls.push([n,a]);var d=null,err=null;if(n==='branches_context')d=ctx;
 else if(n==='set_active_branch'){if(!ctx.can_switch)err={message:'ليس لديك صلاحية على هذا الفرع'};else{ctx.active_branch_id=a.p_branch;d=ctx;}}
 return Promise.resolve({data:d?JSON.parse(JSON.stringify(d)):null,error:err});}}};
var renders=0;window.SSMPDFinanceCash={render:function(r){renders++;r.innerHTML='<p>الخزينة</p>';}};
window.addEventListener('ssmpd:branch-change',function(e){events.push(e.detail.branch);});
function shell(){document.getElementById('app').innerHTML='<div class="app-shell"><div class="topbar"><div class="brand"><span>مجموعة سونو الطبية</span></div><div class="topbar-tools"><button class="btn ghost sm header-icon" type="button">🔔</button><div class="who"><button class="btn ghost sm">خروج</button></div></div></div><main id="view-container"><div id="acc-sub-view"></div></main></div>';window.SSMPDFinanceCash.render(document.getElementById('acc-sub-view'));}
</script><script>${src('assets/js/branch-selector.js')}</script><script>shell();</script></body></html>`;
}
(async () => {
  const b = await chromium.launch(fs.existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium', args: ['--no-sandbox'] } : { args: ['--no-sandbox'] });
  try {
    for (const w of [1280, 390]) {
      for (const role of ['financial_manager', 'super_admin']) {
        const p = await b.newPage({ viewport: { width: w, height: 800 }, deviceScaleFactor: SHOTS ? 2 : 1 }); await p.setContent(page(role));
        await p.waitForSelector('#br-top [data-br-top]'); assert.match(await p.textContent('#br-top'), /كل الفروع/);
        assert.equal(await p.evaluate(() => document.querySelector('.topbar-tools').firstElementChild.id), 'br-top', 'first in the top bar tools');
        await p.click('[data-br-top]'); await p.waitForSelector('.br-menu');
        { const r = await p.$eval('.br-menu', e => { const b = e.getBoundingClientRect(); return [b.left, b.right]; }); assert(r[0] >= 0 && r[1] <= w + 1, 'menu inside the screen @' + w + ' ' + r); }
        assert.deepEqual(await p.$$eval('.br-menu [data-br-pick]', e => e.map(x => x.textContent)), ['كل الفروع', B[0].name_ar, 'زمزم', 'إدارة المجموعة']);
        if (SHOTS && role === 'financial_manager') await p.screenshot({ path: path.join(SHOTS, 'branch-top-picker-' + w + '.png') });
        await p.click('[data-br-menu-x]'); assert.equal(await p.$('.br-menu'), null, '✕ closes');
        await p.click('[data-br-top]'); await p.keyboard.press('Escape'); assert.equal(await p.$('.br-menu'), null, 'Esc closes');
        const before = await p.evaluate(() => renders);
        await p.click('[data-br-top]'); await p.click('.br-menu [data-br-pick="' + ZM + '"]');
        await p.waitForFunction(() => /زمزم/.test(document.querySelector('#br-top').textContent));
        assert.deepEqual(await p.evaluate(() => calls.filter(c => c[0] === 'set_active_branch').map(c => c[1].p_branch)), [ZM]);
        assert.deepEqual(await p.evaluate(() => events), [ZM]); assert(await p.evaluate(() => renders) > before, 'finance view re-rendered');
        await p.click('[data-br-top]'); await p.click('.br-menu [data-br-pick=""]'); await p.waitForFunction(() => /كل الفروع/.test(document.querySelector('#br-top').textContent));
        assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll ' + role + ' @' + w);
        assert.doesNotMatch(await p.textContent('body'), /[٠-٩]/);
        await p.evaluate(() => { shell(); }); await p.waitForFunction(() => document.getElementById('br-top'));
        assert(await p.evaluate(() => calls.filter(c => c[0] === 'branches_context').length) >= 2, 're-reads the context on a new shell');
        await p.close();
      }
      for (const role of ['general_manager', 'accountant', 'zamzam_reception']) {
        const p = await b.newPage({ viewport: { width: w, height: 800 }, deviceScaleFactor: SHOTS ? 2 : 1 }); await p.setContent(page(role));
        await p.waitForSelector('#br-top [data-br-top-lock]');
        assert.match(await p.textContent('#br-top'), role === 'zamzam_reception' ? /🔒\s*زمزم/ : /🔒\s*الفرع الرئيسي/);
        assert.equal(await p.$('[data-br-top]'), null, 'no picker'); assert.equal(await p.evaluate(() => calls.filter(c => c[0] === 'set_active_branch').length), 0);
        assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
        if (SHOTS && role === 'zamzam_reception') await p.screenshot({ path: path.join(SHOTS, 'branch-top-locked-' + w + '.png') });
        await p.close();
      }
    }
  } finally { await b.close(); }
  console.log('PASS branch top picker: FM / super_admin menu (✕ / Esc / pick → set_active_branch + event + re-render), GM / accountant / reception locked badge, 1280 / 390, no overflow, English digits.');
})().catch(e => { console.error(e); process.exit(1); });

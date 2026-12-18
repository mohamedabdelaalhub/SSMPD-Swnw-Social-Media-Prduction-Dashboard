// ci:fast
// Speed checklist item 3 (owner 2026-12-16, «مفيش طلبات API مكررة»): the same read must not go to the server again and again.
// Covers assets/js/branch-selector.js and assets/js/personal-home.js (Playwright, real files, RPCs mocked):
//  1. branch picker, account with ONE branch / none (nothing to show in the top bar): before, every burst of page changes called
//     branches_context again (9-10 times in the first 5 s of every screen). Now: one read when the app starts, none while the page
//     changes, one more only when a NEW top bar is drawn (re-login), and with branches a redrawn picker uses the context it has.
//  2. home: the «جاري تحميل…» placeholder no longer mounts the side widgets, so each widget mounts once and reads once.
const assert = require('node:assert/strict'), path = require('node:path');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const branchPage = branches => `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body>
<header class="topbar"><div class="topbar-tools"><span>أدوات</span></div></header><main id="view-container"></main>
<script>window.calls=[];window.SSMPDDb={client:{rpc:(n,a)=>{calls.push(n);return Promise.resolve({data:n==='branches_context'?{branches:${JSON.stringify(branches)},active_branch_id:null,can_switch:${branches.length > 1},sees_all:true,company:null}:null});}}};</script>
</body></html>`;
const homePage = () => `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="view-container"></main>
<script>window.calls=[];window.mounts={};window.SSMPDToast={show(){}};
window.SSMPDAuth={currentAdmin:{id:'r1',name:'موظفة استقبال',role:'reception'}};
window.SSMPDRoles={hasRole:(a,r)=>a.role===r,hasAnyRole:(a,rs)=>rs.includes(a.role),canSeeTab:()=>false,label:r=>r,labelAll:()=>'reception'};
const count=k=>()=>{mounts[k]=(mounts[k]||0)+1;};
for(const [g,f] of [['SSMPDRoleLanding','mount'],['SSMPDEmployeePerformance','mount'],['SSMPDPsychology','mountHome'],['SSMPDJobDuties','mount'],['SSMPDStaffTargets','mountHome'],['SSMPDEarlyLeave','mountHome'],['SSMPDPhoneAttendance','mountHome'],['SSMPDBeautySupplies','mountHome']])window[g]={[f]:count(g)};
let release;window.slow=new Promise(r=>release=r);window.release=()=>release();
window.SSMPDDb={client:{rpc:async(n)=>{calls.push(n);if(n==='personal_home_inbox')return {data:{notices:[],unread:0}};if(n==='personal_home_rating_queue')return {data:[]};
 if(n==='operations_home_snapshot'||n==='personal_home_snapshot'){await window.slow;return {data:{generated_at:new Date().toISOString(),tasks:{open:0,late:0,review:0,team_open:0,team_late:0,blocked:0,mine:[],reviews:[],team:[]},content:null,supplies:[]}};}
 return {data:null};}}};</script>
</body></html>`;
const load = async (p, html, files, ready = true) => { await p.setContent(html); for (const f of files) await p.addScriptTag({ path: path.join(root, f) }); if (ready) await p.evaluate(() => document.dispatchEvent(new Event('DOMContentLoaded'))); };
const reads = p => p.evaluate(() => calls.filter(c => c === 'branches_context').length);

(async () => {
  const browser = await chromium.launch();
  try {
    // 1a. one branch: no picker in the top bar, the page keeps changing
    let p = await browser.newPage(), errors = []; p.on('pageerror', e => errors.push(e.message));
    await load(p, branchPage([]), ['assets/js/branch-selector.js']);
    await p.waitForTimeout(200);
    assert.equal(await reads(p), 1, 'one read when the app starts');
    for (let i = 0; i < 10; i++) { await p.evaluate(i => { const d = document.createElement('div'); d.textContent = 'تغيير ' + i; document.getElementById('view-container').appendChild(d); }, i); await p.waitForTimeout(90); }
    await p.waitForTimeout(150);
    assert.equal(await reads(p), 1, 'page changes do not ask the server again (was 9-10 times in 5 s)');
    await p.evaluate(() => { document.querySelector('.topbar').outerHTML = '<header class="topbar"><div class="topbar-tools"><span>أدوات</span></div></header>'; });
    await p.waitForTimeout(250);
    assert.equal(await reads(p), 2, 'a NEW top bar (re-login) reads the context once more');
    for (let i = 0; i < 5; i++) { await p.evaluate(() => document.getElementById('view-container').append('x')); await p.waitForTimeout(90); }
    assert.equal(await reads(p), 2, 'and then stays quiet');
    assert.deepEqual(errors, []); await p.close();
    // 1b. several branches: the picker is there; a redraw of it uses the context it already has
    p = await browser.newPage(); errors = []; p.on('pageerror', e => errors.push(e.message));
    await load(p, branchPage([{ id: SONO, name_ar: 'الفرع الرئيسي', kind: 'branch', is_default: true }, { id: ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }]), ['assets/js/branch-selector.js']);
    await p.waitForSelector('#br-top');
    assert.equal(await reads(p), 1);
    await p.evaluate(() => document.getElementById('br-top').remove()); await p.waitForSelector('#br-top');
    assert.equal(await reads(p), 1, 'the picker comes back without a new read');
    assert.deepEqual(errors, []); await p.close();
    // 2. home: widgets mount once (not on the placeholder, then again on the page)
    p = await browser.newPage(); errors = []; p.on('pageerror', e => errors.push(e.message));
    await load(p, homePage(), ['assets/js/latin-digits.js', 'assets/js/personal-home.js'], false);
    await p.evaluate(() => { SSMPDPersonalHome.render(document.getElementById('view-container')); });
    await p.waitForTimeout(150);
    assert.match(await p.textContent('#view-container'), /جاري تحميل شغلك/, 'the placeholder is shown while the summary loads');
    assert.deepEqual(await p.evaluate(() => mounts), {}, 'no widget mounted on the placeholder');
    await p.evaluate(() => release()); await p.waitForFunction(() => !/جاري تحميل شغلك/.test(document.getElementById('view-container').textContent));
    await p.waitForTimeout(150);
    assert.doesNotMatch(await p.textContent('#view-container'), /تعذر تحميل ملخصك/, 'the home page loaded');
    // one mount per drawn page (before: one more for the placeholder of every non-silent load)
    const draws = await p.evaluate(() => calls.filter(c => c === 'operations_home_snapshot').length), m = await p.evaluate(() => mounts);
    for (const g of ['SSMPDRoleLanding', 'SSMPDEmployeePerformance', 'SSMPDPsychology', 'SSMPDJobDuties', 'SSMPDStaffTargets', 'SSMPDEarlyLeave', 'SSMPDPhoneAttendance', 'SSMPDBeautySupplies'])
      assert.equal(m[g], draws, g + ' mounted once per drawn page, not on the placeholder');
    // «تحديث» (reload) still works: placeholder (no widgets), then the page and its widgets once
    await p.click('[data-home-reload]'); await p.waitForTimeout(250);
    const draws2 = await p.evaluate(() => calls.filter(c => c === 'operations_home_snapshot').length);
    assert(draws2 > draws, 'reload reads the summary again');
    assert.equal((await p.evaluate(() => mounts)).SSMPDPhoneAttendance, draws2, 'reload mounts the widgets once for the new page');
    assert.deepEqual(errors, []); await p.close();
  } finally { await browser.close(); }
  console.log('PASS no repeat reads: branches_context once at start + once per new top bar (not on every page change); home widgets mount once, not on the loading placeholder; reload still works.');
})().catch(e => { console.error(e); process.exit(1); });

// The real top bar for browser tests: app.js renderShell + every module that puts something into .topbar-tools
// (back-nav, system-diagnostics-launcher, branch-selector, modification-request, practice-mode) with every stylesheet of
// index.html in order. The three that need live data are drawn with their real markup: the approvals count (.apb-bell,
// approvals-banner.js), the handover count (.hib-bell, finance-handover-inbox.js) and «رسائل الفريق» (#sc-msg-btn,
// digital-team-server-chat.js). Every click on an original control is counted in window.__clicks.
// opts: { role, title, health: 'green'|'orange'|'red', approvals, handovers, notif, layout: false (= the header as on main) }
const fs = require('fs'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..');
const LAYOUT_CSS = 'assets/css/header-layout.css', LAYOUT_JS = 'assets/js/header-layout.js';
function cssList(layout) {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const list = [...html.matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]).filter(c => c !== LAYOUT_CSS);
  if (layout) list.push(LAYOUT_CSS);
  return list;
}
async function openHeader(browser, width, opts = {}) {
  const layout = opts.layout !== false, height = opts.height || 860;
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: opts.scale || 1 }), errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('https://hdr.test/**', r => {
    const u = new URL(r.request().url());
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>' });
    if (u.pathname === '/connection-test.html') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><p id="diag">diagnostics</p>' });
    const f = path.join(ROOT, u.pathname);
    if (fs.existsSync(f)) return r.fulfill({ path: f });
    return r.fulfill({ status: 404, body: '' });
  });
  await page.goto('https://hdr.test/');
  for (const c of cssList(layout)) await page.addStyleTag({ url: '/' + c });
  const health = opts.health || 'green', role = opts.role || 'super_admin';
  const errs = health === 'red' ? [{ severity: 'red' }, { severity: 'orange' }] : health === 'orange' ? [{ severity: 'orange' }, { severity: 'orange' }, { severity: 'orange' }] : [];
  await page.addScriptTag({ content: `window.__clicks={};function __hit(k){__clicks[k]=(__clicks[k]||0)+1;}
    localStorage.setItem('swnw_system_errors_v1',${JSON.stringify(JSON.stringify(errs.map(e => Object.assign({ ts: new Date().toISOString() }, e))))});
    window.SSMPDAuth={currentAdmin:{id:'me',name:'محمد عبدالعال',role:${JSON.stringify(role)},active:true}};window.SSMPD_CONFIG={centerName:'سونو'};
    window.SSMPD_PRACTICE_MODE=${opts.practice === false ? 'false' : 'true'};
    window.SSMPDPersonalHome={render:el=>el.innerHTML='<p>صفحة</p>',mountNotifications:()=>{var b=document.getElementById('notif-bell-btn');b.hidden=false;var g=document.getElementById('notif-badge');var n=${JSON.stringify(opts.notif == null ? '7' : String(opts.notif))};g.hidden=!n||n==='0';g.textContent=n;b.onclick=function(){__hit('bell');document.getElementById('notif-panel').hidden=false;};}};
    window.SSMPDDb={subscribeTable:()=>null,unsubscribe(){},searchContentItems:async()=>[],listLeads:async()=>({leads:[]}),listPatientsArchive:async()=>({patients:[]}),
      client:{rpc:async(n)=>{__hit('rpc:'+n);if(n==='branches_context')return{data:{can_switch:${opts.canSwitch === false ? 'false' : 'true'},active_branch_id:1,branches:[{id:1,name_ar:'الفرع الرئيسي - حدائق الأهرام'},{id:2,name_ar:'زمزم'}]}};if(n==='clinic_reception_training')return{error:{message:'practice stays closed in this test'}};return{data:null};}}};` });
  for (const f of ['roles', 'i18n-dictionary', 'i18n', 'ui-titles']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  let app = fs.readFileSync(path.join(ROOT, 'assets/js/app.js'), 'utf8');
  app = app.slice(0, app.indexOf('  // ---------- تشغيل ----------')) + 'window.__header={shell:renderShell};})();';
  await page.addScriptTag({ content: app });
  await page.evaluate(() => { __header.shell(); SSMPDPersonalHome.mountNotifications(); });
  if (opts.handovers !== 0) await page.addStyleTag({ url: '/assets/css/handover-inbox.css' });   // finance-handover-inbox.js loads it with its count
  await page.evaluate(t => { const b = document.getElementById('brand-section-name'); b.innerHTML = '<span class="brand-center">مركز عيادات سونو التخصصية</span><span class="brand-section">' + t + '</span>'; }, opts.title || 'دليل النظام');
  for (const f of ['navigation-ui', 'back-nav', 'system-diagnostics-launcher', 'branch-selector', 'modification-request', 'practice-mode']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
  await page.waitForSelector('#system-diagnostics-toggle', { state: 'attached' });
  await page.waitForSelector('#br-top', { state: 'attached' });
  await page.evaluate(o => {
    if (window.SSMPDBackNav) { SSMPDBackNav.record('home'); SSMPDBackNav.record('reception_services'); }
    const back = document.getElementById('back-nav-btn'); if (back) { back.disabled = false; back.addEventListener('click', () => __hit('back')); }
    const pr = document.querySelector('[data-practice-toggle]'); if (pr) pr.addEventListener('click', () => __hit('practice'), true);
    const mr = document.getElementById('modreq-btn'); if (mr) mr.addEventListener('click', () => __hit('modreq'), true);
    const help = document.getElementById('dashboard-help-toggle'); if (help) help.addEventListener('click', () => __hit('help'));
    const diag = document.getElementById('system-diagnostics-toggle'); if (diag) diag.onclick = () => __hit('diag');
    const kudos = document.getElementById('kudos-send-btn'); if (kudos) { kudos.hidden = false; kudos.addEventListener('click', () => __hit('kudos')); }
    const kr = document.getElementById('hdr-kudos-row'); if (kr) { kr.hidden = false; kr.onclick = () => { document.getElementById('user-dropdown').classList.remove('open'); __hit('kudos'); }; }   // as app.js wires it (then openSendKudosModal)
    document.querySelectorAll('.topbar [data-language-switch]').forEach(s => s.addEventListener('click', e => { e.stopImmediatePropagation(); __hit('lang'); }, true));   // counted, the page stays Arabic
    const lo = document.getElementById('logout-btn-dropdown'); if (lo) lo.onclick = () => __hit('logout');
    const lo2 = document.getElementById('logout-btn'); if (lo2) lo2.onclick = () => __hit('logout');
    const host = document.getElementById('notif-bell-btn').parentNode, tools = document.querySelector('.topbar-tools');
    if (o.approvals) { const a = document.createElement('button'); a.type = 'button'; a.className = 'apb-bell'; a.setAttribute('data-apb-bell', ''); a.textContent = String(o.approvals); a.title = 'طلبات مستنية موافقتك'; a.onclick = e => { e.stopPropagation(); __hit('approvals'); }; host.appendChild(a); }
    if (o.handovers) { const h = document.createElement('button'); h.type = 'button'; h.className = 'hib-bell'; h.setAttribute('data-hib-bell', ''); h.textContent = String(o.handovers); h.title = 'تسليمات بانتظار استلامك'; h.onclick = e => { e.stopPropagation(); __hit('handover'); }; host.appendChild(h); }
    if (o.chat !== false) { const b = document.createElement('button'); b.type = 'button'; b.id = 'sc-msg-btn'; b.className = 'sc-bell'; b.title = 'رسائل الفريق'; b.innerHTML = '<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><path d="M4 5h16v10H8l-4 4z"/></svg><span class="sc-bell-badge" hidden></span>'; b.onclick = () => __hit('chat'); const ref = document.getElementById('notif-bell-btn'); if (ref && ref.parentNode === tools) tools.insertBefore(b, ref); else tools.prepend(b); }
  }, { approvals: opts.approvals == null ? 3 : opts.approvals, handovers: opts.handovers == null ? 2 : opts.handovers, chat: opts.chat });
  if (layout) await page.addScriptTag({ path: path.join(ROOT, LAYOUT_JS) });
  await page.waitForTimeout(200);
  return { page, errors };
}
module.exports = { openHeader, cssList, ROOT };

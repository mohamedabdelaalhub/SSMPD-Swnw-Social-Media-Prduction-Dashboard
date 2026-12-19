// Mockup renderer (owner request via Main 2026-12-19, «آجل على مورد» for an asset). Not built. Fake data. Run from a directory where require('playwright') resolves: node render.cjs <outdir>
const { chromium } = require('playwright'); const path = require('path'); const fs = require('fs');
const ROOT = '/home/user/ssmpd-swnw-social-media-prduction-dashboard';
const OUT = process.argv[2];
const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<link rel="stylesheet" href="assets/css/styles.css"><link rel="stylesheet" href="assets/css/finance-cash.css"><link rel="stylesheet" href="assets/css/accounting-shell.css"><link rel="stylesheet" href="assets/css/accountant-workspace.css">
<style>[hidden]{display:none!important}body{background:#EEF0F3;margin:0;min-height:100vh}
.mk-new{border:2px dashed #F15A22;border-radius:10px;padding:12px 14px;background:#FDEEE7;display:grid;gap:10px;position:relative}
.mk-new .mk-tag{position:absolute;top:-11px;left:12px;background:#F15A22;color:#fff;font-size:11px;font-weight:700;border-radius:999px;padding:1px 10px}
.mk-new p{margin:0;font-size:13px;line-height:1.7}.mk-new .btn{justify-self:start}
.mk-banner{position:fixed;top:0;inset-inline:0;z-index:99999;background:#16212E;color:#fff;font-size:12px;padding:6px 14px;text-align:center}</style>
</head><body><div class="mk-banner">تصوّر مقترح — لم يُنفَّذ بعد · بيانات تجريبية</div>
<script src="assets/js/money-format.js"></script><script src="assets/js/latin-digits.js"></script></body></html>`;
fs.writeFileSync(path.join(ROOT, '.mock-asset-credit.html'), html);
(async () => {
  const b = await chromium.launch();
  for (const [vw, vh, tag] of [[1440, 1560, "desktop"], [390, 844, "mobile"]]) {
    const p = await b.newPage({ viewport: { width: vw, height: vh }, deviceScaleFactor: 2 });
    p.on('pageerror', e => console.error('pageerror', e.message));
    await p.goto('file://' + ROOT + '/.mock-asset-credit.html');
    await p.evaluate(() => {
      const esc = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
      window.__h = {
        esc, money: n => (Number(n) || 0).toFixed(2), table: () => '', btn: (a, id, t) => '<button type="button" class="btn ghost sm" data-fin-action="' + a + '">' + esc(t) + '</button>',
        field: (name, label, type, value, extra) => '<label class="fc-field">' + esc(label) + '<input name="' + name + '" type="' + (type || 'text') + '" value="' + esc(value || '') + '" ' + (extra || 'required') + '></label>',
        select: (name, label, options) => '<label class="fc-field">' + esc(label) + '<select name="' + name + '" required><option value="">اختر</option>' + options.map(o => '<option value="' + esc(o[0]) + '">' + esc(o[1]) + '</option>').join('') + '</select></label>',
        modal: (title, body) => { const r = document.createElement('div'); r.className = 'modal-backdrop fc-modal'; r.innerHTML = '<section class="modal" role="dialog" dir="rtl"><div class="modal-head"><h3 id="fc-modal-title">' + esc(title) + '</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></div><form class="fc-form">' + body + '<p role="status" data-fc-status></p><div class="fc-actions"><button class="btn btn-primary" type="submit">حفظ</button><button class="btn ghost" type="button" data-fc-cancel>إلغاء</button></div></form></section>'; document.body.appendChild(r); }
      };
      window.SSMPDFinanceControls = { panel: () => '', act: () => false, due: () => 0 };
      window.SSMPDDb = { client: { rpc: async (fn, a) => ({ error: null, data: a.p_action === 'context' ? { can_create: true,
        suppliers: [{ id: 's1', name: 'شركة النور للأجهزة الطبية' }, { id: 's2', name: 'مؤسسة الأمل للتوريدات' }],
        types: [{ id: 't1', name: 'جهاز ضغط إلكتروني', life_years: 6 }, { id: 't2', name: 'أثاث مكتبي', life_years: 10 }, { id: 't3', name: 'حاسب آلي', life_years: 3 }],
        expense_accounts: [{ code: '05040201', name: 'مصاريف مستلزمات طبية' }] } : {} }) } };
      window.SSMPDLazy = { script: list => Promise.all(list.map(u => new Promise((res, rej) => { const s = document.createElement('script'); s.src = u.split('?')[0]; s.onload = res; s.onerror = rej; document.body.appendChild(s); }))) };
    });
    for (const f of ['finance-business', 'finance-supplier-invoices']) await p.addScriptTag({ path: ROOT + '/assets/js/finance/' + f + '.js' });
    const D = { me: 'acc', can_create: true, active_shifts: [], employment_contracts: [], business_requests: [], fixed_assets: [] };
    // 1) the OLD form «شراء جهاز أو أصل» + the proposed line/button
    await p.evaluate(D => {
      window.SSMPDFinanceControls.act('business-new', 'assets', D, window.__h);
      const f = document.querySelector('.fc-modal form'); f.elements.kind.value = 'asset'; f.elements.kind.dispatchEvent(new Event('change'));
      f.elements.subject.value = 'جهاز ضغط إلكتروني'; f.elements.note.value = 'جهاز جديد لعيادة الباطنة';
      const m = f.elements.method.closest('label'); const box = document.createElement('div'); box.className = 'mk-new';
      box.innerHTML = '<span class="mk-tag">جديد</span><p><b>اتشرى آجل من مورد؟</b> سجّله من «مصروف أو أصل ثابت»: تختار المورد، والمبلغ يتسجّل على حسابه، ويتدفع بعدين من سداد الموردين.</p><button type="button" class="btn btn-primary sm">سجّله آجل على المورد</button>';
      (m.nextElementSibling && m.nextElementSibling.matches('p.fc-hint') ? m.nextElementSibling : m).after(box);
    }, D);
    await p.waitForTimeout(400);
    await p.evaluate(()=>{const m=document.querySelector('.fc-modal .modal');m.scrollTop=m.scrollHeight;});await p.waitForTimeout(200);
    if(tag==='desktop')fs.writeFileSync(ROOT+'/.mock-s1.html',await p.content());
    await p.screenshot({ path: `${OUT}/asset-credit-1-old-form-${tag}.png`, fullPage: tag === 'mobile' });
    // 2) pressing it: the existing «مصروف أو أصل ثابت» screen opens with «آجل على المورد» selected
    await p.evaluate(D => { document.querySelector('.fc-modal').remove(); window.SSMPDFinanceControls.act('asset-choice', '', D, window.__h); }, D);
    await p.waitForSelector('[data-fund]'); await p.waitForTimeout(400);
    console.log(tag, 'fund =', await p.$eval('[data-fund]', e => e.value));
    if(tag==='desktop')fs.writeFileSync(ROOT+'/.mock-s2.html',(await p.content()).replace(/<script[\s\S]*?<\/script>/g,''));
    await p.screenshot({ path: `${OUT}/asset-credit-2-opens-${tag}.png`, fullPage: tag === 'mobile' });
    await p.close();
  }
  await b.close(); fs.unlinkSync(path.join(ROOT, '.mock-asset-credit.html'));
})().catch(e => { console.error(e); process.exit(1); });

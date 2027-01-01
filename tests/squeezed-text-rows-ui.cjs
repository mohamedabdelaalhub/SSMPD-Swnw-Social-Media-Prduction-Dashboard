// ci:fast
// Owner 2026-12-17 «وليه ظاهر بالشكل دا» (Edge, ~1650px): two list rows stacked their text one word per line —
//   (a) «على حساب الموظف — يتخصم من المرتب» card (employee-debt.js, also «طلب صرف من الدرج» drawer-requests.js): .rse-list put the title
//       in its 56px time column;
//   (b) «الخزائن والورديات» handover list (accountant-workspace.js .fc-ho-list): fixed 170+120+120+200px columns left the description
//       a sliver inside a narrow content area.
// Chromium, the real CSS files, rows with the same markup as the screens, at 390 / 1280 / 1650 and the list in a full, half and third-width
// content column. Checks: the text column is at least 150px wide (or the whole row on a phone) and wraps to at most 3 lines; the amount
// and badges stay on one line; nothing overflows the card; no sideways scroll.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const CSS = ['assets/css/styles.css', 'assets/css/reception-shift-expenses.css', 'assets/css/drawer-requests.css', 'assets/css/employee-debt.css', 'assets/css/finance-today.css'];
const rowA = (t, amt, plan, st) => `<li><span>${t}</span><b dir="ltr">${amt}</b><small>${plan}</small><em class="rdr-st ${st[1]}">${st[0]}</em></li>`;
const cardA = `<section class="rse-card emd-card" data-emd aria-label="على حساب الموظف"><div class="rse-head"><h4>على حساب الموظف <small>— يتخصم من المرتب</small></h4>
  <button type="button" class="btn">تحويل تحصيل لمديونية على الموظف</button></div><p class="rse-note">للإيصال النقدي اللي اتسجل بالغلط ومادخلش فلوس.</p>
  <ul class="rse-list rdr-list" data-row="a">${rowA('خدمة على حساب الموظف — هدى محمد (ابن الموظف) · زيارة 1234', '60', 'مرة واحدة — مرتب يناير', ['مستني موافقة', 'wait'])}
  ${rowA('تحويل تحصيل — كريم عبد الرحمن · زيارة 1180', '1,250', 'أقساط: 3 × 417 من يناير', ['اتوافق', 'ok'])}</ul></section>`;
const rowB = (d, what, to, note, amt, diff, st) => `<div class="fc-ho" data-ho-status="done"><span class="fc-ho-d">${d}<small>اتستلم ${d}</small></span><div class="fc-ho-w"><b>${what}</b><small>إلى ${to}</small>${note}</div><span class="fc-ho-m">${amt} ج.م</span><span>${diff}</span><span class="fc-ho-s"><span class="fc-ho-st is-ok">${st}</span></span></div>`;
const listB = `<div class="fc-ho-list" data-ho-list data-row="b">${rowB('2026-12-17 23:10', 'آخر وردية — خزنة مريم — الحسابات', 'الخزينة الرئيسية', '<small>«استلمت المبلغ في الخزينة الرئيسية»</small>', '4,350', '<span class="fc-ho-diff is-ok">مطابق</span>', 'اتستلم')}
  ${rowB('2026-12-17 15:05', 'نص اليوم — خزنة الاستقبال 2', 'الخزينة الرئيسية', '', '12,800', '<span class="fc-ho-diff is-bad">عجز 50</span>', 'اتستلم')}</div>`;
(async () => {
  const browser = await chromium.launch();
  const fails = [];
  try {
    for (const vw of [390, 1280, 1650]) {
      const page = await browser.newPage({ viewport: { width: vw, height: 900 } });
      await page.route('**/*', r => {
        const u = new URL(r.request().url()), f = path.join(root, u.pathname);
        if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
          <meta name="viewport" content="width=device-width,initial-scale=1">${CSS.map(c => `<link rel="stylesheet" href="/${c}">`).join('')}
          <style>body{margin:0;padding:16px;background:#F3F4F7}.col{margin:0 0 24px;background:#fff;padding:12px;border-radius:14px}</style></head><body>
          ${['full', 'half', 'third'].map(c => `<div class="col" data-col="${c}" style="width:${c === 'full' ? 'auto' : c === 'half' ? (vw - 32) / 2 + 'px' : (vw - 32) / 3 + 'px'}">${cardA}${listB}</div>`).join('')}</body></html>` });
        if (f.startsWith(root) && fs.existsSync(f)) return r.fulfill({ path: f });
        return r.fulfill({ status: 404, body: '' });
      });
      await page.goto('https://rows.test/'); await page.evaluate(() => document.fonts.ready);
      const res = await page.evaluate(() => {
        const out = [];
        document.querySelectorAll('[data-col]').forEach(col => {
          const c = col.getAttribute('data-col'), cw = col.clientWidth;
          const check = (kind, row, text, others) => {
            const r = text.getBoundingClientRect(), lh = parseFloat(getComputedStyle(text).lineHeight) || parseFloat(getComputedStyle(text).fontSize) * 1.5;
            const lines = Math.round(r.height / lh), rowW = row.getBoundingClientRect().width;
            out.push({ kind, col: c, cw, width: Math.round(r.width), lines, rowW: Math.round(rowW),
              nowrapOk: others.every(o => o.getBoundingClientRect().height <= parseFloat(getComputedStyle(o).fontSize) * 2.2),
              inside: row.scrollWidth <= row.clientWidth + 1 });
          };
          col.querySelectorAll('[data-row="a"] li').forEach(li => check('a', li, li.querySelector('span'), [li.querySelector('b'), li.querySelector('em')]));
          col.querySelectorAll('[data-row="b"] .fc-ho').forEach(r => check('b', r, r.querySelector('.fc-ho-w b'), [r.querySelector('.fc-ho-m'), r.querySelector('.fc-ho-st')]));
        });
        return { rows: out, scroll: document.documentElement.scrollWidth <= innerWidth + 1 };
      });
      for (const x of res.rows) {
        // a phone shows one column, so only the full width counts there; text that spans the whole row may wrap freely
        if (vw < 500 && x.col !== 'full') continue;
        const ok = ((x.width >= 150 && x.lines <= 3) || x.width >= x.rowW * 0.9) && x.nowrapOk && x.inside;
        if (!ok) fails.push(`${vw}px ${x.kind} col=${x.col} (${x.cw}px): text ${x.width}px × ${x.lines} lines, row ${x.rowW}px, badges one line=${x.nowrapOk}, inside=${x.inside}`);
      }
      if (!res.scroll) fails.push(vw + 'px: sideways scroll');
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'rows-' + vw + '.png'), fullPage: true });
      await page.close();
    }
    assert.deepEqual(fails, [], 'squeezed rows:\n' + fails.join('\n'));
    console.log('PASS squeezed text rows: «على حساب الموظف» / «طلب صرف من الدرج» rows and the treasury handover list keep a readable text column (≥150px and ≤3 lines, or the whole row) with amounts and badges on one line, at 390 / 1280 / 1650 in full, half and third-width columns.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message || e); process.exit(1); });

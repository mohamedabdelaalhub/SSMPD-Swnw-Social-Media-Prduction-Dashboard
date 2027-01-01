// ci:fast
// Owner 2026-12-23: in «المرتبات والسلف» → «الطلبات» the name and the note printed one letter per line (fixed px columns beside
// minmax(0,…fr) inside a 641–860px list). Every list of that kind, real CSS, long Arabic name + note, at list widths 360…1280:
// the name box is ≥140px wide and ≤3 lines, the row does not overflow sideways.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const CSS = ['styles', 'finance-today', 'booking-cash-view', 'reception-activity-log'].map(n => 'assets/css/' + n + '.css');
const NAME = 'عبد الرحمن محمد عبد المنعم الشرقاوي', NOTE = 'سلفة طارئة لظروف عائلية تتخصم على ثلاث شهور من المرتب · ADV-2030-000123';
const who = `<div class="fc-ho-w"><b class="nm">${NAME}</b><small>${NOTE}</small></div>`;
const ho = (cls, mid) => `<div class="fc-ho-list ${cls}">${mid}</div>`;
const req = `<div class="fc-ho"><span class="fc-ho-d">سلفة على المرتب</span>${who}<span class="fc-ho-m">12,500 ج.م</span><span></span><span class="fc-ho-s"><span class="fc-ho-st">مستني المراجعة</span></span></div>`;
const LISTS = {
  reqs: ho('fc-pr-reqs', req),
  need: `<div class="fc-pr-need">${req.replace('<span class="fc-ho-s"><span class="fc-ho-st">مستني المراجعة</span></span>', '<span class="fc-ho-s"><button class="btn">راجع</button></span>')}</div>`,
  people: ho('fc-pr-list', `<div class="fc-ho fc-pr">${who}<span class="fc-ho-m"><small class="fc-sub">مرتب مستحق</small>5,200</span><span class="fc-ho-m"><small class="fc-sub">سلفة عليه</small>1,000</span><span></span><span class="fc-ho-s"><span class="fc-ho-st">طلب مستني المراجعة</span></span></div>`),
  handover: ho('', `<div class="fc-ho"><span class="fc-ho-d">2030-01-01 23:10</span>${who}<span class="fc-ho-m">12,800 ج.م</span><span><span class="fc-ho-diff">عجز 50</span></span><span class="fc-ho-s"><span class="fc-ho-st">اتستلم</span></span></div>`),
  spend: `<div class="fc-rq-list"><div class="fc-rq"><span class="fc-rq-d">2030-01-01 10:00</span><div class="fc-rq-w"><b class="nm">${NAME}</b><small>${NOTE}</small></div><span class="fc-rq-ref"><bdi>REF-2030-000123456</bdi></span><span class="fc-rq-m">12,500 ج.م</span><span class="fc-rq-s"><span class="fc-rq-st">مستني</span><button class="btn">راجع</button></span></div></div>`,
  handovers: `<div class="bcv-list"><div class="bcv-it"><span class="bcv-d">2030-01-01 10:00</span><div><b class="nm">${NAME}</b><small>${NOTE}</small></div><span class="bcv-m">12,500 ج.م</span><span><span class="bcv-diff">عجز 50</span></span><span><span class="bcv-chip">اتستلم</span></span></div></div>`,
  advances: `<div class="bcv-list"><div class="bcv-it bcv-it3"><div><b class="nm">${NAME}</b><small>${NOTE}</small></div><span class="bcv-m">12,500 ج.م</span><span><span class="bcv-chip">متبقي</span></span><div class="bcv-row-acts"><button class="btn">خصم على خدمة</button><button class="btn">استرداد</button></div></div></div>`,
  log: `<div class="ral-log"><div class="ral-row"><span class="t">10:00</span><span class="who"><b>موظف الاستقبال</b></span><span class="a"><span class="ral-act">تحصيل</span></span><span class="det nm">${NAME} — ${NOTE.slice(0, 40)}</span><span class="doc">طبيب</span><span class="amt" dir="ltr">12,500</span></div></div>`
};
// «اللي مستنيك النهارده»: the card markup of finance-today.js, four hot + four calm cards, at the same list widths
const card = (t, sub, btn, cls, n) => `<div class="ft-task${cls}"><b><span>${t}</span>${n ? `<span class="ft-badge">${n}</span>` : ''}</b><span class="ft-sub">${sub}</span><button type="button" class="btn">${btn}</button></div>`;
const FOUR = [['سلّم كاش لزميل أو للرئيسية', 'تسليم الفلوس من الدرج وتأكيد الاستلام', 'راجع الفروق'], ['الورديات البسيطة', 'تشغيل الورديات من غير خزنة وسيطة', 'افتح'], ['طلبات الصرف', 'مفيش طلبات مستنية موافقتك', 'طلب جديد'], ['جرد الخزينة الرئيسية', 'آخر جرد من يومين', 'اعمل جرد']];
const grid = (cls, hot) => `<div class="ft-tasks${cls}" data-cols="4">${FOUR.map(c => card(c[0], c[1], c[2], hot ? ' is-hot' : ' is-calm', hot ? '3' : '')).join('')}</div>`;
const TASKS = `<section class="ft" dir="rtl">${grid('', true)}<p class="ft-group">كل يوم</p>${grid(' ft-calm', false)}</section>`;
const WIDTHS = [360, 640, 641, 700, 768, 860, 861, 1024, 1280];
(async () => {
  const browser = await chromium.launch(), fails = [];
  try {
    const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
    await page.route('**/*', r => {
      const u = new URL(r.request().url()), f = path.join(root, u.pathname);
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">${CSS.map(c => `<link rel="stylesheet" href="/${c}">`).join('')}<style>body{margin:0}</style></head><body>${WIDTHS.map(w => `<div data-w="${w}" style="width:${w}px">${Object.entries(LISTS).map(([k, h]) => `<div data-k="${k}">${h}</div>`).join('')}${TASKS}</div>`).join('')}</body></html>` });
      if (f.startsWith(root) && fs.existsSync(f)) return r.fulfill({ path: f });
      return r.fulfill({ status: 404, body: '' });
    });
    await page.goto('https://lists.test/'); await page.evaluate(() => document.fonts.ready);
    const rows = await page.evaluate(() => [...document.querySelectorAll('[data-w] [data-k]')].map(box => {
      const n = box.querySelector('.nm'), r = n.getBoundingClientRect(), cs = getComputedStyle(n), lh = parseFloat(cs.lineHeight) || parseFloat(cs.fontSize) * 1.6;
      // the name element may be inline (the log's detail text): measure its box and count its line boxes
      const range = document.createRange(); range.selectNodeContents(n);
      const lines = new Set([...range.getClientRects()].map(x => Math.round(x.top / lh))).size;
      const row = n.closest('.fc-ho,.fc-rq,.bcv-it,.ral-row');
      return { w: +box.parentElement.dataset.w, k: box.dataset.k, width: Math.round(r.width), lines, over: row.scrollWidth - row.clientWidth > 1 || box.scrollWidth - box.clientWidth > 1 };
    }));
    const cards = await page.evaluate(() => [...document.querySelectorAll('[data-w] .ft-task')].map(c => {
      const t = c.querySelector('.ft-sub').getBoundingClientRect(), h = c.querySelector('b').getBoundingClientRect(), b = c.querySelector('.btn').getBoundingClientRect(), k = c.getBoundingClientRect();
      const hit = r => Math.min(r.right, b.right) - Math.max(r.left, b.left) > 1 && Math.min(r.bottom, b.bottom) - Math.max(r.top, b.top) > 1;
      return { w: +c.closest('[data-w]').dataset.w, k: c.querySelector('b span').textContent, text: Math.round(t.width), overlap: hit(t) || hit(h), out: b.left < k.left - 1 || b.right > k.right + 1 };
    }));
    for (const x of cards) if (x.text < 160 || x.overlap || x.out) fails.push(`card «${x.k}» @${x.w}px: text ${x.text}px${x.overlap ? ', button over text' : ''}${x.out ? ', button outside' : ''}`);
    assert.equal(cards.length, WIDTHS.length * 8);
    for (const x of rows) if (x.width < 140 || x.lines > 3 || x.over) fails.push(`${x.k} @${x.w}px: name ${x.width}px × ${x.lines} lines${x.over ? ', overflows' : ''}`);
    assert.equal(rows.length, WIDTHS.length * Object.keys(LISTS).length);
    assert.deepEqual(fails, [], 'collapsed lists:\n' + fails.join('\n'));
    console.log('PASS list name column: 8 lists at 9 widths keep a readable name (≥140px, ≤3 lines) without sideways overflow; «اللي مستنيك» cards keep text ≥160px with the button never over it');
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message || e); process.exit(1); });

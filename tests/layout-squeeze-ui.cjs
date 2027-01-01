// ci:fast
// Layout sweep (owner 2026-12-23): menu open = a wide screen with ~640–700px of content. The squeeze detector must find nothing
// (no letter-per-line text, no narrow column of > 4 lines, no button over text) in the lists and cards that collapsed: the payroll
// requests and employees lists, «مستني موافقتك» cards, doctor accounts, doctor contracts, «حجوزات من غير ساعة», top posts.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const detect = require('./helpers/squeeze-detector.cjs');
const root = path.resolve(__dirname, '..');
const CSS = ['styles', 'finance-today', 'drawer-requests', 'finance-doctors-look', 'reception-auto-book', 'performance-expert'].map(n => 'assets/css/' + n + '.css');
const NAME = 'عبد الرحمن محمد عبد المنعم الشرقاوي', NOTE = 'سلفة طارئة لظروف عائلية تتخصم على ثلاث شهور · ADV-2030-000123';
const who = `<div class="fc-ho-w"><b>${NAME}</b><small>${NOTE}</small></div>`;
const rdr = `<article class="rdr-c rdr-k-advance"><div class="rdr-top"><span class="rdr-av">ع</span><div class="rdr-nm"><b>${NAME}</b><small>سلفة موظف · طلبها استقبال — دعاء · <span dir="ltr">08/12 11:00</span></small></div><div class="rdr-amt" dir="ltr">12,500<small> جنيه</small></div></div><div class="rdr-why">${NOTE}</div><div class="rdr-act"><button class="btn rdr-ok">موافقة</button><button class="btn rdr-no">رفض</button></div></article>`;
const HTML = {
  payroll: `<div class="fc-ho-list fc-pr-reqs"><div class="fc-ho"><span class="fc-ho-d">سلفة</span>${who}<span class="fc-ho-m">12,500 ج.م</span><span></span><span class="fc-ho-s"><span class="fc-ho-st">مستني المراجعة</span></span></div></div><div class="fc-ho-list fc-pr-list"><div class="fc-ho fc-pr">${who}<span class="fc-ho-m">5,200</span><span class="fc-ho-m">1,000</span><span></span><span class="fc-ho-s"><span class="fc-ho-st">طلب مستني المراجعة</span></span></div></div>`,
  approvals: `<div class="rdr-cards">${rdr}${rdr}</div>`,
  accounts: `<div class="dav2"><div class="dav2-list"><div class="dav2-head"><span>الدكتور</span><span>يتصرف له دلوقتي</span><span>مستني فلوس</span><span>اتصرف له</span><span></span></div><div class="dav2-row"><div class="dav2-who"><button class="dav2-name">د. ${NAME}</button><small>باطنة</small></div><div class="dav2-nums"><div class="dav2-num ok"><span>يتصرف له دلوقتي</span><b>125,000</b></div><div class="dav2-num wait"><span>مستني فلوس</span><b>300,000</b></div><div class="dav2-num"><span>اتصرف له</span><b>100,000</b></div></div><div class="dav2-acts"><button class="btn btn-primary">اصرف</button><button class="btn ghost">📄 كشف الحساب</button></div></div></div></div>`,
  contracts: `<div class="dcv2-list"><div class="dcv2-doc attn"><div class="dcv2-row"><span class="dcv2-av">د</span><div class="dcv2-who"><b>د. ${NAME}</b><small class="dcv2-sub">EMP-000012</small></div><div class="dcv2-c dcv2-dept">علاج طبيعي</div><div class="dcv2-c">11</div><div class="dcv2-c">20% – 50%</div><div class="dcv2-c"><span class="dcv2-pill v">11 ساري</span></div><div class="dcv2-act"><button class="btn dcv2-go">إرسال 11 للتوقيع</button></div><span class="dcv2-chev">‹</span></div></div></div>`,
  booking: `<div class="rx-ab-modal"><article class="rx-ab-item rx-ab-time"><div class="rx-ab-head"><div class="rx-ab-nm"><strong>${NAME}</strong> <span class="rx-ab-kind rx-ab-kn">جديد</span></div><div class="rx-ab-sub"><bdi dir="ltr">+20 10 0000 0000</bdi> · 34 سنة · <bdi dir="ltr">P-2030-000000</bdi></div><div class="rx-ab-meta">د. هبة · بدون ميعاد</div></div><div class="rx-ab-pick"><p class="rx-ab-sub">جاري تحميل الأوقات الفاضية…</p><div class="rx-actions"><label class="rx-ab-pl">وقت تاني في نفس اليوم <input type="time"></label><button class="btn btn-primary">سجّل في الوقت ده</button><button class="btn">حجز إضافي فوق الجدول</button><button class="btn">ميعاد يدوي</button><button class="btn">تواصل مع المريض للتأجيل</button></div></div><div class="rx-actions"><button class="btn rx-ab-dismiss">تجاهل</button></div></article></div>`,
  posts: `<div class="pf-shell calm" style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px">${[1, 2].map(() => `<div style="padding:16px"><button type="button" class="pfc-post"><span class="pfc-thumb">▶</span><span class="pfc-grow"><span class="pfc-tt">عرض جلسات العلاج الطبيعي بسعر خاص</span><span class="pfc-meta"><span class="pfc-pg">سونو</span> فيديو / ريل</span></span><span class="pfc-nums"><span><b>10.4k</b><small>وصول</small></span><span><b>8.4%</b><small>تفاعل</small></span></span></button></div>`).join('')}</div>`
};
(async () => {
  const browser = await chromium.launch(), fails = [];
  try {
    for (const [vw, content] of [[1050, 660], [1050, 700], [390, 370], [1440, 1100]]) {
      const page = await browser.newPage({ viewport: { width: vw, height: 900 } });
      await page.route('**/*', r => {
        const u = new URL(r.request().url()), f = path.join(root, u.pathname);
        if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">${CSS.map(c => `<link rel="stylesheet" href="/${c}">`).join('')}<style>body{margin:0}</style></head><body><div style="width:${content}px">${Object.entries(HTML).map(([k, h]) => `<section data-k="${k}">${h}</section>`).join('')}</div></body></html>` });
        if (f.startsWith(root) && fs.existsSync(f)) return r.fulfill({ path: f });
        return r.fulfill({ status: 404, body: '' });
      });
      await page.goto('https://squeeze.test/'); await page.evaluate(() => document.fonts.ready);
      for (const x of await page.evaluate(detect)) fails.push(`${vw}/${content}: ${x.kind} ${x.el} ${x.width}px ×${x.lines} «${x.text}»`);
      await page.close();
    }
    assert.deepEqual(fails, [], 'squeezed layout:\n' + fails.join('\n'));
    console.log('PASS layout squeeze sweep: 7 lists/card sets at 390 and 660/700/1100px content — no letter-per-line text, no squeezed column, no button over text');
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message || e); process.exit(1); });

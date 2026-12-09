// Guide kit (owner 2026-12-08 «دليلين محترمين»): numbered call-outs on real screenshots + the A4 PDF in the style of
// docs/guides/booking-guide-v1 (branch claude/guide-style-ref). Used by docs/guides/*/make.cjs. Test data only.
const path = require('path'), fs = require('fs');
const ROOT = path.resolve(__dirname, '..', '..', '..');
// marks: [{sel, n, nth?, pad?, side?}] — a red rounded outline around the element + a numbered circle on its corner
async function mark(page, marks) {
  await page.evaluate(ms => {
    document.querySelectorAll('[data-gk]').forEach(x => x.remove());
    ms.forEach(m => {
      const list = Array.from(document.querySelectorAll(m.sel)).filter(e => e.offsetParent || e.getClientRects().length);
      const el = list[m.nth || 0]; if (!el) { console.warn('guide-kit: no element for ' + m.sel); return; }
      const r = el.getBoundingClientRect(), pad = m.pad == null ? 4 : m.pad;
      const box = document.createElement('div'); box.setAttribute('data-gk', '');
      Object.assign(box.style, { position: 'fixed', left: (r.left - pad) + 'px', top: (r.top - pad) + 'px', width: (r.width + pad * 2) + 'px', height: (r.height + pad * 2) + 'px',
        border: '3px solid #F15A22', borderRadius: '12px', zIndex: 2147483646, pointerEvents: 'none', boxShadow: '0 0 0 3px rgba(241,90,34,.18)' });
      const dot = document.createElement('div'); dot.setAttribute('data-gk', ''); dot.textContent = m.n;
      const left = m.side === 'left' ? r.left - pad - 16 : r.right + pad - 16;
      Object.assign(dot.style, { position: 'fixed', left: Math.max(2, Math.min(innerWidth - 34, left)) + 'px', top: Math.max(2, r.top - pad - 16) + 'px', width: '32px', height: '32px',
        borderRadius: '50%', background: '#F15A22', color: '#fff', font: '700 18px/32px system-ui,sans-serif', textAlign: 'center', zIndex: 2147483647, pointerEvents: 'none',
        boxShadow: '0 2px 6px rgba(0,0,0,.25)', border: '2px solid #fff' });
      document.body.append(box, dot);
    });
  }, marks);
}
async function clear(page) { await page.evaluate(() => document.querySelectorAll('[data-gk]').forEach(x => x.remove())); }
function css() {
  const f = p => 'file://' + path.join(ROOT, p);
  return `@font-face{font-family:"BV";src:url("${f('assets/fonts/BigVesta-Regular.woff2')}")}
@font-face{font-family:"BV";font-weight:700;src:url("${f('assets/fonts/BigVesta-Bold.woff2')}")}
@font-face{font-family:"HK";src:url("${f('assets/fonts/Hiragino-W3.woff2')}");unicode-range:U+0030-0039,U+0041-007A}
@page{size:A4;margin:14mm 14mm 12mm}
body{font-family:"HK","BV",sans-serif;color:#16212E;margin:0;font-size:13pt;line-height:1.75}
.cover{height:240mm;display:flex;flex-direction:column;justify-content:center;align-items:center;text-align:center;page-break-after:always}
.cover img{width:62mm;margin-bottom:14mm}.cover h1{color:#0F369D;font-size:30pt;margin:0}.cover p{color:#555;font-size:14pt}
.toc{page-break-after:always}.toc h2{color:#0F369D}.toc ol{padding-right:6mm}.toc li{margin-bottom:1.2mm}
.step{page-break-inside:avoid;page-break-after:always;display:flex;gap:9mm;align-items:flex-start}
.step img{width:88mm;border:1px solid #d9dfeb;border-radius:4mm;box-shadow:0 1mm 3mm rgba(0,0,0,.08)}
.txt{flex:1}.num{display:inline-block;background:#0F369D;color:#fff;border-radius:50%;width:9mm;height:9mm;text-align:center;line-height:9mm;font-weight:700;margin-left:2mm}
.k{display:inline-block;background:#F15A22;color:#fff;border-radius:50%;width:6.5mm;height:6.5mm;text-align:center;line-height:6.5mm;font-weight:700;font-size:10pt;margin-left:1.5mm}
h2{color:#0F369D;font-size:16pt;margin:0 0 3mm}ul,ol{margin:0;padding-right:5mm}li{margin-bottom:1.4mm}
.tip{background:#FFF3EC;border-right:4px solid #F15A22;padding:3mm 4mm;border-radius:2mm;margin-top:3mm;font-size:11pt}
.warn{background:#FDF0EE;border-right:4px solid #D0402A;padding:3mm 4mm;border-radius:2mm;margin-top:3mm;font-size:11pt}
.ok{background:#E8F7F8;border-right:4px solid #00B0BD;padding:3mm 4mm;border-radius:2mm;margin-top:3mm;font-size:11pt}
.say{background:#F4F7FC;border:1px solid #D5DEEE;border-radius:3mm;padding:2mm 4mm;margin:1.5mm 0;font-size:12pt}
.page{page-break-after:always}`;
}
function html(title, sub, toc, sections) {
  return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>${title}</title><style>${css()}</style></head><body>
<div class="cover"><img src="file://${path.join(ROOT, 'assets/img/logo.svg')}"><h1>${title}</h1><p>${sub}</p></div>
${toc ? `<div class="toc"><h2>المحتوى</h2><ol>${toc.map(t => '<li>' + t + '</li>').join('')}</ol></div>` : ''}
${sections.join('\n')}
</body></html>`;
}
function step({ img, n, title, items, tip, warn, ok, extra }) {
  return `<div class="step">${img ? `<img src="${img}">` : ''}<div class="txt"><h2>${n ? `<span class="num">${n}</span>` : ''}${title}</h2>${items && items.length ? '<ul>' + items.map(i => '<li>' + i + '</li>').join('') + '</ul>' : ''}${extra || ''}${tip ? `<div class="tip">${tip}</div>` : ''}${warn ? `<div class="warn">${warn}</div>` : ''}${ok ? `<div class="ok">${ok}</div>` : ''}</div></div>`;
}
async function pdf(browser, htmlFile, pdfFile) {
  const p = await browser.newPage(); await p.goto('file://' + htmlFile); await p.evaluate(() => document.fonts.ready);
  await p.waitForTimeout(300); await p.pdf({ path: pdfFile, format: 'A4', printBackground: true, preferCSSPageSize: true }); await p.close();
}
module.exports = { mark, clear, html, step, pdf, ROOT };

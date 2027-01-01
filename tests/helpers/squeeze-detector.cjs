// Finds squeezed text in a rendered page (owner 2026-12-23): a text box under 90px wide wrapping to more than 4 lines, text printed
// about one letter per line, and a button drawn over text. `await page.evaluate(detectSqueezed)` → list of findings.
module.exports = function detectSqueezed() {
  const out = [], seen = e => { const s = getComputedStyle(e); return s.visibility !== 'hidden' && s.display !== 'none' && +s.opacity !== 0; };
  const name = e => { const p = []; for (let x = e; x && x !== document.body && p.length < 3; x = x.parentElement) p.unshift(x.tagName.toLowerCase() + (x.classList.length ? '.' + [...x.classList].slice(0, 2).join('.') : '')); return p.join(' > '); };
  const texts = [];
  for (const e of document.body.querySelectorAll('*')) {
    if (/^(SCRIPT|STYLE|OPTION|SELECT|TEXTAREA|svg)$/i.test(e.tagName) || e.closest('svg')) continue;
    const nodes = [...e.childNodes].filter(n => n.nodeType === 3 && n.textContent.trim());
    if (!nodes.length || !e.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) || !seen(e)) continue;
    const rects = []; for (const n of nodes) { const r = document.createRange(); r.selectNodeContents(n); rects.push(...r.getClientRects()); }
    const good = rects.filter(r => r.width > 0 && r.height > 0); if (!good.length) continue;
    const lines = new Set(good.map(r => Math.round(r.top / 4))).size, box = e.getBoundingClientRect(), t = nodes.map(n => n.textContent.trim()).join(' ');
    if (box.width <= 1) continue;                       // screen-reader-only text
    if (box.width < 90 && lines > 4) out.push({ kind: 'narrow', el: name(e), width: Math.round(box.width), lines, text: t.slice(0, 40) });
    else if (lines >= 4 && t.replace(/\s/g, '').length / lines <= 2) out.push({ kind: 'letters', el: name(e), width: Math.round(box.width), lines, text: t.slice(0, 40) });
    texts.push({ e, rects: good, t });
  }
  const floating = e => { for (let x = e; x && x !== document.body; x = x.parentElement) { const p = getComputedStyle(x).position; if (p === 'fixed' || p === 'absolute' || p === 'sticky') return true; } return false; };
  for (const b of document.body.querySelectorAll('button,.btn')) {
    if (!b.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) || floating(b)) continue;
    const r = b.getBoundingClientRect(); if (!r.width) continue;
    for (const x of texts) {
      if (b.contains(x.e) || x.e.contains(b) || floating(x.e)) continue;
      if (x.rects.some(q => Math.min(q.right, r.right) - Math.max(q.left, r.left) > 4 && Math.min(q.bottom, r.bottom) - Math.max(q.top, r.top) > 4)) {
        out.push({ kind: 'overlap', el: name(b), width: Math.round(r.width), lines: 0, text: (b.textContent.trim() + ' ⇆ ' + x.t).slice(0, 60) }); break;
      }
    }
  }
  return out;
};

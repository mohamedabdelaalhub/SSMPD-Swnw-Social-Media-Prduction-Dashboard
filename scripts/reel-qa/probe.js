/* Reel QA probe — runs INSIDE the Playwright page of a reel scene / cover (owner complaint 2026-12-08, reel
   «وجع الأذن عند طفلك؟»: wrong font, cards and text on top of each other). Inject it once:
     await page.addScriptTag({ path: 'scripts/reel-qa/probe.js' });
   then at every sampled time (after setting the animations' currentTime):
     samples.push(await page.evaluate(t => SwnwReelQA.probe(t), t));
   and save {"samples": samples} as probe.json for scripts/reel-qa/reel_qa.py --probe probe.json.
   It only MEASURES (fonts in use / loaded, visible text & card boxes, logo + caption boxes); reel_qa.py decides. */
(function () {
  function effOpacity(el) {
    var o = 1;
    for (var e = el; e && e.nodeType === 1; e = e.parentElement) {
      var cs = getComputedStyle(e);
      if (cs.display === 'none' || cs.visibility === 'hidden') return 0;
      o *= parseFloat(cs.opacity || '1');
    }
    return o;
  }
  function ownText(el) {
    var t = '';
    for (var n = el.firstChild; n; n = n.nextSibling) if (n.nodeType === 3) t += n.nodeValue; else if (n.nodeName === 'BR') t += ' ';
    return t.replace(/\s+/g, ' ').trim();
  }
  function firstFamily(ff) { return String(ff || '').split(',')[0].replace(/["']/g, '').trim(); }
  function pathOf(el) {
    var p = [];
    for (var e = el; e && e.nodeType === 1 && e !== document.body; e = e.parentElement) {
      var i = 0; for (var s = e; (s = s.previousElementSibling);) i++;
      p.unshift(e.tagName.toLowerCase() + ':' + i);
    }
    return p.join('/');
  }
  function role(el) {
    var q = el.getAttribute('data-qa');
    if (q) return q;
    var c = (typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '');
    if (/(^|\s|-)logo(\s|-|$)/i.test(c) || (el.tagName === 'IMG' && /logo/i.test(el.getAttribute('src') || ''))) return 'logo';
    if (/(^|\s)(cap|caption|capt|caption-pill)(\s|$)/i.test(c)) return 'caption';
    if (/(^|\s)(card|panel|pill|chip|btn|button|row|bubble|ring|step|quote|tag)(\s|-|$)/i.test(c)) return 'card';
    return '';
  }
  function probe(t) {
    var W = innerWidth, H = innerHeight, blocks = [], used = {};
    var all = document.body ? document.body.querySelectorAll('*') : [];
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (/^(SCRIPT|STYLE|HEAD|META|LINK|TITLE|BR)$/.test(el.tagName)) continue;
      var op = effOpacity(el);
      if (op < 0.1) continue;
      var r = el.getBoundingClientRect();
      if (r.width < 2 || r.height < 2) continue;
      var txt = ownText(el), rl = role(el);
      if (txt) {
        var fam = firstFamily(getComputedStyle(el).fontFamily);
        used[fam] = used[fam] || txt.slice(0, 40);
      }
      if (!txt && !rl) continue;
      blocks.push({ path: pathOf(el), kind: txt ? 'text' : rl, role: rl, text: txt.slice(0, 60), opacity: Math.round(op * 100) / 100,
        x: Math.round(r.left), y: Math.round(r.top), w: Math.round(r.width), h: Math.round(r.height) });
    }
    var faces = [];
    if (document.fonts) document.fonts.forEach(function (f) { faces.push({ family: firstFamily(f.family), weight: String(f.weight), status: f.status }); });
    return { t: t == null ? null : t, width: W, height: H, faces: faces,
      used: Object.keys(used).map(function (k) { return { family: k, sample: used[k] }; }), blocks: blocks };
  }
  window.SwnwReelQA = { probe: probe };
})();

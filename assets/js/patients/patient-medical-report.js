/* «التقرير الطبي» v2 (owner 2026-12-15, sample approved). The form, the list in the patient file, the A4 print and the real PDF.
   Who writes / who approves (owner: «الريسبشن يقدر يكتب التقرير من ورقة الدكتور، وواحد بس من الدكتور أو المدير أو السوبر أدمن يعتمده»):
     • the report's own doctor, the general manager and the super admin approve — what they write is approved at once;
     • reception (role) and archive-reception accounts write a report «مستني اعتماد», edit it only while it waits, never approve it,
       and print / download it only after it is approved;
     • the server enforces all of it (migration 20261215900000_medical_report_v2: RLS + trigger medical_report_guard +
       rpc medical_report_approve / medical_report_context) — the screen only hides what the server would refuse (rule 9).
   Print: A4, the letterhead header + footer on EVERY page, «صفحة X من Y» above the footer, «تابع تقرير طبي …» on page 2+,
   pages cut between text lines (never through one), the signature once at the end and never apart from the last lines.
   PDF: the same pages drawn with html2canvas 1.4.1 + jsPDF 2.5.1 (cdnjs, as finance-shift-movements.js); if they cannot load,
   the print window opens instead («حفظ كـ PDF» there). Fonts + letterhead come from this same site (assets/fonts, assets/img). */
(function () {
  'use strict';
  var MONTHS_AR = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  var MONTHS_EN = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  var MM = 96 / 25.4; // CSS px per mm
  var CAP_FIRST = 192, CAP_NEXT = 180; // the text window: page 1 from 60mm, later pages from 72mm, all end 45mm above the bottom
  var LANGS = { ar: 'عربي', en: 'English', both: 'الاتنين' };
  var PDF_LIBS = [['https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js', function () { return typeof window.html2canvas === 'function'; }],
    ['https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js', function () { return !!(window.jspdf && window.jspdf.jsPDF); }]];

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(msg, kind) { var T = window.SSMPDToast; if (T && T.show) T.show(msg, kind); else if (typeof window.alert === 'function') window.alert(msg); }
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function today() { var d = new Date(); return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); }
  function ymd(v) { var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(v || '')); return m ? m[1] + '-' + m[2] + '-' + m[3] : today(); }
  function parts(v) { var s = ymd(v).split('-'); return [Number(s[0]), Number(s[1]), Number(s[2])]; }
  function dateAr(v) { var p = parts(v); return p[2] + ' ' + MONTHS_AR[p[1] - 1] + ' ' + p[0]; }
  function dateEn(v) { var p = parts(v); return p[2] + ' ' + MONTHS_EN[p[1] - 1] + ' ' + p[0]; }
  function shortAr(v) { var p = parts(v); return p[2] + ' ' + MONTHS_AR[p[1] - 1] + (p[0] !== new Date().getFullYear() ? ' ' + p[0] : ''); }
  // the doctor's account reads formal Arabic, everybody else the usual wording: one switch, SSMPDRoles.say (roles.js)
  function say(egyptian, formal) { var R = window.SSMPDRoles; return R && R.say ? R.say(egyptian, formal) : egyptian; }
  function clean(s) { return String(s == null ? '' : s).replace(/\r\n?/g, '\n').replace(/^\n+|\s+$/g, ''); }

  // ---------- who can do what (mirrors the SQL; the server decides) ----------
  function roleOk(me, r) { var R = window.SSMPDRoles; return !!(me && (R && R.hasRole ? R.hasRole(me, r) : me.role === r)); }
  // before the server context arrives: the same rules from the logged-in account (doctor keys unknown → [])
  function clientCtx(me) {
    var all = roleOk(me, 'super_admin') || roleOk(me, 'general_manager');
    var manage = !!(me && (me.role === 'super_admin' || me.role === 'general_manager'));
    return { can_write: canWriteClient(me), approve_all: all, full_archive: !!(me && me.has_archive_access) || manage || roleOk(me, 'super_admin'),
      my_doctor_keys: [], doctors: [], en: {}, client: true };
  }
  function canWriteClient(me) {
    if (!me) return false;
    return !!(me.has_archive_access || me.has_archive_reception_access || me.role === 'super_admin' || me.role === 'general_manager' ||
      roleOk(me, 'super_admin') || roleOk(me, 'reception') || roleOk(me, 'sono_doctor'));
  }
  function isApproved(r) { return !r || (r.status || 'approved') === 'approved'; }
  function canApprove(ctx, r) {
    if (!ctx) return false;
    if (ctx.approve_all) return true;
    var k = r && r.doctor_key; return !!(k && (ctx.my_doctor_keys || []).indexOf(k) >= 0);
  }
  function createStatus(ctx, doctorKey) { return canApprove(ctx, { doctor_key: doctorKey }) ? 'approved' : 'pending'; }
  function canEdit(ctx, r, me) {
    if (!ctx || !r) return false;
    if (canApprove(ctx, r)) return true;
    if (isApproved(r) || !ctx.can_write) return false;
    return !!(ctx.full_archive || (me && r.created_by && String(r.created_by) === String(me.id)));
  }
  // a pending report goes out only to the people who could approve it (or the full archive) — with the «مسودة» watermark
  function canPrint(ctx, r) { return isApproved(r) || canApprove(ctx, r) || !!(ctx && ctx.full_archive); }
  // the treating doctor's read-only file (20261227160000): the server takes a new report from him under his OWN doctor name only (RLS «medical reports write» →
  // medical_report_is_my_doctor, 20261215900000), so only his name is offered, and without one there is no «new report» button
  function ownOnly(patient) { return !!(patient && patient._access && patient._access.read_only); }
  function docsFor(ctx, patient) { var d = (ctx && ctx.doctors) || []; return ownOnly(patient) ? d.filter(function (x) { return (ctx.my_doctor_keys || []).indexOf(x.key) >= 0; }) : d; }
  function canCreate(ctx, patient) { return !!(ctx && ctx.can_write && (!ownOnly(patient) || docsFor(ctx, patient).length)); }
  function canDelete(ctx) { return !!(ctx && ctx.full_archive); }
  function statusLabel(r) { return isApproved(r) ? 'معتمد' : say('مستني اعتماد', 'بانتظار الاعتماد'); }

  // ---------- names ----------
  function lang(r) { return r && (r.language === 'en' || r.language === 'both') ? r.language : 'ar'; }
  function safe(s) { return String(s == null ? '' : s).replace(/[\\/:*?"<>|\u0000-\u001f]+/g, '-').replace(/\s+/g, ' ').trim(); }
  function docEn(r) { return clean(r.doctor_name_en) || clean(r.doctor_name); }
  function specEn(r) { return clean(r.specialty_en) || clean(r.specialty); }
  function baseName(r, patient) {
    var L = lang(r), pt = clean(patient && patient.full_name) || 'مريض', d = ymd(r.report_date);
    var parts_ = L === 'en' ? ['Medical Report', pt, docEn(r), d] : [L === 'both' ? 'تقرير طبي (عربي وإنجليزي)' : 'تقرير طبي', pt, clean(r.doctor_name), d];
    return parts_.filter(Boolean).map(safe).filter(Boolean).join(' - ');
  }
  function fileName(r, patient) { return baseName(r, patient) + '.pdf'; }

  // ---------- the document (one column, 180mm) ----------
  function ageAr(p) { var a = p && p.age; return a == null || a === '' ? '' : a + ' سنة'; }
  function ageEn(p) { var a = p && p.age; return a == null || a === '' ? '' : a + (Number(a) === 1 ? ' year' : ' years'); }
  function arBlock(r, p, compact) {
    var sp = clean(r.specialty), meta = ['<b>المريض:</b> ' + esc(clean(p.full_name))];
    if (ageAr(p)) meta.push('<b>العمر:</b> ' + esc(ageAr(p)));
    meta.push('<b>التاريخ:</b> ' + esc(dateAr(r.report_date)));
    return '<section class="ar">' +
      '<h1 class="' + (compact ? 'sm' : '') + '" data-mr-atom="next">تقرير طبي' + (sp ? ' - ' + esc(sp) : '') + '</h1>' +
      '<p class="meta" data-mr-atom="next">' + meta.join(' · ') + '</p>' +
      '<div class="txt">' + esc(clean(r.body_text)) + '</div>' +
      '<div class="sw" data-mr-atom="prev"><div class="sign"><div>الطبيب المعالج</div><b>' + esc(clean(r.doctor_name)) + '</b>' +
      (sp ? '<div class="ssp">' + esc(sp) + '</div>' : '') + (compact ? '' : '<div class="ln">التوقيع</div>') + '</div></div></section>';
  }
  function enBlock(r, p) {
    var sp = specEn(r), meta = ['<b>Patient:</b> <span class="bv">' + esc(clean(p.full_name)) + '</span>'];
    if (ageEn(p)) meta.push('<b>Age:</b> ' + esc(ageEn(p)));
    meta.push('<b>Date:</b> ' + esc(dateEn(r.report_date)));
    return '<section class="lt" dir="ltr">' +
      '<h1 data-mr-atom="next">Medical Report' + (sp ? ' - ' + esc(sp) : '') + '</h1>' +
      '<p class="meta" data-mr-atom="next">' + meta.join(' · ') + '</p>' +
      '<div class="txt">' + esc(clean(r.body_text_en)) + '</div>' +
      '<p data-mr-atom="both">Sincerely,</p>' +
      '<div class="sign" data-mr-atom="prev"><div>Treating physician</div><b>' + esc(docEn(r)) + '</b>' +
      (sp ? '<div class="ssp">' + esc(sp) + '</div>' : '') + '<div class="ln">Signature</div></div></section>';
  }
  function docHtml(r, p) {
    var L = lang(r); p = p || {};
    if (L === 'en') return '<div class="mr-doc">' + enBlock(r, p) + '</div>';
    if (L === 'both') return '<div class="mr-doc both">' + arBlock(r, p, true) + '<hr data-mr-atom="next">' + enBlock(r, p) + '</div>';
    return '<div class="mr-doc">' + arBlock(r, p, false) + '</div>';
  }
  function abs(path) { try { return new URL(path, document.baseURI).href; } catch (e) { return path; } }
  function pageCss() {
    var f = function (n) { return "url('" + abs('assets/fonts/' + n + '.woff2') + "') format('woff2')"; };
    return "@font-face{font-family:'MR BV';font-weight:400;src:" + f('BigVesta-Regular') + "}" +
      "@font-face{font-family:'MR BV';font-weight:700;src:" + f('BigVesta-Bold') + "}" +
      "@font-face{font-family:'MR HK';font-weight:400;src:" + f('Hiragino-W3') + "}" +
      "@font-face{font-family:'MR HK';font-weight:600;src:" + f('Hiragino-W6') + "}" +
      "@font-face{font-family:'MR HK';font-weight:800;src:" + f('Hiragino-W8') + "}" +
      '@page{size:A4;margin:0}' +
      'html,body{margin:0;padding:0;background:#e9edf3;color:#16212e;-webkit-print-color-adjust:exact;print-color-adjust:exact}' +
      '.mr-measure{position:absolute;top:0;left:0;width:180mm;visibility:hidden}' +
      ".mr-doc{width:180mm;font-family:'MR BV',Tahoma,sans-serif}" +
      ".mr-doc .ar{direction:rtl;font:12pt/1.9 'MR BV',Tahoma,sans-serif;text-align:right}" +
      ".mr-doc .lt{direction:ltr;font:600 12pt/1.75 'MR HK','MR BV',Arial,sans-serif;text-align:left}" +
      ".mr-doc h1{font-size:21pt;line-height:1.2;color:#0f369d;margin:0 0 5mm;padding-bottom:3mm;border-bottom:.6pt solid #bbb;font-weight:700}" +
      ".mr-doc .lt h1{font-weight:800;font-family:'MR HK',Arial,sans-serif;font-size:19pt}" +
      '.mr-doc h1.sm{font-size:16pt}' +
      '.mr-doc.both .ar,.mr-doc.both .lt{font-size:11pt}.mr-doc.both .txt{margin:3mm 0}.mr-doc.both .ar .sign{margin-top:4mm}' +
      '.mr-doc.both .lt .sign{margin-top:6mm}.mr-doc.both .lt .ln{margin-top:9mm}.mr-doc.both h1{margin-bottom:3mm}' +
      '.mr-doc p{margin:0 0 1mm}.mr-doc .txt{margin:5mm 0;white-space:pre-wrap;overflow-wrap:anywhere}' +
      '.mr-doc b{font-weight:700}.mr-doc .lt b{font-weight:600}' +
      ".mr-doc .bv{font-family:'MR BV',Tahoma,sans-serif;direction:rtl;unicode-bidi:isolate}" +
      '.mr-doc .sign{width:62mm;text-align:center;margin-top:10mm}' +
      '.mr-doc .sw{direction:ltr}.mr-doc .ar .sign{direction:rtl;margin-left:0;margin-right:auto}.mr-doc .lt .sign{margin-left:auto;margin-right:0}' +
      '.mr-doc .ln{border-top:.6pt solid #999;margin-top:12mm;padding-top:1.5mm;font-size:9.5pt;color:#666}' +
      '.mr-doc .ssp{font-size:9.5pt;color:#555}' +
      '.mr-doc hr{border:0;border-top:.8pt dashed #f15a22;margin:4mm 0}' +
      '.mr-page{position:relative;width:210mm;height:297mm;overflow:hidden;background:#fff;margin:6mm auto;box-shadow:0 2px 12px rgba(15,54,157,.15)}' +
      '.mr-page .hd{position:absolute;top:0;left:0;width:100%;display:block}' +
      '.mr-page .ft{position:absolute;bottom:0;left:0;width:100%;display:block}' +
      '.mr-page .win{position:absolute;left:50%;width:180mm;margin-left:-90mm;overflow:hidden}' +
      '.mr-page .win .mr-doc{position:absolute;left:0;right:0}' +
      ".mr-page .cont,.mr-page .pn{position:absolute;left:15mm;right:15mm;text-align:center;font:9pt/1.4 'MR BV',Tahoma,sans-serif}" +
      ".mr-page.en .cont,.mr-page.en .pn{font-family:'MR HK',Arial,sans-serif}" +
      '.mr-page .cont{top:64.5mm;color:#0f369d}' +
      '.mr-page .pn{bottom:40.5mm;color:#777}' +
      ".mr-page .wm{position:absolute;top:50%;left:50%;transform:translate(-50%,-50%) rotate(-30deg);font:700 110pt/1 'MR BV',Tahoma,sans-serif;color:rgba(15,54,157,.07);white-space:nowrap;pointer-events:none}" +
      '@media print{html,body{background:#fff}.mr-page{width:100%;margin:0;box-shadow:none;break-after:page;page-break-after:always}' +
      '.mr-page:last-child{break-after:auto;page-break-after:auto}}';
  }
  function shellHtml(r, p, title) {
    return '<!doctype html><html lang="' + (lang(r) === 'en' ? 'en' : 'ar') + '"><head><meta charset="utf-8"><title>' + esc(title) + '</title><style>' + pageCss() + '</style></head>' +
      '<body><div class="mr-measure">' + docHtml(r, p) + '</div><div class="mr-pages"></div></body></html>';
  }

  // ---------- pagination ----------
  // boxes: [{top, bottom, keep:'next'|'prev'|'both'|''}] in document order (px from the top of the column).
  // Units = boxes held together (a title with its meta line and the first text line; the signature with the last lines).
  // A page ends between two units, half way through the gap — never through a line. Returns [{start, end}].
  function units(boxes, maxH) {
    var out = [], cur = null;
    boxes.forEach(function (b, i) {
      var prev = boxes[i - 1];
      var join = cur && ((prev && (prev.keep === 'next' || prev.keep === 'both')) || b.keep === 'prev' || b.keep === 'both');
      if (join) { cur.bottom = Math.max(cur.bottom, b.bottom); cur.parts.push(b); }
      else { cur = { top: b.top, bottom: b.bottom, parts: [b] }; out.push(cur); }
    });
    // a held group taller than a page is let go (its lines are cut between, one by one)
    return out.reduce(function (acc, u) {
      if (u.bottom - u.top > maxH && u.parts.length > 1) u.parts.forEach(function (b) { acc.push({ top: b.top, bottom: b.bottom, parts: [b] }); });
      else acc.push(u);
      return acc;
    }, []);
  }
  function paginate(boxes, total, capFirst, capNext) {
    capFirst = capFirst || CAP_FIRST * MM; capNext = capNext || CAP_NEXT * MM;
    var us = units((boxes || []).slice().sort(function (a, b) { return a.top - b.top; }), capNext);
    var pages = [], start = 0, prevBottom = 0, onPage = 0;
    us.forEach(function (u) {
      var cap = pages.length ? capNext : capFirst;
      if (onPage && u.bottom - start > cap) {
        var cut = Math.min((prevBottom + u.top) / 2, start + cap);
        if (cut < prevBottom) cut = prevBottom;
        pages.push({ start: start, end: cut }); start = cut; onPage = 0;
      }
      prevBottom = Math.max(prevBottom, u.bottom); onPage++;
    });
    pages.push({ start: start, end: Math.max(total || 0, prevBottom) });
    return pages;
  }
  function measure(doc) {
    var col = doc.querySelector('.mr-measure .mr-doc'); if (!col) return { boxes: [], total: 0 };
    var top0 = col.getBoundingClientRect().top, boxes = [];
    Array.prototype.forEach.call(col.querySelectorAll('[data-mr-atom], .txt'), function (el) {
      if (!el.classList.contains('txt')) {
        var r = el.getBoundingClientRect(); boxes.push({ top: r.top - top0, bottom: r.bottom - top0, keep: el.getAttribute('data-mr-atom') || '' }); return;
      }
      var lines = [], walker = doc.createTreeWalker(el, 4), n, range = doc.createRange();
      while ((n = walker.nextNode())) {
        range.selectNodeContents(n);
        Array.prototype.forEach.call(range.getClientRects(), function (q) {
          if (q.height <= 0) return;
          var t = q.top - top0, b = q.bottom - top0, line = null;
          for (var i = 0; i < lines.length; i++) if (Math.abs(lines[i].top - t) < 3) { line = lines[i]; break; }
          if (line) { line.top = Math.min(line.top, t); line.bottom = Math.max(line.bottom, b); } else lines.push({ top: t, bottom: b, keep: '' });
        });
      }
      lines.sort(function (a, b) { return a.top - b.top; }).forEach(function (l) { boxes.push(l); });
    });
    return { boxes: boxes, total: col.getBoundingClientRect().height };
  }
  function pagesHtml(r, p, pages) {
    var L = lang(r), n = pages.length, draft = !isApproved(r), doc = docHtml(r, p), pt = esc(clean(p && p.full_name));
    var hd = esc(abs('assets/img/report-letterhead-header.jpg')), ft = esc(abs('assets/img/report-letterhead-footer.jpg'));
    return pages.map(function (pg, i) {
      var top = i ? 72 : 60, h = Math.max(0, Math.min(pg.end - pg.start, (i ? CAP_NEXT : CAP_FIRST) * MM));
      var cont = L === 'en' ? 'Medical Report (continued) · ' + pt + ' · ' + esc(dateEn(r.report_date)) : 'تابع تقرير طبي · ' + pt + ' · ' + esc(dateAr(r.report_date));
      var num = L === 'en' ? 'Page ' + (i + 1) + ' of ' + n : 'صفحة ' + (i + 1) + ' من ' + n;
      return '<div class="mr-page' + (L === 'en' ? ' en' : '') + '" dir="' + (L === 'en' ? 'ltr' : 'rtl') + '">' +
        '<img class="hd" src="' + hd + '" alt=""><img class="ft" src="' + ft + '" alt="">' +
        (i ? '<div class="cont">' + cont + '</div>' : '') +
        '<div class="win" style="top:' + top + 'mm;height:' + h.toFixed(2) + 'px"><div style="position:absolute;left:0;right:0;top:' + (-pg.start).toFixed(2) + 'px">' + doc + '</div></div>' +
        '<div class="pn">' + num + '</div>' + (draft ? '<div class="wm">مسودة</div>' : '') + '</div>';
    }).join('');
  }
  function waitReady(doc, ms) {
    var timeout = new Promise(function (res) { setTimeout(res, ms || 5000); });
    var fonts = Promise.resolve();
    if (doc.fonts && doc.fonts.load) {
      fonts = Promise.all(["400 12pt 'MR BV'", "700 12pt 'MR BV'", "400 12pt 'MR HK'", "600 12pt 'MR HK'", "800 12pt 'MR HK'"].map(function (f) {
        return doc.fonts.load(f).catch(function () { return null; });
      })).then(function () { return doc.fonts.ready; });
    }
    var imgs = Promise.all(Array.prototype.map.call(doc.images || [], function (i) {
      return i.complete ? null : new Promise(function (res) { i.addEventListener('load', res); i.addEventListener('error', res); });
    }));
    return Promise.race([Promise.all([fonts, imgs]), timeout]);
  }
  // lay out the report inside doc (a print window or a frame): measure, cut into pages, draw the pages
  function build(doc, r, p) {
    return waitReady(doc, 5000).then(function () {
      var m = measure(doc), pages = paginate(m.boxes, m.total);
      var holder = doc.querySelector('.mr-pages'); holder.innerHTML = pagesHtml(r, p, pages);
      var meas = doc.querySelector('.mr-measure'); if (meas) meas.parentNode.removeChild(meas);
      return waitReady(doc, 5000).then(function () { return pages.length; });
    });
  }

  // ---------- print ----------
  function blankWindow() {
    var win = window.open('', '_blank');
    if (win) try { win.document.write('<!doctype html><meta charset="utf-8"><title>تقرير طبي</title><p style="font-family:Tahoma,sans-serif;padding:24px">' + say('جاري تجهيز التقرير…', 'جارٍ تجهيز التقرير…') + '</p>'); } catch (e) { /* ignore */ }
    return win;
  }
  function printReport(p, r, win) {
    win = win || blankWindow();
    if (!win) { toast(say('المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني', 'منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى'), 'error'); return Promise.resolve(false); }
    var title = baseName(r, p), doc = win.document;
    doc.open(); doc.write(shellHtml(r, p, title)); doc.close();
    return build(doc, r, p).then(function () {
      doc.title = title; try { win.focus(); } catch (e) { /* ignore */ }
      win.print(); return true;
    }).catch(function (e) { toast('تعذر تجهيز الطباعة' + (e && e.message ? ' — ' + e.message : ''), 'error'); return false; });
  }

  // ---------- PDF ----------
  function loadScript(src, ok) {
    return new Promise(function (res, rej) {
      if (ok()) return res();
      var s = document.createElement('script'); s.src = src;
      s.onload = function () { ok() ? res() : rej(Error('library-load')); }; s.onerror = function () { rej(Error('library-load')); };
      document.head.appendChild(s);
    });
  }
  function loadPdfLib() { return Promise.all(PDF_LIBS.map(function (l) { return loadScript(l[0], l[1]); })); }
  function downloadPdf(p, r) {
    var name = fileName(r, p);
    var fr = document.createElement('iframe'); fr.setAttribute('aria-hidden', 'true');
    fr.style.cssText = 'position:fixed;left:-10000px;top:0;width:794px;height:1123px;border:0;visibility:hidden';
    document.body.appendChild(fr);
    function done() { if (fr.parentNode) fr.parentNode.removeChild(fr); }
    var fd = fr.contentDocument; fd.open(); fd.write(shellHtml(r, p, baseName(r, p))); fd.close();
    return Promise.all([loadPdfLib(), build(fd, r, p)]).then(function () {
      var pdf = new window.jspdf.jsPDF({ unit: 'mm', format: 'a4', orientation: 'portrait', compress: true });
      var pages = Array.prototype.slice.call(fd.querySelectorAll('.mr-page'));
      return pages.reduce(function (chain, el, i) {
        return chain.then(function () {
          el.style.margin = '0'; el.style.boxShadow = 'none';
          return window.html2canvas(el, { scale: 2, backgroundColor: '#ffffff', useCORS: true, logging: false, windowWidth: 794 }).then(function (cv) {
            if (i) pdf.addPage('a4', 'portrait');
            pdf.addImage(cv.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, 210, 297, undefined, 'FAST');
          });
        });
      }, Promise.resolve()).then(function () {
        var blob = pdf.output('blob'), a = document.createElement('a');
        a.href = URL.createObjectURL(blob); a.download = name; document.body.appendChild(a); a.click(); a.remove();
        setTimeout(function () { URL.revokeObjectURL(a.href); }, 1500);
        done(); return name;
      });
    }).catch(function (e) { done(); throw e; });
  }
  // the PDF button: busy while it works; no library → the print window (Save as PDF there)
  function pdfClick(btn, p, r) {
    if (btn && btn.disabled) return Promise.resolve();
    var label = btn && btn.textContent;
    if (btn) { btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = say('جاري تجهيز PDF…', 'جارٍ تجهيز ملف PDF…'); }
    function end() { if (btn) { btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = label; } }
    return downloadPdf(p, r).then(end, function (e) {
      end();
      if (e && e.message === 'library-load') { toast(say('تعذر تحميل ملف PDF — هتتفتح نافذة الطباعة، اختار فيها «حفظ كـ PDF».', 'تعذّر تحميل ملف PDF. ستُفتح نافذة الطباعة، فاختر فيها «حفظ كـ PDF».')); printReport(p, r); }
      else toast('تعذر تجهيز ملف PDF' + (e && e.message ? ' — ' + e.message : ''), 'error');
    });
  }

  // ---------- server ----------
  var ctxCache = null, ctxAt = 0, ctxFor = null;
  function me_() { return (window.SSMPDAuth && window.SSMPDAuth.currentAdmin) || null; }
  function client() { return window.SSMPDDb && window.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c || typeof c.rpc !== 'function') return Promise.reject(Error(say('قاعدة البيانات مش متاحة', 'قاعدة البيانات غير متاحة')));
    return Promise.resolve().then(function () { return c.rpc(name, args || {}); }).then(function (res) { if (!res || res.error) throw (res && res.error) || Error('no answer'); return res.data; });
  }
  function loadContext(force) {
    var me = me_(), who = me && me.id;
    if (!force && ctxCache && ctxFor === who && Date.now() - ctxAt < 120000) return Promise.resolve(ctxCache);
    return rpc('medical_report_context').then(function (c) {
      c = c || {}; c.my_doctor_keys = c.my_doctor_keys || []; c.doctors = c.doctors || []; c.en = c.en || {};
      ctxCache = c; ctxAt = Date.now(); ctxFor = who; return c;
    });
  }
  function cachedCtx() { var me = me_(); return ctxCache && ctxFor === (me && me.id) ? ctxCache : clientCtx(me); }
  function preload() { return loadContext().catch(function () { return null; }); }
  function approve(id) { return rpc('medical_report_approve', { p_id: id }); }
  function save(patient, patch) { return window.SSMPDDb.saveMedicalReport(patient.id, patch, me_() && me_().id); }

  // ---------- the form ----------
  function modal(title, inner, cls, form) {
    var b = document.createElement('div'); b.className = 'modal-backdrop mr-backdrop';
    b.innerHTML = '<div class="modal mr-modal ' + (cls || '') + '" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><div class="modal-head"><h3>' + esc(title) + '</h3>' +
      '<button type="button" class="modal-close" aria-label="إغلاق">✕</button></div>' + inner + '</div>';
    document.body.appendChild(b);
    function close() { b.remove(); document.removeEventListener('keydown', key); }
    // a report being written asks before it is closed (patient-profile-ui.js guardForm)
    var U = window.SSMPDPatientUI, leave = form && U && U.guardForm ? U.guardForm(b, { close: close }) : null;
    function key(e) { if (e.key === 'Escape' && !document.querySelector('[data-form-leave]')) (leave || close)(); }
    document.addEventListener('keydown', key);
    if (!leave) { b.querySelector('.modal-close').onclick = close; b.addEventListener('click', function (e) { if (e.target === b) close(); }); }
    return { el: b, close: close };
  }
  function openForm(patient, existing, onSaved, opts) {
    opts = opts || {};
    return loadContext().then(function (ctx) { formWith(ctx, patient, existing, onSaved); }, function (e) {
      // the migration is not on the server yet → the old form keeps working
      if (opts.fallback) return opts.fallback();
      toast('تعذر فتح التقرير الطبي: ' + (window.SSMPDRoles && window.SSMPDRoles.sayError ? window.SSMPDRoles.sayError(e && e.message || e) : e && e.message || e), 'error');
    });
  }
  function formWith(ctx, patient, existing, onSaved) {
    var r = existing || {}, me = me_(), isEdit = !!existing;
    if (isEdit && !canEdit(ctx, r, me)) { toast(isApproved(r) ? say('التقرير اتعتمد — التعديل للطبيب صاحب التقرير أو المدير أو السوبر أدمن بس', 'اعتُمد التقرير. التعديل للطبيب صاحب التقرير أو المدير أو السوبر أدمن فقط') : say('تقدر تعدّل التقارير اللي انت كتبتها بس', 'يمكنك تعديل التقارير التي كتبتها أنت فقط'), 'error'); return; }
    if (!isEdit && !canCreate(ctx, patient)) { toast(say('مش مسموحلك تكتب تقارير طبية', 'لا يُسمح لحسابك بكتابة التقارير الطبية'), 'error'); return; }
    var docs = docsFor(ctx, patient), byKey = {};
    docs.forEach(function (d) { byKey[d.key] = d; });
    var key = isEdit ? (r.doctor_key || '') : ((ctx.my_doctor_keys || []).filter(function (k) { return byKey[k]; })[0] || '');
    var other = isEdit && !r.doctor_key && clean(r.doctor_name);
    var L = lang(r);
    var opt = '<option value="">' + say('— اختار الطبيب —', '— اختر الطبيب —') + '</option>' + docs.map(function (d) {
      return '<option value="' + esc(d.key) + '"' + (d.key === key ? ' selected' : '') + '>' + esc(d.name) + (d.specialty ? ' — ' + esc(d.specialty) : '') + '</option>';
    }).join('') + (isEdit && r.doctor_key && !byKey[r.doctor_key] ? '<option value="' + esc(r.doctor_key) + '" selected>' + esc(r.doctor_name) + '</option>' : '') +
      (ownOnly(patient) && !other ? '' : '<option value="__other"' + (other ? ' selected' : '') + '>' + say('طبيب تاني (اكتب الاسم)', 'طبيب آخر (اكتب الاسم)') + '</option>');
    var en0 = (key && ctx.en[key]) || {};
    var inner =
      '<p class="mr-sub">المريض: ' + esc(patient.full_name) + (patient.age != null && patient.age !== '' ? ' — ' + esc(ageAr(patient)) : '') + '</p>' +
      '<div class="mr-grid">' +
      '<div class="field"><label for="mr-doctor">الطبيب</label><select id="mr-doctor" data-searchable>' + opt + '</select></div>' +
      '<div class="field" data-mr-other' + (other ? '' : ' hidden') + '><label for="mr-doctor-name">اسم الطبيب</label><input id="mr-doctor-name" type="text" value="' + esc(other ? r.doctor_name : '') + '" placeholder="د. …"></div>' +
      '<div class="field"><label for="mr-specialty">التخصص</label><input id="mr-specialty" type="text" value="' + esc(isEdit ? (r.specialty || '') : ((byKey[key] || {}).specialty || '')) + '" placeholder="مثال: مخ وأعصاب"></div>' +
      '<div class="field"><label for="mr-date">التاريخ</label><input id="mr-date" type="date" value="' + esc(isEdit ? ymd(r.report_date) : today()) + '"></div>' +
      '</div>' +
      '<div class="field"><label>لغة التقرير</label><div class="mr-seg" role="radiogroup" aria-label="لغة التقرير">' +
      Object.keys(LANGS).map(function (k) { return '<label><input type="radio" name="mr-lang" value="' + k + '"' + (k === L ? ' checked' : '') + '><span>' + (k === 'both' ? say(LANGS[k], 'اللغتان') : LANGS[k]) + '</span></label>'; }).join('') +
      '</div></div>' +
      '<div class="field" data-mr-ar><label for="mr-body">نص التقرير بالعربي</label><textarea id="mr-body" rows="9" dir="rtl" placeholder="' + say('اكتب نص التقرير زي ما هيتطبع بالظبط…', 'اكتب نص التقرير كما سيُطبع…') + '">' + esc(r.body_text || '') + '</textarea></div>' +
      '<div data-mr-en>' +
      '<div class="field"><label for="mr-body-en">نص التقرير بالإنجليزي</label><textarea id="mr-body-en" rows="9" dir="ltr" placeholder="Write the report exactly as it will be printed…">' + esc(r.body_text_en || '') + '</textarea></div>' +
      '<div class="mr-grid"><div class="field"><label for="mr-doctor-en">اسم الطبيب بالإنجليزي (اختياري)</label><input id="mr-doctor-en" dir="ltr" type="text" value="' + esc(isEdit ? (r.doctor_name_en || '') : (en0.name_en || '')) + '" placeholder="Dr. …"></div>' +
      '<div class="field"><label for="mr-specialty-en">التخصص بالإنجليزي (اختياري)</label><input id="mr-specialty-en" dir="ltr" type="text" value="' + esc(isEdit ? (r.specialty_en || '') : (en0.specialty_en || '')) + '" placeholder="Neurology"></div></div>' +
      '</div>' +
      '<p class="mr-note" data-mr-note></p><div class="mr-actions" data-mr-actions></div>';
    var m = modal(isEdit ? 'تعديل التقرير الطبي' : 'تقرير طبي جديد', inner, '', true), root = m.el, newId = window.crypto && crypto.randomUUID ? crypto.randomUUID() : '';
    var $ = function (s) { return root.querySelector(s); };
    var sel = $('#mr-doctor'), autoSpec = $('#mr-specialty').value, autoEn = { n: $('#mr-doctor-en').value, s: $('#mr-specialty-en').value };
    function curLang() { var c = root.querySelector('input[name="mr-lang"]:checked'); return c ? c.value : 'ar'; }
    function curKey() { var v = sel.value; return v && v !== '__other' ? v : null; }
    function langView() { var l = curLang(); $('[data-mr-ar]').hidden = l === 'en'; $('[data-mr-en]').hidden = l === 'ar'; }
    function doctorChanged() {
      var k = curKey(), d = byKey[k] || {};
      $('[data-mr-other]').hidden = sel.value !== '__other';
      var sp = $('#mr-specialty'); if (!sp.value.trim() || sp.value === autoSpec) { sp.value = d.specialty || ''; autoSpec = sp.value; }
      var e = (k && ctx.en[k]) || {}, n = $('#mr-doctor-en'), s = $('#mr-specialty-en');
      if (!n.value.trim() || n.value === autoEn.n) { n.value = e.name_en || ''; autoEn.n = n.value; }
      if (!s.value.trim() || s.value === autoEn.s) { s.value = e.specialty_en || ''; autoEn.s = s.value; }
      actions();
    }
    function actions() {
      var k = curKey(), appr = canApprove(ctx, { doctor_key: k }), pending = isEdit && !isApproved(r), box = $('[data-mr-actions]'), note = $('[data-mr-note]');
      var b = function (act, label, cls) { return '<button type="button" class="btn ' + (cls || '') + '" data-mr-act="' + act + '">' + label + '</button>'; };
      if (!appr) {
        box.innerHTML = b('send', 'حفظ وإرسال للاعتماد', 'block');
        note.textContent = say('التقرير هيتحفظ «مستني اعتماد» — الطباعة والـ PDF بعد ما الطبيب صاحب التقرير أو المدير أو السوبر أدمن يعتمده. تقدر تعدّله لحد ما يتعتمد.', 'يُحفظ التقرير «بانتظار الاعتماد». تتاح الطباعة وملف PDF بعد أن يعتمده الطبيب صاحب التقرير أو المدير أو السوبر أدمن، ويمكنك تعديله حتى يُعتمد.');
      } else if (pending) {
        box.innerHTML = b('save', 'حفظ واعتماد') + b('print', 'اعتماد وطباعة', 'ghost') + b('pdf', 'اعتماد وتحميل PDF', 'ghost') + b('keep', say('حفظ من غير اعتماد', 'حفظ دون اعتماد'), 'ghost');
        note.textContent = say('التقرير ده مستني اعتماد — اعتماده بيخليه يتطبع ويوصل للمريض.', 'هذا التقرير بانتظار الاعتماد. بعد اعتماده يمكن طباعته ويصل إلى المريض.');
      } else {
        box.innerHTML = b('save', 'حفظ') + b('print', 'حفظ وطباعة', 'ghost') + b('pdf', 'حفظ وتحميل PDF', 'ghost');
        note.textContent = isEdit ? say('التقرير معتمد — التعديل بيفضل معتمد باسمك.', 'التقرير معتمد، ويبقى معتمدًا باسمك بعد التعديل.') : say('التقرير هيتحفظ معتمد على طول.', 'يُحفظ التقرير معتمدًا مباشرة.');
      }
      box.querySelectorAll('[data-mr-act]').forEach(function (btn) { btn.onclick = function () { submit(btn.getAttribute('data-mr-act'), btn); }; });
    }
    function submit(act, btn) {
      var l = curLang(), k = curKey(), ar = clean($('#mr-body').value), en = clean($('#mr-body-en').value);
      var name = k ? (byKey[k] ? byKey[k].name : clean(r.doctor_name)) : clean($('#mr-doctor-name').value);
      if (!sel.value) { toast(say('اختار الطبيب الأول', 'اختر الطبيب أولًا'), 'error'); sel.focus(); return; }
      if (!name) { toast('اكتب اسم الطبيب', 'error'); $('#mr-doctor-name').focus(); return; }
      if (l !== 'en' && !ar) { toast('اكتب نص التقرير بالعربي', 'error'); $('#mr-body').focus(); return; }
      if (l !== 'ar' && !en) { toast('اكتب نص التقرير بالإنجليزي', 'error'); $('#mr-body-en').focus(); return; }
      var appr = canApprove(ctx, { doctor_key: k });
      var patch = {
        report_date: $('#mr-date').value || today(), language: l, doctor_key: k, doctor_name: name,
        specialty: clean($('#mr-specialty').value), body_text: ar, body_text_en: en, // both kept; «language» says which one prints
        doctor_name_en: clean($('#mr-doctor-en').value), specialty_en: clean($('#mr-specialty-en').value),
        status: appr && act !== 'keep' ? 'approved' : 'pending'
      };
      if (isEdit) { patch.id = r.id; patch.expected_updated_at = r.updated_at; } else patch.new_id = newId;
      var win = act === 'print' ? blankWindow() : null;
      if (act === 'print' && !win) { toast(say('المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني', 'منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى'), 'error'); return; }
      root.querySelectorAll('[data-mr-act]').forEach(function (x) { x.disabled = true; });
      save(patient, patch).then(function (saved) {
        delete patch.expected_updated_at; delete patch.new_id;
        saved = Object.assign({}, r, patch, saved || {});
        toast(saved.status === 'pending' ? say('اتحفظ التقرير — مستني اعتماد', 'حُفظ التقرير، وهو بانتظار الاعتماد') : (isEdit ? say('اتحدث التقرير', 'حُدِّث التقرير') : say('اتحفظ التقرير', 'حُفظ التقرير')));
        m.close();
        if (act === 'print') printReport(patient, saved, win);
        else if (act === 'pdf') pdfClick(null, patient, saved);
        if (onSaved) onSaved(saved);
      }).catch(function (e) {
        if (win) try { win.close(); } catch (er) { /* ignore */ }
        root.querySelectorAll('[data-mr-act]').forEach(function (x) { x.disabled = false; });
        toast('خطأ: ' + (window.SSMPDRoles && window.SSMPDRoles.sayError ? window.SSMPDRoles.sayError(e && e.message || e) : e && e.message || e), 'error');
      });
    }
    root.querySelectorAll('input[name="mr-lang"]').forEach(function (x) { x.onchange = langView; });
    sel.addEventListener('change', doctorChanged);
    langView(); actions();
  }

  // ---------- the list (from the patient file's tile) ----------
  function count(n) { return n === 0 ? say('لسه مفيش', 'لا يوجد بعد') : n === 1 ? 'تقرير واحد' : n === 2 ? say('تقريرين', 'تقريران') : n + (n <= 10 ? ' تقارير' : ' تقرير'); }
  function pendingText(n) { return n === 1 ? say('واحد مستني اعتماد', 'تقرير بانتظار الاعتماد') : n === 2 ? say('اتنين مستنيين اعتماد', 'تقريران بانتظار الاعتماد') : n + ' ' + say('مستنيين اعتماد', 'بانتظار الاعتماد'); }
  function sorted(reports) { return (reports || []).slice().sort(function (a, b) { return String(b.report_date || '').localeCompare(String(a.report_date || '')) || String(b.created_at || '').localeCompare(String(a.created_at || '')); }); }
  function tileInfo(reports, patient) {
    var list = sorted(reports), pend = list.filter(function (x) { return !isApproved(x); }).length;
    var sub = [pend ? pendingText(pend) : '', list.length ? 'آخر تقرير ' + shortAr(list[0].report_date) : '', list.length ? say('دوس عشان تشوفهم وتطبعهم', 'اضغط لعرضها وطباعتها') : ownOnly(patient) ? '' : say('دوس عشان تكتب أول تقرير', 'اضغط لكتابة أول تقرير')].filter(Boolean).join(' · ');
    return { count: list.length, pending: pend, value: count(list.length), sub: sub };
  }
  function openList(patient, reports, reload) {
    return loadContext().catch(function () { return cachedCtx(); }).then(function (ctx) { listWith(ctx, patient, reports, reload); });
  }
  function listWith(ctx, patient, reports, reload) {
    var me = me_(), list = sorted(reports);
    var rows = list.map(function (x, i) {
      var pr = canPrint(ctx, x), why = pr ? '' : ' title="الطباعة بعد الاعتماد" disabled';
      var meta = [shortAr(x.report_date), clean(x.specialty), clean(x.doctor_name)].filter(Boolean).map(esc).join(' · ');
      return '<div class="mr-row" data-i="' + i + '"><div class="mr-row-main"><b>' + meta + '</b>' +
        '<span class="mr-tag ' + (isApproved(x) ? 'ok' : 'wait') + '">' + statusLabel(x) + '</span>' +
        (lang(x) !== 'ar' ? '<span class="mr-lang">' + (lang(x) === 'en' ? 'English' : 'عربي + English') + '</span>' : '') + '</div>' +
        '<div class="mr-row-acts">' +
        (!isApproved(x) && canApprove(ctx, x) ? '<button type="button" class="btn sm mr-approve" data-act="approve">اعتماد</button>' : '') +
        '<button type="button" class="btn ghost sm" data-act="print"' + why + '>طباعة</button>' +
        '<button type="button" class="btn ghost sm" data-act="pdf"' + why + '>PDF</button>' +
        (canEdit(ctx, x, me) ? '<button type="button" class="btn ghost sm" data-act="edit">تعديل</button>' : '') +
        '</div></div>';
    }).join('');
    var anyLocked = list.some(function (x) { return !canPrint(ctx, x); });
    var inner = (list.length ? '<div class="mr-rows">' + rows + '</div>' : '<p class="mr-empty">' + say('لسه مفيش تقارير طبية للمريض ده.', 'لا توجد تقارير طبية لهذا المريض بعد.') + '</p>') +
      (anyLocked ? '<p class="mr-note">' + say('التقارير اللي مستنية اعتماد مش بتتطبع غير بعد ما الطبيب صاحب التقرير أو المدير أو السوبر أدمن يعتمدها.', 'لا تُطبع التقارير التي بانتظار الاعتماد إلا بعد أن يعتمدها الطبيب صاحب التقرير أو المدير أو السوبر أدمن.') + '</p>' : '') +
      (canCreate(ctx, patient) ? '<button type="button" class="btn block mr-new" data-act="new">+ تقرير طبي جديد</button>' : '');
    var m = modal('التقارير الطبية (' + list.length + ')', inner, 'mr-list'), root = m.el;
    function after(saved) { m.close(); if (reload) reload(saved); }
    root.querySelectorAll('[data-act]').forEach(function (btn) {
      btn.onclick = function () {
        var act = btn.getAttribute('data-act'), row = btn.closest('[data-i]'), x = row ? list[Number(row.getAttribute('data-i'))] : null;
        if (act === 'new') { m.close(); openForm(patient, null, reload); return; }
        if (!x) return;
        if (act === 'edit') { m.close(); openForm(patient, x, reload); return; }
        if (act === 'print') { if (canPrint(ctx, x)) printReport(patient, x); return; }
        if (act === 'pdf') { if (canPrint(ctx, x)) pdfClick(btn, patient, x); return; }
        if (act === 'approve') {
          btn.disabled = true;
          approve(x.id).then(function (res) { toast(say('اتعتمد التقرير', 'اعتُمد التقرير')); after(Object.assign({}, x, res || {}, { status: 'approved' })); })
            .catch(function (e) { btn.disabled = false; toast('خطأ: ' + (window.SSMPDRoles && window.SSMPDRoles.sayError ? window.SSMPDRoles.sayError(e && e.message || e) : e && e.message || e), 'error'); });
        }
      };
    });
  }
  // the documents tab rows: print / PDF of one report, with the same rule
  function printFromRow(patient, r) {
    var ctx = cachedCtx();
    if (!canPrint(ctx, r)) { toast(say('التقرير مستني اعتماد — الطباعة بعد ما الطبيب صاحب التقرير أو المدير أو السوبر أدمن يعتمده', 'التقرير بانتظار الاعتماد. تتاح الطباعة بعد أن يعتمده الطبيب صاحب التقرير أو المدير أو السوبر أدمن'), 'error'); return; }
    printReport(patient, r);
  }

  window.SSMPDMedicalReport = {
    // pure helpers (tests/medical-report-ui.cjs)
    canWriteClient: canWriteClient, canCreate: canCreate, canEdit: canEdit, loadContext: loadContext, clientCtx: clientCtx, isApproved: isApproved, canApprove: canApprove, createStatus: createStatus,
    canEdit: canEdit, canPrint: canPrint, canDelete: canDelete, statusLabel: statusLabel, fileName: fileName, baseName: baseName,
    dateAr: dateAr, dateEn: dateEn, docHtml: docHtml, pageCss: pageCss, shellHtml: shellHtml, paginate: paginate, pagesHtml: pagesHtml,
    measure: measure, build: build, tileInfo: tileInfo, MM: MM, CAP_FIRST: CAP_FIRST, CAP_NEXT: CAP_NEXT,
    // screens
    loadContext: loadContext, cachedCtx: cachedCtx, preload: preload, approve: approve,
    openForm: openForm, openList: openList, printReport: printReport, printFromRow: printFromRow, downloadPdf: downloadPdf, pdfClick: pdfClick
  };
})();

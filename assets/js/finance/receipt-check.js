/* «مراجعة إيصال الفيزا من الصورة» (owner 2026-12-21 «موافق على تصور الإيصال والصورة تفضل محفوظة»,
   mockup docs/ui-references/mockups/2026-12-21-receipt-photo, mig 20270103430000).
   The upload box of payment-proof.js is NOT touched (owner: «لكن عندنا تفاصيل معينة لبوكس رفع الصورة، عايزها زي ماهي»): everything here is drawn
   outside it, for «فيزا» only, from the text the browser already read (nothing is sent to any outside service, no card number is read).
   Reads the machine's «معلومات الايصال»: «الرقم المرجعي» → رقم العملية, the long «رقم العملية» → details, amount, status, service, device, time.
   Stops the save: another amount · not «عملية ناجحة» · not «الدفع بالكارت» · a number already recorded · a number not fully read.
   Its own switch on the server (clinic_reception_receipt_check), OFF: then attach() draws nothing and payment-proof.js reads the photo exactly as before.
   Alerts: another day (reason required) · service cost on the machine · an amount the photo does not show clearly. */
(function (w, d) {
  'use strict';
  var FAIL = /غير\s*ناجح|فاشل|فشل|مرفوض|ملغ|معلق|declin|fail|void|revers/i, OTHER = /رد\s*عملي|[إا]لغاء|استرداد|تقسيط|محفظ|شحن|سداد|refund|void/i;
  var CSS = '.rc{display:grid;grid-column:1/-1;gap:8px;margin:8px 0;min-width:0}.rc[hidden]{display:none}.rc-facts{display:grid;grid-template-columns:auto minmax(0,1fr);gap:4px 14px;margin:0;font-size:13px}' +
    '.rc-facts dt{color:#5b6577}.rc-facts dd{margin:0;font-weight:700;overflow-wrap:anywhere}.rc-facts dd.q{color:#B4420F}' +
    '.rc-msg{margin:0;border-radius:12px;padding:9px 12px;font-size:13px;line-height:1.7;background:#E5F7F8;color:#0B4F54!important}.rc-msg.w{background:#FFF1EA;color:#7A2E0B!important}.rc-msg.x{background:#FDECEA;color:#8C2115!important;font-weight:700}' +
    '.rc-acts{display:flex;gap:8px;flex-wrap:wrap}.rc .rc-acts .btn{min-height:44px!important}.rc-why{display:grid;gap:4px;font-size:13px}.rc .rc-why input{min-height:44px!important}' +
    '.rc-how{justify-self:start;background:none;border:0;padding:10px 0;font:inherit;font-size:13px;color:#0F369D;text-decoration:underline;cursor:pointer}.rc-src{color:#5b6577;font-size:12px}' +
    '[data-rc-doubt]{border-color:#F15A22!important;background:#FFF1EA!important}';
  function css() { if (d.getElementById('rc-css')) return; var s = d.createElement('style'); s.id = 'rc-css'; s.textContent = CSS; (d.head || d.documentElement).appendChild(s); }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function latin(t) { return String(t || '').replace(/[٠-٩]/g, function (c) { return String(c.charCodeAt(0) - 1632); }).replace(/[۰-۹]/g, function (c) { return String(c.charCodeAt(0) - 1776); }).replace(/[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, ''); }
  function money(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(n) : Number(n).toLocaleString('en-US') + ' ج.م'; }
  function num(v) { var m = String(v || '').replace(/,/g, '').match(/\d+(?:\.\d{1,2})?/); return m ? Math.round(+m[0] * 100) / 100 : null; }
  function same(a, b) { return Math.round(a * 100) === Math.round(b * 100); }
  function today() { return w.SSMPDBusinessDay && w.SSMPDBusinessDay.today ? w.SSMPDBusinessDay.today() : new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
  /* the working day goes on after midnight: a receipt of the calendar day or of the open working day is today's */
  function isToday(day) { return day === today() || day === new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
  var mine = {}, asked = {};
  function ask(ws) { /* open for me? once per page; no answer = off */
    if (!ws) return Promise.resolve(false);
    if (!asked[ws]) asked[ws] = Promise.resolve().then(function () { var cl = w.SSMPDDb && w.SSMPDDb.client; return cl && cl.rpc ? cl.rpc('clinic_reception_receipt_check', { p_workspace: ws }) : null; })
      .then(function (r) { if (!r || r.error || !r.data) throw new Error('off'); return mine[ws] = r.data.on === true; }).catch(function () { setTimeout(function () { delete asked[ws]; }, 300000); return false; });
    return asked[ws];
  }
  function dmy(day) { return day.slice(8, 10) + '/' + day.slice(5, 7) + '/' + day.slice(0, 4); }

  /* text → facts, or null when this is not the machine's «معلومات الايصال» (then payment-proof.js goes on exactly as before) */
  var LABELS = { status: /حالة\s*العملية/, device: /رقم\s*الجهاز/, day: /التاريخ/, time: /الوقت/, ref: /الرقم\s*المرجعي/, service: /[إا]سم\s*الخدمة/, fee: /تكلفة\s*الخدمة/, total: /المبلغ\s*الكل[يى]/, amount: /المبلغ/, long: /رقم\s*العملية/ };
  function parse(raw) {
    var got = {}, hits = 0;
    latin(raw).split(/\n+/).forEach(function (line) {
      Object.keys(LABELS).some(function (k) {
        if (!LABELS[k].test(line)) return false;
        /* the second «رقم الجهاز» on the screen is the account number: the first one wins */
        if (got[k] === undefined) { got[k] = line.replace(LABELS[k], ' ').replace(/^[\s:|.\-]+|[\s:|.\-]+$/g, ''); hits++; }
        return true;
      });
    });
    if (hits < 4 || got.ref === undefined && got.long === undefined) return null;
    /* a number is «clear» only when every character is a digit and the length fits; what is not a digit is shown as _ */
    function number(v, min) { v = String(v || '').replace(/\s+/g, ''); var clean = /^\d+$/.test(v), digits = (v.match(/\d/g) || []).length;
      return { value: clean ? v : digits >= 5 ? v.replace(/[^\d]/g, '_') : '', clear: clean && v.length >= min }; }
    var ref = number(got.ref, 11), long = number(got.long, 20), device = number(got.device, 6);
    var a = num(got.amount), fee = num(got.fee), total = num(got.total), sure = a != null && total != null && total >= a && total - a <= a * 0.2;
    /* the cost line is small and easily read as 0: the total settles it */
    if (sure) fee = Math.round((total - a) * 100) / 100;
    var dm = String(got.day || '').match(/(\d{2})\/(\d{2})\/(\d{4})/), day = dm && +dm[1] >= 1 && +dm[1] <= 31 && +dm[2] >= 1 && +dm[2] <= 12 ? dm[3] + '-' + dm[2] + '-' + dm[1] : null;
    var tm = String(got.time || '').match(/([01]\d|2[0-3]):([0-5]\d)/);
    var st = got.status || '', sv = got.service || '';
    return { ref: ref, long: long.clear ? long.value : '', device: device.clear ? device.value : '', amount: a, amountSure: sure, fee: sure ? fee : null, day: day, time: tm ? tm[1] + ':' + tm[2] : '',
      status: FAIL.test(st) ? 'failed' : /ناجح/.test(st) ? 'ok' : 'unclear', statusText: st, service: /دفع\s*بالكار?ت/.test(sv) ? 'ok' : OTHER.test(sv) ? 'other' : 'unclear', serviceText: sv };
  }

  var live = [];
  function attach(o) { /* o: {form, n, box, ref, method, workspace} */
    css();
    var c = { form: o.form, box: o.box, ref: o.ref, method: o.method, workspace: o.workspace || null, amount: o.form.elements[o.n ? 'amount_' + o.n : 'amount'], fx: null, used: null, reason: '', seq: 0 };
    var el = d.createElement('div'); el.className = 'rc'; el.setAttribute('data-rc', ''); el.hidden = true; c.el = el;
    var hint = o.ref && o.ref.closest('label'), next = hint && hint.nextElementSibling; if (next && next.hasAttribute('data-pay-ref-hint')) hint = next;
    var after = hint && (o.box.compareDocumentPosition(hint) & 4) ? hint : o.box; after.parentNode.insertBefore(el, after.nextSibling);
    live = live.filter(function (x) { return x.form.isConnected; }); live.push(c);

    function on() { return mine[c.workspace] === true && c.method.value === 'pos' && !c.box.hidden; }
    c.on = on; c.open = function () { return mine[c.workspace] === true; };
    ask(c.workspace).then(function (yes) { if (yes && c.form.isConnected && String(c.ref && c.ref.value || '').trim()) check(); });
    function due() { var v = c.amount ? num(latin(c.amount.value)) : null; return v; }
    function stops() { /* the first reason the save is stopped, or '' */
      if (!on()) return '';
      var f = c.fx;
      if (c.used) return 'used';
      if (!f) return '';
      if (f.status === 'failed') return 'status';
      if (f.service === 'other') return 'service';
      if (c.doubt) return 'ref';
      if (f.amount != null && f.amountSure && due() != null && !same(f.amount, due())) return 'amount';
      if (f.day && !isToday(f.day) && c.reason.trim().length < 3) return 'day';
      return '';
    }
    c.stops = stops;
    function msg(cls, html, k) { return '<p class="rc-msg' + (cls ? ' ' + cls : '') + '" data-rc-msg="' + k + '"' + (cls === 'x' ? ' role="alert"' : ' role="status"') + '>' + html + '</p>'; }
    function fact(t, v) { return '<dt>' + t + '</dt><dd' + (v ? '' : ' class="q"') + '>' + (v ? /^[\d\/: ]+$/.test(v) ? '<bdi dir="ltr">' + esc(v) + '</bdi>' : esc(v) : 'مش واضح') + '</dd>'; }
    function tag(input, yes) { if (!input) return; var l = input.closest('label') || input.parentNode, t = l.querySelector('[data-rc-src]'); if (yes && !t) { t = d.createElement('small'); t.className = 'rc-src'; t.setAttribute('data-rc-src', ''); t.textContent = 'من الصورة'; input.insertAdjacentElement('afterend', t); } if (!yes && t) t.remove(); }
    function draw() {
      var f = c.fx, show = on() && (f || c.used), why = stops(), h = '';
      tag(c.amount, show && f && f.amount != null && due() != null && same(f.amount, due()));
      if (c.ref) { if (on() && c.doubt) c.ref.setAttribute('data-rc-doubt', ''); else c.ref.removeAttribute('data-rc-doubt'); }
      if (show) {
        if (f) h += '<dl class="rc-facts" data-rc-facts>' + fact('حالة العملية', f.status === 'ok' ? 'عملية ناجحة' : f.status === 'failed' ? f.statusText : '') + fact('الرقم الطويل', f.long) + fact('الماكينة', f.device) + fact('الوقت', f.day && f.time ? dmy(f.day) + ' ' + f.time : f.day ? dmy(f.day) : '') + '</dl>';
        if (why === 'used') h += msg('x', 'الإيصال ده متسجل قبل كده' + (c.used.at ? ': <bdi dir="ltr">' + esc(dmy(c.used.at)) + '</bdi>' : '') + (c.used.by ? '، سجّله ' + esc(c.used.by) : '') + '.', 'used') + '<div class="rc-acts"><button type="button" class="btn" data-rc-again>صوّر الإيصال الصح</button></div>';
        else if (why === 'status') h += msg('x', 'العملية مش ناجحة. ماينفعش تتسجل.', 'status');
        else if (why === 'service') h += msg('x', 'ده مش إيصال دفع بالكارت.', 'service');
        else if (why === 'ref') h += msg('w', 'رقم العملية ناقص. اكتبه من الإيصال، أو صوّر تاني.', 'ref');
        else if (why === 'amount') h += msg('x', 'الإيصال فيه ' + money(f.amount) + ' والمطلوب ' + money(due()) + '. ماينفعش يتسجل كده.', 'amount') +
          '<div class="rc-acts"><button type="button" class="btn" data-rc-again>صوّر الإيصال الصح</button><button type="button" class="btn" data-rc-take>سجّل ' + f.amount.toLocaleString('en-US') + (f.amount < due() ? ' بس' : '') + '</button></div>';
        else if (f && f.amountSure && !(f.day && !isToday(f.day))) h += msg('', 'المبلغ مظبوط. راجع الرقم قبل الحفظ.', 'ok');
        else if (f && !f.amountSure) h += msg('w', 'المبلغ مش واضح في الصورة. قارنه بعينك.', 'amount-doubt');
        if (f && (f.status === 'unclear' || f.service === 'unclear')) h += msg('w', 'حالة العملية أو نوعها مش واضح في الصورة. راجعهم على الإيصال.', 'status-doubt');
        if (f && f.fee > 0) h += msg('w', 'الماكينة ضافت ' + money(f.fee) + ' تكلفة خدمة.', 'fee');
        if (f && f.day && !isToday(f.day)) h += msg('w', 'الإيصال من يوم تاني: <bdi dir="ltr">' + dmy(f.day) + '</bdi>', 'day') + '<label class="rc-why">سبب إن الإيصال من يوم تاني (إجباري)<input type="text" data-rc-reason maxlength="200" value="' + esc(c.reason) + '"></label>';
        if (w.SSMPDDashboardHelp) h += '<button type="button" class="rc-how" data-rc-how>إزاي؟</button>';
      }
      el.innerHTML = h; el.hidden = !show; gate();
    }
    c.draw = draw;
    function gate() { /* one save button for the whole form (two parts in «تحصيل باكج بطريقتين») */
      var b = c.form.querySelector('[type="submit"]'), any = live.some(function (x) { return x.form === c.form && x.stops(); }); if (!b) return;
      if (any) { if (!b.disabled) { b.disabled = true; b.setAttribute('data-rc-off', ''); } } else if (b.hasAttribute('data-rc-off')) { b.disabled = false; b.removeAttribute('data-rc-off'); }
    }
    function check() { /* was either number recorded before? The server decides again on the save. */
      var me = ++c.seq, cl = w.SSMPDDb && w.SSMPDDb.client, v = c.ref ? String(c.ref.value || '').trim() : '';
      c.used = null;
      if (!on() || !c.workspace || !cl || c.doubt || (v.length < 3 && !(c.fx && c.fx.long))) { draw(); return Promise.resolve(); }
      return Promise.resolve(cl.rpc('clinic_reception_receipt_used', { p_workspace: c.workspace, p_reference: v, p_long: c.fx ? c.fx.long || null : null })).then(function (r) { if (me !== c.seq) return; c.used = r && !r.error && r.data && r.data.at ? r.data : null; draw(); }, function () { if (me === c.seq) draw(); });
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      if (b.hasAttribute('data-rc-again')) { var t = c.box.querySelector('[data-pp-take]'); if (t) t.click(); }
      else if (b.hasAttribute('data-rc-take')) { c.amount.value = String(c.fx.amount); c.amount.dispatchEvent(new Event('input', { bubbles: true })); c.amount.dispatchEvent(new Event('change', { bubbles: true })); }
      else if (b.hasAttribute('data-rc-how')) w.SSMPDDashboardHelp.open('receipt-photo-check');
    });
    el.addEventListener('input', function (e) { if (!e.target.matches('[data-rc-reason]')) return; e.stopPropagation(); c.reason = e.target.value; gate(); });
    if (c.amount) ['input', 'change'].forEach(function (t) { c.amount.addEventListener(t, function () { if (c.fx) draw(); }); });
    if (c.ref) {
      c.ref.addEventListener('input', function () { if (c.ref.__ppSetting || c.ref.__rcSetting) return; var v = String(c.ref.value || '').trim(); if (c.doubt) c.doubt = v.length < 3 || /_/.test(v) || v === c.doubt; if (c.used) { c.used = null; c.seq++; } if (c.fx || !el.hidden) draw(); });
      c.ref.addEventListener('change', check);
    }
    c.method.addEventListener('change', function () { check(); });
    c.form.addEventListener('submit', function (e) { if (!stops()) return; e.preventDefault(); e.stopImmediatePropagation(); draw(); if (el.scrollIntoView) el.scrollIntoView({ block: 'center' }); }, true);

    c.clear = function () { c.fx = null; c.used = null; c.doubt = false; c.reason = ''; c.seq++; draw(); };
    c.show = function (fx) {
      c.fx = fx; c.used = null; c.reason = '';
      if (fx.amount != null && fx.amountSure && c.amount && due() == null) { c.amount.value = String(fx.amount); c.amount.dispatchEvent(new Event('input', { bubbles: true })); }
      /* a half-read number goes into an empty box in orange, and must be finished by hand */
      var v = c.ref ? String(c.ref.value || '').trim() : '';
      if (!fx.ref.clear && c.ref && (!v || c.ref.hasAttribute('data-pp-filled'))) { c.ref.__rcSetting = true; c.ref.value = fx.ref.value; c.ref.removeAttribute('data-pp-filled'); c.ref.__rcSetting = false; c.doubt = fx.ref.value || ' '; } else c.doubt = false;
      return check();
    };
    return c;
  }

  /* called by payment-proof.js after the photo is registered and before the money command */
  function save(client, workspace, reference, path) {
    var c = live.filter(function (x) { return x.form.isConnected && x.fx && x.on() && String(x.ref && x.ref.value || '').trim() === reference; })[0]; if (!c) return Promise.resolve();
    var f = c.fx, other = f.day && !isToday(f.day);
    return Promise.resolve(client.rpc('clinic_reception_receipt_details', { p_workspace: workspace, p_path: path, p_details: { source: 'photo', long: f.long || null, device: f.device || null, day: f.day, time: f.time || null, status: f.status, service: f.service, amount: f.amountSure ? f.amount : null, fee: f.fee, reason: other ? c.reason.trim() : null } })).then(function (r) {
      var e = r && r.error; if (!e || e.code === 'PGRST202' || e.code === '42883') return; throw e; /* the screen may be released before the migration */
    });
  }
  w.SSMPDReceiptCheck = { parse: parse, attach: attach, save: save };
})(window, document);

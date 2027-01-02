/* «مستلزمات سجلها التمريض» (staff request 63; docs/SWNW-CALM-STYLE.md): before «إنهاء الزيارة», and from «مستلزمات الزيارة», reception goes over what the nurses recorded for this patient.
   Each line shows its amount, says when it has no sale price, and says when the same item is already recorded in the visit (then reception chooses: another quantity, or the same one).
   public.nurse_supplies (20270103110000) waiting / confirm / refuse / park; the amount sent back is the one on the screen and the server refuses another one. Nothing is chosen for her.
   Loaded by reception-visit-supplies.js only when there is something waiting: SSMPDNurseSupplies.review({ workspace, data }) → Promise<{ changed } | null> (null = she closed it). */
(function (w, d) {
  'use strict';
  if (w.SSMPDNurseSupplies) return;
  var HOW = { service: 'مع تنفيذ الخدمة', visit: 'من مستلزمات الزيارة', extra: 'صرف مستلزم إضافي', sale: 'بيع مستلزمات', nurse: 'تسجيل آخر من التمريض' };
  var WHY = ['نفس الكمية المسجلة من قبل', 'لم يُستخدم', 'سُجّل لمريض آخر بالخطأ'];
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function money(v) { return w.SSMPDMoney.format(v, { hideZero: true }); }
  function clock(at) { return new Date(at).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); }
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function call(ws, action, p) { var c = w.SSMPDDb && w.SSMPDDb.client; return Promise.resolve(c ? c.rpc('nurse_supplies', { p_workspace: ws, p_action: action, p: p || {} }) : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }); }
  function plain(e) { return /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : 'انقطع الاتصال. لم يتغير شيء، أعد المحاولة.'; }

  function review(o) {
    return new Promise(function (done) {
      var data = o.data, pick = {}, err = '', busy = false, changed = false, agree = false, ended = false, h = d.createElement('div');
      h.className = 'calm calm-one np np-win'; h.dir = 'rtl'; h.setAttribute('data-ns-review', '');
      function of(id) { return pick[id] || (pick[id] = {}); }
      function gone(x) { return x.order_status === 'cancelled'; }
      function ready(x) { var p = of(x.id); return x.kind !== 'no_price_stop' && !x.mine && (!x.seen.length || p.again) && (x.kind !== 'no_price' || p.free) && (!gone(x) || p.order); }
      function total() { return data.lines.reduce(function (t, x) { return t + (ready(x) ? Number(x.amount) : 0); }, 0); }
      function row(x) {
        var p = of(x.id), b = function (k, t, on) { return '<button type="button" data-ns="' + k + '" data-v="' + esc(x.id) + '" aria-pressed="' + !!on + '">' + t + '</button>'; }, acts = '', ask = '';
        if (x.kind === 'no_price_stop') ask += '<b>لا يوجد سعر بيع لهذا الصنف</b>، والمريض يدفع ثمنه. لا يمكن إضافته قبل تحديد سعره من المخزن.';
        else if (x.kind === 'no_price') ask += '<b>لا يوجد سعر بيع لهذا الصنف.</b> اصرفه بدون مبلغ، أو اتركه حتى يُراجَع سعره.';
        if (x.seen.length) ask += (ask ? '<br>' : '') + '<b>الصنف مسجل من قبل في هذه الزيارة:</b> ' + x.seen.map(function (s) { return num(s.quantity) + ' ' + HOW[s.how] + (s.service ? ' «' + esc(s.service) + '»' : '') + '، ' + esc(s.by) + ' ' + clock(s.at); }).join(' · ') + (x.again ? '. ذكر التمريض أنها كمية أخرى.' : '');
        if (gone(x)) ask += (ask ? '<br>' : '') + '<b>أُلغيت الخدمة المسجل عليها.</b>' + (data.orders.length ? ' اختر خدمة أخرى أو لا تُضِفه.' : ' لا توجد خدمة منفذة يُضاف إليها.');
        if (x.mine) ask += (ask ? '<br>' : '') + '<b>سجّلته بنفسك</b>، ويؤكده موظف آخر.';
        if (p.refuse) acts = '<div class="np-ch" role="group" aria-label="السبب">' + WHY.map(function (t) { return '<button type="button" data-ns="why" data-v="' + esc(x.id) + '" data-t="' + esc(t) + '" aria-pressed="' + (p.why === t) + '">' + t + '</button>'; }).join('') + '</div><input class="calm-input" name="why" data-v="' + esc(x.id) + '" maxlength="250" autocomplete="off" aria-label="سبب عدم الإضافة" placeholder="أو اكتب السبب" value="' + esc(p.why || '') + '"><button type="button" class="calm-btn outline" data-ns="refuse_go" data-v="' + esc(x.id) + '">تأكيد: لا تُضِفه</button><button type="button" class="calm-btn quiet" data-ns="refuse" data-v="' + esc(x.id) + '">رجوع</button>';
        else acts = '<div class="np-ch">' + (x.kind !== 'no_price_stop' && x.seen.length ? b('again', 'كمية أخرى، أضفها', p.again) : '') + (x.kind === 'no_price' ? b('free', 'اصرفه بدون مبلغ', p.free) : '') + (/^no_price/.test(x.kind) ? b('park', 'اتركه لمراجعة السعر') : '') + b('refuse', 'لا تُضِفه') + '</div>' +
          (gone(x) && data.orders.length ? '<select class="calm-input" name="order" data-v="' + esc(x.id) + '" aria-label="الخدمة"><option value="">اختر الخدمة</option>' + data.orders.map(function (z) { return '<option value="' + esc(z.id) + '"' + (p.order === z.id ? ' selected' : '') + '>' + esc(z.name) + '</option>'; }).join('') + '</select>' : '');
        return '<div class="np-r' + (ask ? ' ask' : '') + '" data-ns-line="' + esc(x.id) + '"><h4>' + esc(x.item) + ' <span class="calm-u">× ' + num(x.quantity) + '</span></h4><span class="q">' + (x.kind === 'patient' ? money(x.amount) + ' <small>ج.م</small>' : x.kind === 'included' ? '<small>في سعر الخدمة</small>' : '<span class="calm-word wait">بدون سعر</span>') + '</span><p>' + [esc(x.service), esc(x.by) + ' ' + clock(x.at), x.kind === 'patient' ? num(x.quantity) + ' × ' + money(x.unit_price) : '', esc(x.store)].filter(Boolean).join(' · ') + '</p>' + (ask ? '<p>' + ask + '</p>' : '') + '<div class="acts">' + acts + '</div></div>';
      }
      function paint() {
        var L = data.lines, all = L.every(ready), t = total();
        h.innerHTML = '<dialog class="calm-dlg" aria-label="مستلزمات سجلها التمريض"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-ns="close" aria-label="رجوع">' + svg('back') + '</button><h3>مستلزمات سجلها التمريض</h3><button type="button" class="calm-icon-btn" data-ns="close" aria-label="إغلاق">' + svg('x') + '</button></div><div class="calm-dlg-b"><p class="np-line">راجع كل صنف. لا يُضاف شيء إلى حساب المريض ولا يُخصم من المخزن قبل تأكيدك.</p>' + L.map(row).join('') +
          '<div class="np-sum"><span>يُضاف إلى الحساب</span><b data-ns-total>' + (t ? money(t) : '0') + ' <small>ج.م</small></b></div></div><div class="calm-dlg-f">' + (t > 0 ? '<label class="np-ok"><input type="checkbox" name="agree"' + (agree ? ' checked' : '') + '>أبلغت المريض بالمبلغ</label>' : '') + '<p class="np-err" role="alert" style="flex:1 1 100%">' + esc(err) + '</p><button type="button" class="calm-btn primary" data-ns="go"' + (busy || !all || t > 0 && !agree ? ' disabled' : '') + '>' + (busy ? 'جارٍ الحفظ…' : t > 0 ? 'إضافة ' + money(t) + ' ج.م إلى الحساب' : 'تأكيد الصرف') + '</button></div></dialog>';
        var g = h.firstChild; g.addEventListener('cancel', function (e) { e.preventDefault(); end(null); }); if (g.showModal && h.isConnected) g.showModal(); else g.setAttribute('open', '');
      }
      function redraw() { var b = h.querySelector('.calm-dlg'), y = b ? b.scrollTop : 0; paint(); h.querySelector('.calm-dlg').scrollTop = y; }
      function end(v) { if (ended) return; ended = true; h.remove(); done(v); }
      function again() { return call(o.workspace, 'waiting', { visit_id: data.visit_id }).then(function (v) { data = v; }); }
      function run(p) { if (busy) return; busy = true; err = ''; redraw(); p().then(function () { changed = true; agree = false; return again(); }).catch(function (e) { var t = plain(e); agree = false; return again().catch(function () {}).then(function () { err = t; }); }).then(function () { busy = false; if (!data.lines.length) end({ changed: changed }); else redraw(); }); }
      h.addEventListener('change', function (e) { var t = e.target; if (t.name === 'agree') { agree = t.checked; redraw(); } else if (t.name === 'order') { of(t.dataset.v).order = t.value; redraw(); } });
      h.addEventListener('input', function (e) { if (e.target.name === 'why') of(e.target.dataset.v).why = e.target.value; });
      h.addEventListener('click', function (e) {
        var b = e.target.closest('[data-ns]'); if (!b || b.disabled) return; var k = b.dataset.ns, v = b.dataset.v, p = v && of(v);
        if (k === 'close') { if (!busy) end(changed && !data.lines.length ? { changed: true } : null); } else if (busy) return;
        else if (k === 'again' || k === 'free') { p[k] = !p[k]; agree = false; redraw(); } else if (k === 'refuse') { p.refuse = !p.refuse; redraw(); } else if (k === 'why') { p.why = b.dataset.t; redraw(); }
        else if (k === 'refuse_go') { if (String(p.why || '').trim().length < 3) { err = 'اختر السبب أو اكتبه'; redraw(); } else run(function () { return call(o.workspace, 'refuse', { id: v, reason: p.why }); }); }
        else if (k === 'park') run(function () { return call(o.workspace, 'park', { id: v }); });
        else if (k === 'go') run(function () { return call(o.workspace, 'confirm', { visit_id: data.visit_id, lines: data.lines.map(function (x) { var z = of(x.id); return { id: x.id, amount: Number(x.amount), again: !!z.again, free: !!z.free, order_id: z.order || null }; }) }); });
      });
      d.body.appendChild(h); paint();
    });
  }
  w.SSMPDNurseSupplies = { review: review };
})(window, document);

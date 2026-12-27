/* «حسابي» — the signed-in doctor's own account (owner 2026-12-21: «وحسابي كمان علشان يعرف حسابه»; «طبّق 1676 وابني حسابي»).
   Built exactly per docs/ui-references/mockups/2026-12-21-doctor-account/. Read-only. Lazy-loaded by app.js (tab doctor_account).
   Talks only to public.doctor_my_account(p_from, p_to, p_branch): the caller's own doctor keys, patient = first name + file no,
   no phones, numbers = report_doctor_dues. Money via SSMPDMoney.format, digits 0-9, فصحى, ✕ / → back on the screen. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDoctorAccount) return;
  var S = { root: null, data: null, onBack: null, period: 'month', from: null, to: null, branch: null, open: {}, busy: false, custom: false };
  var STATUS = { ready: ['جاهز للصرف', 'ok'], waiting_patient: ['بانتظار تحصيل المريض', 'w'], waiting_insurer: ['بانتظار التأمين', 'rq'],
    paid: ['صُرف', 'mu'], recorded: ['مسجّل', 'mu'] };
  var METHOD = { cash: 'نقدًا من الخزينة', bank: 'تحويل بنكي', instapay: 'إنستاباي', desk: 'نقدًا من الاستقبال' };
  var CHIPS = [['today', 'اليوم'], ['yesterday', 'أمس'], ['month', 'هذا الشهر'], ['last_month', 'الشهر الماضي'], ['custom', 'فترة محددة…']];

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v, { unit: 'ج.م' }) : String(Number(v || 0)) + ' ج.م'; }
  function num(v) { return w.SSMPDMoney ? w.SSMPDMoney.format(v) : String(Number(v || 0)); }
  function errText(e) { return (e && (e.message || e.details)) || 'حدثت مشكلة، حاول مرة أخرى'; }
  // Arabic number agreement (فصحى): حالة واحدة، حالتان، 3–10 حالات، 11+ حالة
  function count(n, one, two, few, many) {
    n = Number(n) || 0;
    if (n === 0) return 'لا ' + many;
    if (n === 1) return one;
    if (n === 2) return two;
    if (n <= 10) return n + ' ' + few;
    return n + ' ' + many;
  }
  function cases(n) { return count(n, 'حالة واحدة', 'حالتان', 'حالات', 'حالة'); }
  function times(n) { return count(n, 'مرة صرف واحدة', 'مرتا صرف', 'مرات صرف', 'مرة صرف'); }
  function ymd(s) { return String(s || '').slice(0, 10).replace(/-/g, '/'); }
  function dayText(s) {
    try { var dt = new Date(String(s).slice(0, 10) + 'T12:00:00'); return dt.toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long' }) + ' ' + ymd(s); }
    catch (e) { return ymd(s); }
  }
  function iso(dt) { return dt.getFullYear() + '-' + ('0' + (dt.getMonth() + 1)).slice(-2) + '-' + ('0' + dt.getDate()).slice(-2); }
  function addDays(s, n) { var dt = new Date(s + 'T12:00:00'); dt.setDate(dt.getDate() + n); return iso(dt); }
  function range(kind, today) {
    var t = today || iso(new Date()), dt = new Date(t + 'T12:00:00');
    if (kind === 'today') return [t, t];
    if (kind === 'yesterday') { var y = addDays(t, -1); return [y, y]; }
    if (kind === 'last_month') { var a = new Date(dt.getFullYear(), dt.getMonth() - 1, 1, 12), b = new Date(dt.getFullYear(), dt.getMonth(), 0, 12); return [iso(a), iso(b)]; }
    return [iso(new Date(dt.getFullYear(), dt.getMonth(), 1, 12)), t];
  }
  function rpc(args) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('doctor_my_account', args)).then(function (r) { if (r && r.error) throw r.error; return r.data; });
  }

  function css() {
    if (d.getElementById('da-style')) return;
    var s = d.createElement('style'); s.id = 'da-style';
    s.textContent = [
      '.da{max-width:1100px;margin:0 auto;padding:14px 16px 30px;color:#16212E}',
      '.da-head{display:flex;justify-content:space-between;align-items:flex-start;gap:10px;flex-wrap:wrap}',
      '.da h1{margin:0;font-size:22px}.da-sub{color:#5b6577;font-size:13px;margin-top:3px}',
      '.da-acts{display:flex;gap:8px;flex-wrap:wrap}',
      '.da-btn{min-height:44px;border:1px solid #D5DEEE;background:#fff;border-radius:12px;padding:8px 14px;font:inherit;color:#0F369D;cursor:pointer}',
      '.da-chips{display:flex;gap:8px;flex-wrap:wrap;margin:14px 0;align-items:center}',
      '.da-chip{min-height:40px;border:1px solid #D5DEEE;background:#fff;border-radius:999px;padding:6px 14px;font:inherit;font-size:14px;cursor:pointer;color:#16212E}',
      '.da-chip.on{background:#0F369D;color:#fff;border-color:#0F369D}',
      '.da-custom{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin:-4px 0 12px;font-size:14px}',
      '.da-custom input,.da-chips select{min-height:40px;border:1px solid #D5DEEE;border-radius:10px;padding:4px 8px;font:inherit}',
      '.da-tiles{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px}',
      '.da-tile{background:#fff;border:1px solid #E4E9F2;border-radius:16px;padding:14px;min-width:0}',
      '.da-tile small{color:#5b6577;font-size:13px}.da-tile b{display:block;font-size:26px;margin-top:4px;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}',
      '.da-tile i{font-style:normal;font-size:12px;color:#5b6577}',
      '.da-tile.owe{background:#0F369D;color:#fff;border-color:#0F369D}.da-tile.owe small,.da-tile.owe i{color:#DCE6FB}',
      '.da-strip{display:flex;gap:16px;flex-wrap:wrap;background:#fff;border:1px solid #E4E9F2;border-radius:14px;padding:10px 14px;margin-top:12px;font-size:14px}',
      '.da-strip b{font-variant-numeric:tabular-nums}',
      '.da-grid{display:grid;grid-template-columns:1.6fr 1fr;gap:12px;margin-top:12px}',
      '.da-box{background:#fff;border:1px solid #E4E9F2;border-radius:16px;padding:14px;min-width:0}',
      '.da-box h2{font-size:16px;margin:0 0 10px}',
      '.da-day{border:1px solid #E4E9F2;border-radius:12px;margin-bottom:8px;overflow:hidden}',
      '.da-dayh{display:flex;align-items:center;gap:10px;padding:10px 12px;min-height:44px;background:#FAFCFF;width:100%;border:0;font:inherit;color:inherit;cursor:pointer;text-align:start}',
      '.da-dayh b{flex:1}.da-dayh .n{color:#5b6577;font-size:13px}.da-dayh .m{font-weight:700;font-variant-numeric:tabular-nums}',
      '.da-case{display:grid;grid-template-columns:1fr auto;gap:2px 10px;padding:10px 12px;border-top:1px solid #EEF2F8;font-size:14px}',
      '.da-case .fn{white-space:nowrap}.da-case .s{color:#5b6577;font-size:12.5px}.da-case .amt{text-align:end;font-variant-numeric:tabular-nums}',
      '.da-case .amt b{display:block;font-size:15px}',
      '.da-st{display:inline-block;font-size:12px;border-radius:8px;padding:2px 8px;margin-top:3px}',
      '.da-st.ok{background:#E3F6F7;color:#007E87}.da-st.w{background:#FFF2E8;color:#8A441E}.da-st.mu{background:#EEF2F8;color:#536177}.da-st.rq{background:#EAF1FF;color:#0F369D}',
      '.da-pay{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:10px 0;border-bottom:1px solid #EEF2F8;font-size:14px}',
      '.da-pay b{font-variant-numeric:tabular-nums;white-space:nowrap}',
      '.da-note{color:#5b6577;font-size:12.5px;margin-top:10px;line-height:1.7}',
      '.da-empty{color:#5b6577;font-size:14px;padding:10px 0}',
      '.da-msg{background:#fff;border:1px solid #E4E9F2;border-radius:16px;padding:18px;margin-top:14px;line-height:1.8}',
      '@media(max-width:760px){.da-tiles{grid-template-columns:repeat(2,minmax(0,1fr))}.da-grid{grid-template-columns:1fr}.da-tile b{font-size:22px}}'
    ].join('');
    d.head.appendChild(s);
  }

  function head(sub) {
    return '<div class="da-head"><div><h1>حسابي</h1><div class="da-sub" data-da-sub>' + esc(sub || '') + '</div></div>' +
      '<div class="da-acts"><button type="button" class="da-btn" data-da-refresh>⟳ تحديث</button>' +
      '<button type="button" class="da-btn" data-da-back aria-label="رجوع إلى عيادتي اليوم">→ رجوع</button></div></div>';
  }
  function chips() {
    var h = '<div class="da-chips" role="group" aria-label="الفترة">' + CHIPS.map(function (c) {
      return '<button type="button" class="da-chip' + (S.period === c[0] ? ' on' : '') + '" data-da-period="' + c[0] + '"' + (S.period === c[0] ? ' aria-pressed="true"' : ' aria-pressed="false"') + '>' + c[1] + '</button>';
    }).join('');
    var br = (S.data && S.data.branches) || [];
    if (br.length > 1) {
      h += '<select data-da-branch aria-label="الفرع" data-ss-off><option value="">كل الفروع</option>' + br.map(function (b) {
        return '<option value="' + esc(b.id) + '"' + (S.branch === b.id ? ' selected' : '') + '>' + esc(b.name) + '</option>';
      }).join('') + '</select>';
    }
    h += '</div>';
    if (S.period === 'custom') {
      h += '<div class="da-custom"><label>من تاريخ <input type="date" data-da-from value="' + esc(S.from || '') + '"></label>' +
        '<label>إلى تاريخ <input type="date" data-da-to value="' + esc(S.to || '') + '"></label>' +
        '<button type="button" class="da-btn" data-da-apply>عرض</button></div>';
    }
    return h;
  }
  function subText(v) {
    var br = '';
    if (S.branch) { (v.branches || []).forEach(function (b) { if (b.id === S.branch) br = b.name; }); }
    else if ((v.branches || []).length > 1) br = 'كل الفروع';
    else if ((v.branches || []).length === 1) br = v.branches[0].name;
    var label = !br ? '' : br === 'كل الفروع' ? br : 'فرع ' + br.replace(/^فرع\s+/, '');
    return [v.doctor || '', 'من ' + ymd(v.from) + ' إلى ' + ymd(v.to), label].filter(Boolean).join(' · ');
  }
  function caseRow(c) {
    var who = [esc(c.service), esc(c.patient), c.file_no ? '<bdi class="fn">' + esc(c.file_no) + '</bdi>' : ''].filter(function (x) { return x; }).join(' · ');
    var bits = [];
    if (c.price != null) bits.push('السعر ' + num(c.price) + (Number(c.quantity) > 1 ? ' × ' + num(c.quantity) : ''));
    if (c.insured) bits.push('تأمين');
    else if (c.price != null) bits.push(Number(c.discount) > 0 ? 'خصم ' + num(c.discount) + '%' : 'بلا خصم');
    if (c.share_pct != null) bits.push('نصيبي ' + num(c.share_pct) + '%');
    if (c.referral) bits.push('تحويل');
    var st = STATUS[c.status] || STATUS.recorded;
    return '<div class="da-case" data-da-case><div>' + who + '<div class="s">' + esc(bits.join(' · ')) + '</div></div>' +
      '<div class="amt"><b>' + money(c.share) + '</b><span class="da-st ' + st[1] + '">' + st[0] + '</span></div></div>';
  }
  function body(v) {
    var s = v.summary || {}, days = v.days || [], pays = v.payouts || [];
    var top = (s.top_services || []).map(function (x) { return esc(x.service) + ' ' + num(x.count); }).join(' · ');
    var h = '<div class="da-tiles">' +
      '<div class="da-tile" data-da-tile="cases"><small>عدد الحالات</small><b>' + num(s.cases) + '</b><i>' + (top || '—') + '</i></div>' +
      '<div class="da-tile" data-da-tile="share"><small>نصيبي (بعد الخصم)</small><b>' + money(s.share) + '</b><i>حسب عقدي</i></div>' +
      '<div class="da-tile" data-da-tile="paid"><small>ما صُرف لي</small><b>' + money(s.paid) + '</b><i>' + times(s.pay_count) + '</i></div>' +
      '<div class="da-tile owe" data-da-tile="left"><small>المتبقي لي</small><b>' + money(s.closing_balance) + '</b><i>رصيد أول الفترة ' + money(s.opening_balance) + '</i></div>' +
      '</div>' +
      '<div class="da-strip" data-da-strip><span>جاهز للصرف الآن: <b>' + money(s.ready_now) + '</b></span>' +
      '<span>بانتظار تحصيل المريض: <b>' + money(s.waiting_patient) + '</b></span>' +
      '<span>بانتظار التأمين: <b>' + money(s.waiting_insurer) + '</b></span></div>';
    h += '<div class="da-grid"><div class="da-box"><h2>حالاتي يومًا بيوم</h2>';
    if (!days.length) h += '<div class="da-empty">لا توجد حالات في هذه الفترة.</div>';
    days.forEach(function (dy, i) {
      var open = S.open[dy.day] != null ? S.open[dy.day] : i === 0;
      h += '<div class="da-day"><button type="button" class="da-dayh" data-da-day="' + esc(dy.day) + '" aria-expanded="' + open + '">' +
        '<span aria-hidden="true">' + (open ? '▾' : '▸') + '</span><b>' + esc(dayText(dy.day)) + '</b><span class="n">' + cases(dy.count) + '</span>' +
        '<span class="m">' + money(dy.share) + '</span></button>' + (open ? (dy.cases || []).map(caseRow).join('') : '') + '</div>';
    });
    h += '</div><div class="da-box"><h2>ما صُرف لي</h2>';
    if (!pays.length) h += '<div class="da-empty">لم يُصرف لك شيء في هذه الفترة.</div>';
    pays.forEach(function (p) {
      h += '<div class="da-pay" data-da-pay><span>' + esc(ymd(p.day)) + ' · ' + esc(METHOD[p.method] || p.method || '') + '</span><b>' + money(p.amount) + '</b></div>';
    });
    h += '<div class="da-note">الصرف يتم من الحسابات أو الاستقبال كالمعتاد؛ هذه الشاشة للعرض فقط.<br>' +
      'لا تظهر هنا أرقام هواتف المرضى ولا حالات أطباء آخرين، ويظهر الاسم الأول ورقم الملف فقط.</div></div></div>';
    return h;
  }

  function draw(msg) {
    if (!S.root) return;
    var v = S.data;
    S.root.innerHTML = '<div class="da" data-da>' + head(v ? subText(v) : '') + chips() +
      (msg ? '<div class="da-msg" data-da-msg>' + esc(msg) + '</div>' : v ? body(v) : '<div class="da-msg">جارٍ التحميل…</div>') + '</div>';
    wire();
  }
  function wire() {
    var r = S.root;
    r.querySelector('[data-da-back]').onclick = function () { if (S.onBack) S.onBack(); };
    r.querySelector('[data-da-refresh]').onclick = function () { load(); };
    Array.prototype.forEach.call(r.querySelectorAll('[data-da-period]'), function (b) {
      b.onclick = function () {
        var k = b.getAttribute('data-da-period');
        S.period = k;
        if (k === 'custom') { if (!S.from && S.data) { S.from = S.data.from; S.to = S.data.to; } draw(); return; }
        var rg = range(k, S.data && S.data.today);
        S.from = rg[0]; S.to = rg[1]; load();
      };
    });
    var ap = r.querySelector('[data-da-apply]');
    if (ap) ap.onclick = function () {
      var f = r.querySelector('[data-da-from]').value, t = r.querySelector('[data-da-to]').value;
      if (!f || !t || f > t) { draw('اختر تاريخ البداية ثم تاريخ النهاية (البداية قبل النهاية).'); return; }
      S.from = f; S.to = t; load();
    };
    var bs = r.querySelector('[data-da-branch]');
    if (bs) bs.onchange = function () { S.branch = bs.value || null; load(); };
    Array.prototype.forEach.call(r.querySelectorAll('[data-da-day]'), function (b) {
      b.onclick = function () { var k = b.getAttribute('data-da-day'); S.open[k] = b.getAttribute('aria-expanded') !== 'true'; draw(); };
    });
  }
  function load() {
    if (S.busy) return Promise.resolve();
    S.busy = true;
    if (!S.data) draw();
    return rpc({ p_from: S.from, p_to: S.to, p_branch: S.branch }).then(function (v) {
      S.busy = false; S.data = v || {}; S.from = S.data.from; S.to = S.data.to; draw();
    }).catch(function (e) {
      S.busy = false;
      var m = errText(e);
      if (e && e.code === '42501') m = 'هذه الشاشة للطبيب المرتبط ملفه بحسابه فقط. إن كنت طبيبًا ولا يظهر حسابك، اطلب من الإدارة ربط ملفك.';
      draw(m);
    });
  }
  function render(container, opts) {
    css();
    S.root = container; S.onBack = (opts && opts.onBack) || null; S.data = null; S.open = {};
    S.period = 'month'; S.from = null; S.to = null; S.branch = null;
    return load();
  }
  w.SSMPDDoctorAccount = { render: render, _state: S };
})(window, document);

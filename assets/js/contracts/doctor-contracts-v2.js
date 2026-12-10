/* «عقود الأطباء والموظفين» — new look (owner «موافق على تصور العقود، واخفي خانة الفترة» 2026-11-30, mockup docs/ui-references/mockups/20261130/contracts.html,
   help 414). Display only: every action is an existing [data-fin-action] (same modals, same RPCs); nothing is removed — the per-contract commands
   live in the doctor's contracts table and the rest of the doctor's commands in its «⋯» menu.
   Data: the full contract list + server counts (clinic_finance_doctor_contracts_all, 20261130300000), HR doctors without a contract
   (SSMPDDoctorAccounts), signature states (SSMPDContractSignature). Doctors flagged «تجريبي» by the owner are not shown anywhere. */
(function () {
  'use strict';
  var K = function () { return window.SSMPDDoctorContractsKit || {}; };
  var state = { filter: 'attn', q: '', dept: '', open: {}, shown: 50, sel: {} }, last = null;
  var PAGE = 50;
  function norm(v) {
    return String(v == null ? '' : v).toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, '')
      .replace(/[٠-٩]/g, function (x) { return String('٠١٢٣٤٥٦٧٨٩'.indexOf(x)); }).trim();
  }
  /* owner 2026-12-04 («موافق على شكل شاشة عقود الأطباء والموظفين», mockup docs/ui-references/mockups/20261204/contracts-bulk.html):
     pick people with a checkbox (or «اختيار الكل») and act on all their contracts at once — the reviewer approves/rejects (contract_review_batch,
     ≤200 per call), the maker sends for signature (clinic_finance_contract_signature_command 'send' per doctor + reference). Same RPCs as the
     per-doctor buttons; the owner's own pending rows count only with the server's owner exception (20261205270000). */
  function reviewable(x, d) { return d && d.can_review ? x.pending.filter(function (c) { return c.created_by !== d.me || d.owner_override; }) : []; }
  function awaiting(x, d) { return d ? x.pending.filter(function (c) { return c.created_by === d.me && !d.owner_override; }) : []; }
  function sendable(x, d) { return d && d.can_create ? sendGroups(x) : []; }
  function selectable(x, d) { return reviewable(x, d).length > 0 || sendable(x, d).length > 0; }
  function sigInfo() { var S = window.SSMPDContractSignature; return S && typeof S.info === 'function' ? S.info() : null; }
  function testKeys() { var f = window.SSMPDDoctorTestKeys; return f ? f() : []; }
  function hrPeople() { var A = window.SSMPDDoctorAccounts; return A && typeof A.people === 'function' ? A.people() : []; }
  function hrNeeding() { var A = window.SSMPDDoctorAccounts, t = testKeys(); return (A && typeof A.needing === 'function' ? A.needing() : []).filter(function (p) { return t.indexOf(p.contract_key) < 0; }); }
  function initial(n) { n = String(n || '').replace(/^(د|أ|ا)\.\s*/, '').trim(); return n ? n.charAt(0) : '؟'; }

  /* one entry per doctor (contract holders + HR doctors without a contract) */
  function doctors(d) {
    var k = K(), today = k.dcToday ? k.dcToday(d) : (d.today || ''), t = testKeys(), by = {}, order = [], info = sigInfo(), sigMap = info && info.contracts || {};
    (d.doctor_contracts || []).forEach(function (c) { if (t.indexOf(c.doctor_key) >= 0) return; if (!by[c.doctor_key]) { by[c.doctor_key] = []; order.push(c.doctor_key); } by[c.doctor_key].push(c); });
    var dept = {}, hrName = {}; hrPeople().forEach(function (p) { if (p.contract_key) { dept[p.contract_key] = p.department || ''; if (p.full_name) hrName[p.contract_key] = p.full_name; } });
    var list = order.map(function (key) {
      var cs = by[key], st = cs.map(function (c) { return k.dcState(c, today); }), rates = [], soonDays = null;
      cs.forEach(function (c, i) { if (st[i][0] === 'old') return; if (c.fee_kind === 'fixed') rates.push('ثابت'); else rates.push(Number(c.rate)); });
      var pct = rates.filter(function (x) { return typeof x === 'number'; }).sort(function (a, b) { return a - b; });
      var rateTxt = pct.length ? (pct[0] === pct[pct.length - 1] ? pct[0] + '%' : pct[0] + '% – ' + pct[pct.length - 1] + '%') : (rates.length ? 'مبلغ ثابت' : '—');
      var pending = cs.filter(function (c) { return c.status === 'pending'; });
      var live = cs.filter(function (c, i) { return st[i][0] === 'live' || st[i][0] === 'soon'; });
      cs.forEach(function (c, i) { if (st[i][0] === 'soon') { var n = Math.round((Date.parse(c.valid_to) - Date.parse(today)) / 864e5); if (soonDays == null || n < soonDays) soonDays = n; } });
      var unsigned = info ? live.filter(function (c) { var s = sigMap[c.id]; return !s || s.state !== 'accepted'; }) : [];
      var scopeDept = (cs.filter(function (c) { return String(c.service_scope || '').indexOf('قسم:') === 0; })[0] || {}).service_scope;
      var kind = pending.length ? 'pending' : unsigned.length ? 'unsigned' : soonDays != null ? 'soon' : live.length ? 'ok' : 'old';
      /* owner 2026-12-04 «موافق نوحد الأسماء»: one name per person = the HR name (other spellings still match the search) */
      var spell = cs.reduce(function (a, c) { if (c.doctor_name && a.indexOf(c.doctor_name) < 0) a.push(c.doctor_name); return a; }, []);
      return { key: key, name: hrName[key] || cs[0].doctor_name || key, spellings: spell, dept: dept[key] || (scopeDept ? String(scopeDept).slice(4) : ''), cs: cs, st: st, rate: rateTxt, pending: pending, live: live,
        unsigned: unsigned, soonDays: soonDays, kind: kind, attn: kind === 'pending' || kind === 'unsigned' || kind === 'soon' };
    });
    var have = {}; list.forEach(function (x) { have[x.key] = 1; });
    var hr = hrNeeding().filter(function (p) { return !have[p.contract_key]; }).map(function (p) {
      return { key: p.contract_key, name: p.full_name, dept: p.department || '', cs: [], st: [], rate: '—', pending: [], live: [], unsigned: [], soonDays: null, kind: 'nocontract', attn: true, person: p.person_id, hrTitle: p.job_title || '' };
    });
    var rank = { nocontract: 0, pending: 1, unsigned: 2, soon: 3, ok: 4, old: 5 };
    return hr.concat(list).sort(function (a, b) { return (rank[a.kind] - rank[b.kind]) || String(a.name).localeCompare(String(b.name), 'ar'); });
  }
  function match(x, f, d) {
    if (f === 'review') return reviewable(x, d).length > 0; if (f === 'awaiting') return awaiting(x, d).length > 0;
    if (f === 'all') return true; if (f === 'attn') return x.attn; if (f === 'nocontract') return x.kind === 'nocontract';
    if (f === 'unsigned') return x.unsigned.length > 0; if (f === 'soon') return x.soonDays != null; if (f === 'old') return x.kind === 'old'; return true;
  }
  function pill(x) {
    if (x.kind === 'nocontract') return '<span class="dcv2-pill o">من غير عقد</span>';
    if (x.kind === 'pending') return '<span class="dcv2-pill b">' + x.pending.length + ' قيد الاعتماد</span>';
    if (x.kind === 'unsigned') return '<span class="dcv2-pill r">' + (x.unsigned.length === 1 ? 'عقد مش موقّع' : x.unsigned.length + ' مش موقّعين') + '</span>';
    if (x.kind === 'soon') return '<span class="dcv2-pill o">بينتهي خلال ' + x.soonDays + ' يوم</span>';
    if (x.kind === 'old') return '<span class="dcv2-pill g">منتهي / مرفوض</span>';
    return '<span class="dcv2-pill v">' + (sigInfo() ? 'كله موقّع ✓' : 'ساري') + '</span>';
  }
  function sendGroups(x) { var by = {}, o = []; x.unsigned.forEach(function (c) { if (!by[c.reference]) { by[c.reference] = []; o.push(c.reference); } by[c.reference].push(c); }); return o.map(function (r) { return by[r]; }); }
  /* the ONE next-step button, by state; null when there is nothing for this person to do */
  function nextStep(x, d, b) {
    if (x.kind === 'nocontract') return d.can_create ? b('doctor-contract-for', x.person, '＋ إضافة عقد').replace('btn ghost sm', 'btn btn-primary sm dcv2-go o') : '';
    if (x.kind === 'pending') {
      var mine = x.pending.filter(function (c) { return (c.created_by !== d.me || d.owner_override); });
      if (d.can_review && mine.length > 1) return b('doctor-contracts-review-all', x.key, 'اعتماد الـ' + mine.length + ' ' + (mine.length > 10 ? 'عقد' : 'عقود')).replace('btn ghost sm', 'btn btn-primary sm dcv2-go').replace('<button', '<button data-dcv2-yes');
      if (d.can_review && mine.length === 1) return b('doctor-contract-review', mine[0].id, 'اعتماد العقد').replace('btn ghost sm', 'btn btn-primary sm dcv2-go').replace('<button', '<button data-dcv2-yes');
    }
    if (x.unsigned.length && d.can_create) { var g = sendGroups(x)[0]; return b('contract-signature-send', g[0].id, 'إرسال ' + x.unsigned.length + ' للتوقيع').replace('btn ghost sm', 'btn btn-primary sm dcv2-go'); }
    if (x.soonDays != null && d.can_create) {
      var soon = x.live.filter(function (c, i) { return c.valid_to && Math.round((Date.parse(c.valid_to) - Date.parse(K().dcToday(d))) / 864e5) <= 30; })[0];
      if (soon) return b('doctor-contract-revise', soon.id, 'تجديد').replace('btn ghost sm', 'btn ghost sm dcv2-go2');
    }
    return x.cs.length && (d.can_create || d.can_review) ? b('doctor-statement', x.key, 'كشف الحساب').replace('btn ghost sm', 'btn ghost sm dcv2-go2') : '';
  }
  /* every other command of the doctor (nothing removed) */
  function moreMenu(x, d, b) {
    var items = [];
    if (x.kind === 'nocontract') { if (d.can_create) items.push(b('doctor-contract-for', x.person, 'إعداد عقد')); }
    else {
      if (d.can_create || d.can_review) { items.push(b('doctor-statement', x.key, 'كشف الحساب')); items.push(b('contract-marketing', x.cs[0].id, 'الصورة والنشر')); }
      var pend = d.can_review ? x.pending.filter(function (c) { return (c.created_by !== d.me || d.owner_override); }) : [];
      if (pend.length > 1) items.push(b('doctor-contracts-review-all', x.key, 'مراجعة كل المعلّق (' + pend.length + ')'));
      if (d.can_create) sendGroups(x).forEach(function (g, i, a) { items.push(b('contract-signature-send', g[0].id, 'إرسال للتوقيع' + (a.length > 1 ? ' (' + g[0].reference + ')' : ''))); });
      var info = sigInfo(), cc = info && info.consents && info.consents[x.key];
      if (cc && cc.acceptance_id) items.push(b('contract-signed-view', cc.acceptance_id, 'عرض الإقرار الموقّع'));
      if (d.can_create) items.push(b('dcv2-new-for', x.key, '＋ عقد جديد لـ' + x.name));
    }
    if (!items.length) return '';
    return '<details class="dcv2-more"><summary aria-label="أوامر تانية للدكتور">⋯</summary><div class="dcv2-menu">' + items.join('') + '</div></details>';
  }
  function sigCell(c, h) {
    var info = sigInfo(), s = info && info.contracts && info.contracts[c.id];
    if (!info) return '<span class="dcv2-sig">—</span>';
    if (!s) return '<span class="dcv2-pill r">مش موقّع</span>';
    var S = window.SSMPDContractSignature, t = S && S.stateText ? S.stateText(s) : s.state;
    return '<span class="dcv2-pill ' + (s.state === 'accepted' ? 'v' : s.state === 'pending' ? 'b' : 'r') + '">' + h.esc(s.state === 'accepted' ? 'موقّع ✓' : s.state === 'pending' ? 'مستني الدكتور' : s.state === 'rejected' ? 'رفض' : 'محتاج إعادة إرسال') + '</span>' +
      (s.state !== 'accepted' ? '<small class="dcv2-sub">' + h.esc(t) + '</small>' : '') +
      (s.acceptance_id && s.state === 'accepted' ? ' ' + h.btn('contract-signed-view', s.acceptance_id, 'عرض الموقّع') : '');
  }
  /* owner 2026-12-04: a contract the owner approved himself (exception to maker≠checker) carries a visible badge, read from the server's note */
  function ownerMark(c) { var t = String(c.review_note || '') + ' ' + String(c.end_reason || ''); return t.indexOf('اعتماد استثنائي من المالك') >= 0 ? ' <span class="dc-pill dc-owner" data-dc-owner-override title="اعتمده المالك بنفسه — استثناء من قاعدة إن اللي بيسجّل مايعتمدش">اعتماد استثنائي من المالك</span>' : ''; }
  function contractCmds(c, d, b, list) {
    var k = K(), g = k.groupOf ? k.groupOf(c, list) : [];
    if (c.status === 'pending') {
      if (d.can_review && (c.created_by !== d.me || d.owner_override)) return b('doctor-contract-review', c.id, 'مراجعة العقد') + (g.length > 1 ? ' ' + b('doctor-contract-review-batch', c.id, 'مراجعة المجموعة (' + g.length + ')') : '');
      return '<small class="dcv2-sub">' + (c.created_by === d.me ? 'بانتظار مراجعة حساب آخر' : 'تحتاج صلاحية المراجعة') + '</small>';
    }
    if (c.end_request_last_day) return '<small class="dcv2-sub">طلب إنهاء — آخر يوم ' + c.end_request_last_day + '</small> ' + (d.can_review && (c.end_requested_by !== d.me || d.owner_override) ? b('doctor-contract-end-review', c.id, 'مراجعة طلب الإنهاء') : '<small class="dcv2-sub">' + (c.end_requested_by === d.me ? 'بانتظار مراجعة حساب آخر' : 'تحتاج صلاحية المراجعة') + '</small>');
    if (c.status === 'active' && d.can_create) {
      var info = sigInfo(), s = info && info.contracts && info.contracts[c.id], send = info && (!s || s.state !== 'accepted') && !c.ended_at ? b('contract-signature-send', c.id, 'إرسال للتوقيع') + ' ' : '';
      return send + '<details class="dcv2-more"><summary aria-label="أوامر العقد">⋯</summary><div class="dcv2-menu">' + b('doctor-contract-revise', c.id, 'تعديل العقد') + (c.ended_at ? '' : b('doctor-contract-end', c.id, 'إنهاء العقد').replace('class="btn ghost sm"', 'class="btn ghost sm dc-danger"')) + retroBtn(c, d, b) + '</div></details>';
    }
    if (c.status === 'active' && d.can_review && retroBtn(c, d, b)) return retroBtn(c, d, b);
    return '—';
  }
  /* owner 2026-12-10 (option ج, mig 20261210910000): «تطبيق نسبة حالة الدكتور بأثر رجعي» — an active percent contract without an own-case
     rate; the accountant files it, the financial manager reviews it from the same button (finance-doctors.js 'doctor-contract-retro') */
  function retroBtn(c, d, b) {
    if (c.status !== 'active' || (c.fee_kind && c.fee_kind !== 'percent') || (c.own_patient_rate != null && c.own_patient_rate !== '') || c.ended_at) return '';
    return (d.can_create || d.can_review) ? b('doctor-contract-retro', c.id, 'تطبيق نسبة حالة الدكتور بأثر رجعي') : '';
  }
  function detail(x, d, h) {
    var k = K(), e = h.esc, b = h.btn, m = h.money, today = k.dcToday(d), all = d.doctor_contracts || [];
    if (x.kind === 'nocontract') return '<div class="dcv2-det" data-dcv2-det="' + e(x.key) + '"><p class="dcv2-sub">' + e(x.name) + ' متسجّل في الموارد البشرية' + (x.hrTitle ? ' (' + e(x.hrTitle) + ')' : '') + ' ولسه ملوش عقد أتعاب.</p></div>';
    var cur = x.cs.filter(function (c, i) { return x.st[i][0] !== 'old'; }), old = x.cs.filter(function (c, i) { return x.st[i][0] === 'old'; });
    var signed = x.live.length - x.unsigned.length, info = sigInfo();
    var line = cur.length + ' عقد' + (info ? ' · ' + signed + ' موقّع · ' + x.unsigned.length + ' مستنيين توقيع' : '') + (x.pending.length ? ' · ' + x.pending.length + ' قيد الاعتماد' : '');
    var row = function (c) {
      var st = k.dcState(c, today);
      return '<tr data-dcv2-c="' + e(c.id) + '"><td data-th="الخدمة / القسم">' + k.scopeHtml(c.service_scope, e) + (c.supersedes ? ' <small class="dcv2-sub">(إصدار معدّل)</small>' : '') + (c.ended_at ? ' <small class="dcv2-sub">(اتنهى بقرار — ' + e(c.end_reason || '') + ')</small>' : '') + '</td>' +
        '<td data-th="النسبة">' + k.feeText(c, m) + '<small class="dcv2-sub">' + e((k.basis[c.basis] || '') + (c.deduction && c.deduction !== 'none' ? ' · ' + (k.deduct[c.deduction] || '') : '')) + '</small></td>' +
        '<td data-th="من">' + e(k.dcDate(c.valid_from)) + '</td><td data-th="إلى">' + e(k.dcDate(c.valid_to)) + '<span class="dc-pill dc-' + st[2] + '" data-dc-state="' + st[0] + '">' + e(st[1]) + '</span>' + ownerMark(c) + '</td>' +
        '<td data-th="التوقيع">' + (c.status === 'active' && !c.ended_at ? sigCell(c, h) : '—') + '</td><td class="dcv2-cmds" data-th="الأوامر">' + contractCmds(c, d, b, all) + '</td></tr>';
    };
    var head = '<thead><tr><th>الخدمة / القسم</th><th>النسبة</th><th>من</th><th>إلى</th><th>التوقيع</th><th>الأوامر</th></tr></thead>';
    return '<div class="dcv2-det" data-dcv2-det="' + e(x.key) + '"><div class="dcv2-det-h"><span>' + e(line) + '</span>' + (d.can_create ? b('dcv2-new-for', x.key, '＋ عقد جديد لـ' + x.name) : '') + '</div>' +
      '<div class="dcv2-tw"><table class="dcv2-ct">' + head + '<tbody>' + cur.map(row).join('') + '</tbody>' +
      (old.length ? '<tbody data-dcv2-old hidden>' + old.map(row).join('') + '</tbody>' : '') + '</table></div>' +
      (old.length ? '<button type="button" class="btn ghost sm" data-dcv2-oldbtn>السجل القديم (' + old.length + ')</button>' : '') + '</div>';
  }
  function kpis(d, list) {
    var c = d.doctor_contracts_counts || {}, info = sigInfo();
    var docs = c.doctors_active != null ? c.doctors_active : list.filter(function (x) { return x.live.length; }).length;
    var act = c.active_now != null ? c.active_now : list.reduce(function (s, x) { return s + x.live.length; }, 0);
    var k = K(), today = k.dcToday ? k.dcToday(d) : '', soon = c.ending_30 != null ? c.ending_30 : list.reduce(function (s, x) { return s + x.live.filter(function (q) { return k.dcState(q, today)[0] === 'soon'; }).length; }, 0);
    var unsigned = info ? list.filter(function (x) { return x.unsigned.length; }).length : null, none = list.filter(function (x) { return x.kind === 'nocontract'; }).length;
    var card = function (k, n, t, cls) { return '<button type="button" class="dcv2-kpi' + (cls ? ' ' + cls : '') + '" data-dcv2-kpi="' + k + '" aria-pressed="' + (state.filter === k) + '"><b>' + (n == null ? '—' : n) + '</b><span>' + t + '</span></button>'; };
    return '<div class="dcv2-kpis">' + card('all', docs, 'دكتور عليه عقود') + card('all', act, 'عقد ساري') + card('nocontract', none, 'دكتور من غير عقد', 'o') + card('unsigned', unsigned, 'دكتور عقوده مش موقّعة', 'o') + card('soon', soon, 'عقد بينتهي خلال 30 يوم', 'o') + '</div>';
  }
  function body(d, h) {
    var e = h.esc, b = h.btn, list = doctors(d), q = norm(state.q), counts = {};
    ['review', 'awaiting', 'all', 'attn', 'nocontract', 'unsigned', 'soon', 'old'].forEach(function (f) { counts[f] = list.filter(function (x) { return match(x, f, d); }).length; });
    var nRev = list.reduce(function (s2, x) { return s2 + reviewable(x, d).length; }, 0), nAw = list.reduce(function (s2, x) { return s2 + awaiting(x, d).length; }, 0);
    if (!state.touched && state.filter === 'attn' && nRev) state.filter = 'review';
    if (!state.touched && state.filter === 'review' && !nRev) state.filter = 'attn';
    if (!state.touched && state.filter === 'attn' && !counts.attn) state.filter = 'all';
    var depts = {}; list.forEach(function (x) { if (x.dept) depts[x.dept] = 1; });
    var shown = list.filter(function (x) {
      if (!match(x, state.filter, d)) return false; if (state.dept && x.dept !== state.dept) return false;
      if (!q) return true; var k = K(); return norm([x.name, x.key, x.dept].concat(x.spellings || []).concat(x.cs.map(function (c) { return (k.scopeText ? k.scopeText(c.service_scope) : c.service_scope); })).join(' ')).indexOf(q) >= 0;
    });
    var chips = (nRev ? [['review', 'مستني اعتمادي', nRev]] : []).concat(nAw ? [['awaiting', 'مستني المراجعة', nAw]] : []).concat([['all', 'الكل'], ['attn', 'محتاجين حاجة منك'], ['nocontract', 'من غير عقد'], ['unsigned', 'مش موقّع'], ['soon', 'بينتهي قريب'], ['old', 'منتهي / مرفوض']]).map(function (c) {
      return '<button type="button" class="dcv2-chip' + (c[0] === 'nocontract' || c[0] === 'unsigned' || c[0] === 'soon' ? ' o' : c[0] === 'review' ? ' b' : '') + '" data-dcv2-filter="' + c[0] + '" aria-pressed="' + (state.filter === c[0]) + '"' + (c[2] != null ? ' title="' + c[2] + ' عقد"' : '') + '>' + c[1] + ' <bdi>' + (c[2] != null ? c[2] : counts[c[0]]) + '</bdi></button>';
    }).join('');
    var tools = '<div class="dcv2-tools"><div class="dcv2-chips" role="group" aria-label="فلتر الدكاترة">' + chips + '</div><div class="dcv2-search"><input type="search" data-dcv2-q placeholder="ابحث باسم الدكتور أو الكود أو الخدمة…" aria-label="ابحث باسم الدكتور أو الكود أو الخدمة" value="' + e(state.q) + '">' +
      '<button type="button" class="btn ghost sm" data-dcv2-openall>' + (state.allOpen ? 'قفل الكل' : 'فتح الكل') + '</button>' + '<select data-dcv2-dept aria-label="القسم"><option value="">القسم: الكل</option>' + Object.keys(depts).sort(function (a, c) { return a.localeCompare(c, 'ar'); }).map(function (x) { return '<option value="' + e(x) + '"' + (state.dept === x ? ' selected' : '') + '>' + e(x) + '</option>'; }).join('') + '</select></div></div>';
    var page = shown.slice(0, state.shown);
    Object.keys(state.sel).forEach(function (key) { if (!list.some(function (x) { return x.key === key && selectable(x, d); })) delete state.sel[key]; });
    var pickable = shown.filter(function (x) { return selectable(x, d); }), picked = list.filter(function (x) { return state.sel[x.key]; });
    var rows = page.map(function (x) {
      var open = !!state.open[x.key], rv = reviewable(x, d), aw = awaiting(x, d), can = selectable(x, d);
      var cnt = (rv.length ? '<span class="dcv2-pill b" data-dcv2-n="review">' + rv.length + ' مستني اعتمادك</span>' : '') + (aw.length ? '<span class="dcv2-pill b" data-dcv2-n="awaiting">' + aw.length + ' مستني المراجعة</span>' : '') +
        (x.live.length ? '<span class="dcv2-pill v" data-dcv2-n="live">' + x.live.length + ' ساري</span>' : '');
      return '<div class="dcv2-doc' + (x.kind === 'nocontract' || x.attn ? ' attn' : '') + (x.kind === 'nocontract' ? ' none' : '') + (open ? ' is-open' : '') + '" data-dcv2-doc="' + e(x.key) + '" data-dcv2-kind="' + x.kind + '">' +
        '<div class="dcv2-row" data-dcv2-toggle role="button" tabindex="0" aria-expanded="' + open + '">' +
        (pickable.length && can ? '<label class="dcv2-cb" title="اختار ' + e(x.name) + '"><input type="checkbox" data-dcv2-sel="' + e(x.key) + '" aria-label="اختار ' + e(x.name) + '"' + (state.sel[x.key] ? ' checked' : '') + '></label>'
          : '<span class="dcv2-av" aria-hidden="true">' + e(initial(x.name)) + '</span>') +
        '<div class="dcv2-who"><b>' + e(x.name) + '</b><small>' + e(x.key + (x.kind === 'nocontract' ? ' · موارد بشرية' : '')) + '</small>' + (cnt ? '<span class="dcv2-counts">' + cnt + '</span>' : '') +
        (aw.length ? '<small class="dcv2-sub" data-dcv2-maker-line>المراجعة عند حساب تاني — اللي بيسجّل العقد مايعتمدهوش</small>' : '') + '</div><div class="dcv2-c dcv2-dept">' + e(x.dept || '—') + '</div>' +
        '<div class="dcv2-c">' + (x.cs.length ? x.cs.length : '—') + '</div><div class="dcv2-c" dir="ltr">' + e(x.rate) + '</div><div class="dcv2-c">' + pill(x) + '</div>' +
        '<div class="dcv2-act">' + nextStep(x, d, b) + moreMenu(x, d, b) + '</div><span class="dcv2-chev" aria-hidden="true">‹</span></div>' + (open ? detail(x, d, h) : '') + '</div>';
    }).join('');
    var bulk = '';
    if (d.can_review) { var n = 0, docs = {}; (d.doctor_contracts || []).forEach(function (c) { if (c.status === 'pending' && (c.created_by !== d.me || d.owner_override) && testKeys().indexOf(c.doctor_key) < 0) { n++; docs[c.doctor_key] = 1; } });
      if (n > 1) bulk = '<div class="dcu-bulk" data-dcu-bulk><span><b>' + n + ' ' + (n > 10 ? 'عقد' : 'عقود') + '</b> محتاجين اعتمادك — من ' + Object.keys(docs).length + ' دكتور</span>' + b('doctor-contracts-review-everyone', 'all', 'مراجعة كل المعلّق (' + n + ')') + '</div>'; }
    var c = d.doctor_contracts_counts, foot = '<p class="dcv2-foot" data-dc-total>عرض ' + page.length + ' من ' + shown.length + ' دكتور' + (c && c.total != null ? ' · ' + c.total + ' عقد من السيرفر بالعدد الحقيقي' : '') +
      (c && (c.truncated || (d.doctor_contracts || []).length < c.total) ? ' — <b>مش كلهم ظاهرين، حدّث الصفحة</b>' : '') + '</p>';
    var selRow = '', bar = '';
    if (pickable.length) {
      var allOn = pickable.every(function (x) { return state.sel[x.key]; });
      var nR = picked.reduce(function (s2, x) { return s2 + reviewable(x, d).length; }, 0), nG = picked.reduce(function (s2, x) { return s2 + sendable(x, d).length; }, 0);
      var nC = picked.reduce(function (s2, x) { return s2 + reviewable(x, d).length + sendable(x, d).reduce(function (s3, g) { return s3 + g.length; }, 0); }, 0);
      selRow = '<div class="dcv2-selall" data-dcv2-selrow><label><input type="checkbox" data-dcv2-selall' + (allOn ? ' checked' : '') + '> اختيار الكل <small>(' + pickable.length + ' في الفلتر ده)</small></label>' +
        '<span data-dcv2-selcount>' + (picked.length ? 'متحدد ' + nC + ' عقد · ' + picked.length + ' ' + (picked.length > 10 || picked.length < 3 ? 'شخص' : 'أشخاص') : 'محددتش حد لسه') + '</span></div>';
      if (picked.length) bar = '<div class="dcv2-bar" data-dcv2-bar role="toolbar" aria-label="أوامر المحدد">' +
        (nR ? '<button type="button" class="btn btn-primary" data-dcv2-bulk="approve">اعتماد المحدد (' + nR + ')</button><button type="button" class="btn dc-danger" data-dcv2-bulk="reject">رفض المحدد</button>' : '') +
        (nG ? '<button type="button" class="btn btn-primary o" data-dcv2-bulk="send">إرسال المحدد للتوقيع (' + nG + ')</button>' : '') +
        '<button type="button" class="btn ghost" data-dcv2-bulk="clear" aria-label="إلغاء الاختيار">✕ إلغاء</button></div>';
    }
    return kpis(d, list) + tools + bulk + selRow + '<div class="dcv2-list" data-dcv2-list><div class="dcv2-head" aria-hidden="true"><span></span><span>الدكتور</span><span>القسم</span><span>العقود</span><span>النسبة</span><span>الحالة</span><span>الخطوة الجاية</span><span></span></div>' +
      (rows || '<p class="dcv2-empty">مفيش دكاترة بالفلتر ده.</p>') + '</div>' + (shown.length > page.length ? '<button type="button" class="btn ghost sm dcv2-moreb" data-dcv2-page>اعرض ' + Math.min(PAGE, shown.length - page.length) + ' كمان</button>' : '') + foot + bar;
  }
  function html(d, h) {
    last = { d: d, h: h }; var b = h.btn, k = K(); if (k.loadSvcNames) k.loadSvcNames();
    setTimeout(function () { wire(); if (k.paintSvc) k.paintSvc(); }, 0);
    return '<div class="dcv2" data-dcv2><div class="dcv2-top"><p class="dc-lead">نسبة كل دكتور على كل خدمة أو قسم، ومدة سريانها، وحالة توقيعها.</p><div class="dcv2-actions">' +
      '<details class="dc-how dcv2-how"><summary aria-label="إزاي بتتحسب الأتعاب؟" title="إزاي بتتحسب الأتعاب؟">؟</summary><div class="dcv2-howp"><button type="button" class="dcv2-howx" data-dcv2-howx aria-label="اقفل الشرح">✕</button><ul><li>كل عقد فيه: الخدمة أو القسم، النسبة، من إمتى لإمتى.</li><li>عقد الخدمة المحددة ليه الأولوية على عقد القسم كله.</li><li>لو المريض رجّع فلوس أو اتعمله خصم، نسبة الدكتور بتقل بنفس النسبة. تمن المستلزمات اللي اتصرفت بيفضل محسوب لحد ما يترجع.</li><li>لو التأمين اتأخر في الدفع، ده مش بيقلل أتعاب الدكتور في عقود «عند تنفيذ الخدمة».</li><li>العقد الجديد لازم حساب تاني يراجعه ويعتمده — اللي عمل العقد مايقدرش يعتمده بنفسه.</li></ul></div></details>' +
      (d.can_create ? b('open-disbursement', 'doctor_payment', 'طلب صرف مستحقات') + b('doctor-contract', '', '＋ إضافة عقد').replace('btn ghost sm', 'btn btn-primary sm') : '') + '</div></div>' +
      '<div data-dcv2-body>' + body(d, h) + '</div></div>';
  }
  function redraw() {
    var box = document.querySelector('[data-dcv2-body]'); if (!box || !last) return;
    var y = window.scrollY, f = document.activeElement, fq = f && f.hasAttribute && f.hasAttribute('data-dcv2-q'), pos = fq ? f.selectionStart : 0;
    box.innerHTML = body(last.d, last.h); bindActions(box); var k = K(); if (k.paintSvc) k.paintSvc();
    if (fq) { var qi = box.querySelector('[data-dcv2-q]'); if (qi) { qi.focus(); try { qi.setSelectionRange(pos, pos); } catch (_) {} } }
    window.scrollTo(0, y);
  }
  function bindActions(root) {
    [].forEach.call(root.querySelectorAll('[data-fin-action]'), function (btn) {
      if (btn.onclick && !btn.__dcv2) return;   /* bound by the workspace already (its own act, e.g. «طلب صرف مستحقات») */
      btn.__dcv2 = true;
      btn.onclick = function (ev) {
        ev.stopPropagation(); var a = btn.getAttribute('data-fin-action'), id = btn.getAttribute('data-id'), cash = window.SSMPDFinanceCash, h = cash && cash.helpers, C = window.SSMPDFinanceControls;
        var more = btn.closest('details.dcv2-more'); if (more) more.open = false;
        if (C && C.act && h && last) C.act(a, id, last.d, h);
        if (btn.hasAttribute('data-dcv2-yes')) setTimeout(function () { var m = document.querySelector('.fc-modal'); if (!m) return; var ap = m.querySelector('[name="approval"]'), nt = m.querySelector('[name="note"]'); if (ap) ap.value = 'yes'; if (nt && !nt.value) nt.value = 'موافق'; }, 0);
      };
    });
  }
  function uuid() { return window.crypto && crypto.randomUUID ? crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function bulk(kind) {
    if (!last) return; var cash = window.SSMPDFinanceCash, d = last.d, h = (cash && cash.helpers) || last.h, db = window.SSMPDDb, e = h.esc, k = K(); if (!h.modal || !h.field) return;
    if (kind === 'clear') { state.sel = {}; redraw(); return; }
    var picked = doctors(d).filter(function (x) { return state.sel[x.key] && selectable(x, d); }); if (!picked.length) return;
    var relabel = function (ok, back) { setTimeout(function () { var m = document.querySelector('.fc-modal'); if (!m) return; var sb = m.querySelector('[type="submit"]'), cb = m.querySelector('[data-fc-cancel]'); if (sb) sb.textContent = ok; if (cb) cb.textContent = back; }, 0); };
    if (kind === 'approve' || kind === 'reject') {
      var cs = []; picked.forEach(function (x) { cs = cs.concat(reviewable(x, d)); });
      var mine = cs.filter(function (c) { return c.created_by === d.me; }).length, scopes = {};
      cs.forEach(function (c) { var t = (k.scopeText ? k.scopeText(c.service_scope) : c.service_scope) + ' ' + (c.fee_kind === 'fixed' ? 'مبلغ ثابت' : Number(c.rate) + '%'); scopes[t] = (scopes[t] || 0) + 1; });
      var top = Object.keys(scopes).sort(function (a, b) { return scopes[b] - scopes[a]; }), sum = top.slice(0, 4).map(function (t) { return '<span class="dcv2-sumr"><bdi>' + scopes[t] + '</bdi> × <bdi>' + e(t) + '</bdi></span>'; }).join('') + (top.length > 4 ? '<span class="dcv2-sumr">… و' + (top.length - 4) + ' نوع تاني</span>' : '');
      var approve = kind === 'approve';
      h.modal((approve ? 'اعتماد ' : 'رفض ') + cs.length + ' عقد',
        '<div class="dcv2-sum" data-dcv2-sum><b>' + picked.length + ' ' + (picked.length > 10 || picked.length < 3 ? 'شخص' : 'أشخاص') + ' · ' + cs.length + ' عقد</b>' + sum + '</div>' +
        (mine && d.owner_override ? '<p class="fc-note dc-owner-note" data-owner-override-note><b>اعتماد استثنائي — إنت اللي سجّلت العقود دي</b> (' + mine + ' من ' + cs.length + '). هيتكتب عليها «اعتماد استثنائي من المالك» ويتسجّل في سجل المراجعة.</p>' : '<p class="fc-note">عقودك إنت (اللي سجلتها) مش داخلة هنا.</p>') +
        h.field('note', approve ? 'ملاحظة الاعتماد (واحدة لكل العقود)' : 'سبب الرفض (واحد لكل العقود)', 'text', approve ? 'موافق' : '', 'required minlength="3"') +
        '<p class="fc-note">' + (cs.length > 200 ? 'هيتبعتوا على ' + Math.ceil(cs.length / 200) + ' دفعات (200 في الدفعة). ' : '') + 'لو عقد واحد فيه مشكلة (زي تداخل مع عقد ساري) دفعته كلها مش هتتحفظ، وهنوريك الرسالة.</p>',
        async function (v) {
          var ids = cs.map(function (c) { return c.id; }), done = 0;
          for (var i = 0; i < ids.length; i += 200) {
            try { await db.financeDoctorCommand('contract_review_batch', { ids: ids.slice(i, i + 200), approve: approve, note: v.note }, uuid()); done += Math.min(200, ids.length - i); }
            catch (err) { if (done) { state.sel = {}; throw new Error('اتحفظ ' + done + ' عقد، والباقي (' + (ids.length - done) + ') ماتحفظش: ' + ((err && err.message) || err)); } throw err; }
          }
          state.sel = {};
        });
      relabel(approve ? 'تأكيد الاعتماد' : 'تأكيد الرفض', 'رجوع');
      return;
    }
    if (kind === 'send') {
      var gs = []; picked.forEach(function (x) { sendable(x, d).forEach(function (g) { gs.push(g); }); });
      var n = gs.reduce(function (s2, g) { return s2 + g.length; }, 0);
      h.modal('إرسال ' + gs.length + ' للتوقيع',
        '<div class="dcv2-sum" data-dcv2-sum><b>' + picked.length + ' ' + (picked.length > 10 || picked.length < 3 ? 'شخص' : 'أشخاص') + ' · ' + n + ' عقد معتمد</b><br>كل شخص هيوصله على حسابه عقد بالنص المنشور + جدول عقوده المعتمدة (طلب لكل مرجع). أي طلب سابق مستني الدكتور بيتلغي ويتبعت الجديد.</div>',
        async function () {
          var ok = 0;
          for (var i = 0; i < gs.length; i++) {
            var c = gs[i][0], r = await db.client.rpc('clinic_finance_contract_signature_command', { p_action: 'send', p_payload: { doctor_key: c.doctor_key, reference: c.reference }, p_token: uuid() });
            if (r && r.error) { if (ok) state.sel = {}; throw new Error((ok ? 'اتبعت ' + ok + ' من ' + gs.length + '، ووقف عند ' + c.doctor_name + ': ' : '') + (r.error.message || r.error)); }
            ok++;
          }
          state.sel = {}; var S = window.SSMPDContractSignature; if (S && typeof S.refresh === 'function') { try { await S.refresh(); } catch (_) {} }
        });
      relabel('إرسال', 'رجوع');
    }
  }
  var wired = false;
  function wire() {
    var root = document.querySelector('[data-dcv2]'); if (!root) return; bindActions(root);
    /* the top buttons may sit in the section header (one header — finance-cash dcv2Head) */
    [].forEach.call(document.querySelectorAll('[data-dcv2-howx]'), function (x) { x.onclick = function () { var hw = x.closest('details'); if (hw) hw.open = false; }; });
    if (root.__dcv2) return; root.__dcv2 = true;
    root.addEventListener('click', function (ev) {
      var t = ev.target, x;
      if ((x = t.closest('[data-dcv2-howx]'))) { var hw = x.closest('details'); if (hw) hw.open = false; return; }
      if ((x = t.closest('[data-dcv2-filter],[data-dcv2-kpi]'))) { state.filter = x.getAttribute('data-dcv2-filter') || x.getAttribute('data-dcv2-kpi'); state.touched = true; state.shown = PAGE; redraw(); return; }
      if ((x = t.closest('[data-dcv2-page]'))) { state.shown += PAGE; redraw(); return; }
      if ((x = t.closest('[data-dcv2-bulk]'))) { bulk(x.getAttribute('data-dcv2-bulk')); return; }
      if ((x = t.closest('[data-dcv2-openall]'))) { state.allOpen = !state.allOpen; state.open = {}; if (state.allOpen && last) doctors(last.d).forEach(function (q) { state.open[q.key] = true; }); redraw(); return; }
      if ((x = t.closest('[data-dcv2-oldbtn]'))) { var tb = x.parentNode.querySelector('[data-dcv2-old]'); if (tb) { tb.hidden = !tb.hidden; x.textContent = (tb.hidden ? 'السجل القديم' : 'إخفاء السجل القديم') + ' (' + tb.rows.length + ')'; } return; }
      if (t.closest('button,a,input,select,summary,details.dcv2-more')) return;
      if ((x = t.closest('[data-dcv2-toggle]'))) toggle(x.closest('[data-dcv2-doc]').getAttribute('data-dcv2-doc'));
    });
    root.addEventListener('keydown', function (ev) {
      var r = ev.target.closest && ev.target.closest('[data-dcv2-toggle]');
      if (r && ev.target === r && (ev.key === 'Enter' || ev.key === ' ')) { ev.preventDefault(); toggle(r.closest('[data-dcv2-doc]').getAttribute('data-dcv2-doc')); }
      if (ev.key === 'Escape') { var o = document.querySelector('details.dcv2-more[open]'); if (o) { o.open = false; return; } var hw = document.querySelector('details.dcv2-how[open]'); if (hw) hw.open = false; }
    });
    root.addEventListener('input', function (ev) { if (ev.target.hasAttribute('data-dcv2-q')) { state.q = ev.target.value; state.shown = PAGE; redraw(); } });
    root.addEventListener('change', function (ev) {
      var t = ev.target;
      if (t.hasAttribute('data-dcv2-dept')) { state.dept = t.value; state.shown = PAGE; redraw(); return; }
      if (t.hasAttribute('data-dcv2-sel')) { var key = t.getAttribute('data-dcv2-sel'); if (t.checked) state.sel[key] = true; else delete state.sel[key]; redraw(); return; }
      if (t.hasAttribute('data-dcv2-selall') && last) {
        var d = last.d, q = norm(state.q), kk = K();
        var shownNow = doctors(d).filter(function (x) { if (!match(x, state.filter, d) || (state.dept && x.dept !== state.dept)) return false; if (!q) return true; return norm([x.name, x.key, x.dept].concat(x.cs.map(function (c) { return kk.scopeText ? kk.scopeText(c.service_scope) : c.service_scope; })).join(' ')).indexOf(q) >= 0; });
        shownNow.forEach(function (x) { if (!selectable(x, d)) return; if (t.checked) state.sel[x.key] = true; else delete state.sel[x.key]; });
        redraw();
      }
    });
  }
  function toggle(key) { state.open[key] = !state.open[key]; redraw(); var el = document.querySelector('[data-dcv2-doc="' + (window.CSS && CSS.escape ? CSS.escape(key) : key) + '"] [data-dcv2-toggle]'); if (el) el.focus(); }
  /* «＋ عقد جديد لـ…»: the existing «إضافة عقد» form with the doctor's code and name filled in */
  var priorAct = null;
  function install() {
    var C = window.SSMPDFinanceControls; if (!C || C.__dcv2) return;
    priorAct = C.act;
    window.SSMPDFinanceControls = Object.assign({}, C, { __dcv2: true, act: function (a, id, d, h) {
      if (a === 'dcv2-new-for') {
        var c = (d.doctor_contracts || []).filter(function (x) { return x.doctor_key === id; })[0], top = window.SSMPDFinanceControls, run = top && top.act ? top.act : priorAct;
        var person = hrPeople().filter(function (p) { return p.contract_key === id && p.status !== 'ended'; })[0];
        if (person) return run('doctor-contract-for', person.person_id, d, h);   /* HR picker, prefilled */
        var r = run('doctor-contract', '', d, h), tries = 0;
        (function fill() {                                                   /* not in HR: the form's manual mode with the code and name */
          var f = document.querySelector('.fc-modal form'); if (!f || !c) return;
          var sel = f.querySelector('[data-hr-picker]');
          if (sel && !sel.querySelector('option[value="__manual"]') && ++tries < 40) return setTimeout(fill, 50);
          if (sel) { sel.value = '__manual'; sel.dispatchEvent(new Event('change', { bubbles: true })); }
          if (f.elements.doctor_key) { f.elements.doctor_key.value = c.doctor_key; f.elements.doctor_key.dispatchEvent(new Event('change', { bubbles: true })); }
          if (f.elements.doctor_name) f.elements.doctor_name.value = c.doctor_name;
        })();
        return r === undefined ? true : r;
      }
      return priorAct(a, id, d, h);
    } });
  }
  install();
  window.SSMPDDoctorContractsV2 = {
    html: html, redraw: redraw,
    setFilter: function (f, noDraw) { state.filter = f || 'attn'; state.touched = true; state.shown = PAGE; state.q = ''; state.dept = ''; if (!noDraw) redraw(); },
    state: function () { return Object.assign({}, state); },
    _doctors: doctors
  };
})();

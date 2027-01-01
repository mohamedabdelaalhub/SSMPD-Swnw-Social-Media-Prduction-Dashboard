/* «الخدمات المساندة» of a hospital (owner 2026-12-29): the list of services the person may open, and the super admin's setup (which services work, who does what,
   the settings, the names). The server decides all of it: hospital_home and hospital_admin (20261230100000_hospital_support_base.sql).
   A new service: one line in SRC, one in ICON, and its own file (kit.js says how it is written). */
(function (w, d) {
  'use strict';
  var H = w.SSMPDHospital, K = H.K, esc = K.esc;
  var SRC = {
    security: 'assets/js/hospital/security.js?v=h-2bde7791de3b',
    housekeeping: 'assets/js/hospital/housekeeping.js?v=h-da2298aa70b1',
    laundry: 'assets/js/hospital/laundry.js?v=h-a04e30609439',
    mortuary: 'assets/js/hospital/mortuary.js?v=h-84b3f56efa9e',
  };
  var ICON = { security: 'shield', housekeeping: 'spark', laundry: 'wash', mortuary: 'doc', kitchen: 'meal', produce: 'leaf', cleaning_supplies: 'drop', waste: 'bag' };
  /* names a hospital adds itself, and where they are used */
  var KIND = { office: ['الغرف الإدارية', 'فحص الأمن اليومي للأبواب والإضاءة'], area: ['المناطق العامة', 'خريطة النظافة: الاستقبال والممرات'], floor: ['الأدوار', 'المرور اليومي للنظافة'], department: ['الأقسام', 'حركة المواد والطلبات'], machine: ['ماكينات المغسلة', 'دورات الغسيل'] };

  /* cleaning supplies, waste, kitchen, hotel prices, produce and the summary: their own frame (hospital-ops-kit.js) and one file each */
  ['supplies', 'waste', 'kitchen', 'prices', 'produce', 'summary'].forEach(function (c) { SRC[c] = ['assets/js/hospital-ops-kit.js?v=h-85234ee1919a', 'assets/js/hospital-' + c + '.js?v=1']; });
  SRC.operations = 'assets/js/hospital/operations.js?v=h-a92d5cacc925'; ICON.operations = 'cal';
  ICON.supplies = 'drop'; ICON.summary = 'bed'; KIND.fridge = ['ثلاجات المطبخ', 'حرارة الثلاجات كل يوم'];

  function open(host, b, code, o, view) {
    var s = b.services.find(function (x) { return x.code === code; });
    function back() { home(host, b, o); }
    var up = o.from || (b.services.length > 1 || b.setup ? back : o.close);             /* o.from: opened from another screen (the bed board) */
    if (!SRC[code]) return Promise.resolve();
    return w.SSMPDLazy.script(SRC[code]).then(function () { if (!host.isConnected) return; var X = w.SSMPDHospOps && w.SSMPDHospOps[code]; if (X) return X.render(host, { branch: b.id, name: b.name, back: up, close: o.close, open: function (c, view) { open(host, b, c, o, view); }, view: view }); return H.start(host, { code: code, branch: b.id, name: b.name, title: s ? s.name : '', back: up, close: o.close }); },
      function (e) { if (w.SSMPDToast) w.SSMPDToast.error(e.message); });
  }
  function home(host, b, o) {
    var list = b.services.filter(function (s) { return SRC[s.code]; });
    host.innerHTML = '<div class="calm calm-one ibd hsp" dir="rtl" data-hospital-home><header class="calm-top">' + K.icon('back', 'back', 'رجوع') + '<div class="tt"><h2>الخدمات المساندة</h2><small><b>' + esc(b.name) + '</b></small></div>' + K.icon('close', 'x', 'إغلاق') + '</header>' +
      (list.length ? '<section class="calm-card"><div class="calm-lh"><h3>الخدمات ' + K.u(list.length) + '</h3></div>' + list.map(function (s) { var n = (b.notices || []).filter(function (x) { return x.service === s.code; }).length; return '<button type="button" class="task" data-open="' + s.code + '"><span class="calm-cir">' + K.I[ICON[s.code] || 'doc'] + '</span><span><h4>' + esc(s.name) + '</h4></span>' + (n ? K.word(n === 1 ? 'إشعار جديد' : n + ' إشعارات', 'wait') : '<span></span>') + '</button>'; }).join('') + '</section>' : K.empty('لا توجد خدمة تعمل بعد', 'ابدأ من «الإعداد»: شغّل الخدمة، ثم اختر من يعمل فيها.')) +
      (b.setup ? '<section class="calm-card"><button type="button" class="task" style="border:0" data-open="setup"><span class="calm-cir">' + K.I.set + '</span><span><h4>الإعداد</h4><small>الخدمات، ومن يفعل ماذا، والمواعيد والأسماء</small></span><span></span></button></section>' : '') + '</div>';
    if (/^#[0-9a-f]{6}$/i.test(b.color || '')) host.firstChild.style.setProperty('--calm-blue', b.color);
    host.firstChild.onclick = function (e) {
      var t = e.target.closest('[data-open]'), a = e.target.closest('[data-a]'); if (a) return o.close(); if (!t) return;
      if (t.dataset.open === 'setup') return H.start(host, { code: 'setup', branch: b.id, name: b.name, title: 'الإعداد', close: o.close, back: function () { K.rpc('hospital_home').then(function (l) { var x = l.find(function (y) { return y.id === b.id; }); home(host, x || b, o); }, function () { home(host, b, o); }); } });
      open(host, b, t.dataset.open, o);
    };
  }

  /* ---------- the setup screen: super admin only ---------- */
  H.service('setup', function () {
    var V = { services: 'الخدمات', people: 'من يفعل ماذا', settings: 'المواعيد', names: 'الأسماء' };
    function name(b, c) { return (b.services.find(function (s) { return s.code === c; }) || {}).name || ''; }
    function on(b) { return b.services.filter(function (s) { return s.on; }).map(function (s) { return s.code; }); }
    function show(k) { var v = k.value; return v == null ? 'لم يُحدد' : k.kind === 'bool' ? (v ? 'مفعَّل' : 'متوقف') : Array.isArray(v) ? v.join(' · ') : v + (k.unit ? ' ' + k.unit : ''); }
    return {
      rpc: 'hospital_admin', noDay: true, home: 'services',
      how: function () { return '<p>الخدمة المتوقفة لا تظهر لأحد.</p><p>بعد تشغيلها يراها السوبر أدمن فقط، حتى تختار من يعمل فيها من «من يفعل ماذا».</p><p>كل اختيار يُسجَّل باسم من أجراه ووقته.</p>'; },
      view: function (b) {
        var S = K.S, h = K.top('الإعداد') + K.tabs(V, S.view), act = on(b);
        if (S.view === 'services') return h + '<section class="calm-card"><div class="calm-lh"><h3>الخدمات</h3>' + K.btn('how', 'شرح', 'quiet') + '</div>' + b.services.map(function (s) { return K.check(s.name, '', 'service', s.code, [['on', 'تعمل', 'ok'], ['off', 'متوقفة', '']], s.on ? 'on' : 'off'); }).join('') + '</section>' +
          '<section class="calm-card"><div class="calm-lh"><h3>سجل التعديلات</h3></div>' + (b.log.length ? b.log.slice(0, S.all.log ? 60 : 5).map(function (l) { return K.row({ t: l.text, p: K.when(l.at) + ' · ' + l.by }); }).join('') + (b.log.length > 5 && !S.all.log ? '<div class="rw">' + K.btn('all', 'عرض الكل', 'quiet', 'log') + '</div>' : '') : '<div class="calm-empty">لا توجد تعديلات.</div>') + '</section>';
        if (S.view === 'people') { var l = b.duties_all.filter(function (x) { return x.services.some(function (s) { return act.indexOf(s) >= 0; }); }); return h + (l.length ? '<section class="calm-card"><div class="calm-lh"><h3>المهام</h3>' + K.btn('how', 'شرح', 'quiet') + '</div>' + l.map(function (x) {
          return '<div class="rw"><div><h4>' + esc(x.name) + '</h4><p>' + esc(x.services.filter(function (s) { return act.indexOf(s) >= 0; }).map(function (s) { return name(b, s); }).join(' · ')) + '</p></div><div class="st">' + (x.people.length ? '' : K.word('لم يُحدد', 'wait')) + '</div><div class="kv" style="display:block"><div class="chips">' + x.people.map(function (p) { return '<span>' + esc(p.name) + K.icon('drop', 'x', 'حذف ' + esc(p.name)).replace('data-a', 'data-id="' + p.id + '" data-a') + '</span>'; }).join('') + '</div></div><div class="ac">' + K.go('f:person', 'إضافة شخص', x.code) + '</div></div>'; }).join('') + '</section>' : K.empty('لا توجد خدمة تعمل', 'شغّل الخدمة أولًا من «الخدمات».')); }
        if (S.view === 'settings') { var ks = b.keys.filter(function (k) { return act.indexOf(k.service) >= 0; }); return h + (ks.length ? K.list('keys', 'المواعيد والحدود', ks.map(function (k) { return { t: k.label, p: name(b, k.service) + (k.note ? ' · ' + k.note : ''), w: k.value == null ? ['لم يُحدد', 'wait'] : null, k: [['القيمة', show(k), 1]], g: K.go('f:key', 'تعديل', k.key) }; })) : K.empty('لا توجد خدمة تعمل', 'شغّل الخدمة أولًا من «الخدمات».')); }
        return h + '<div class="g">' + Object.keys(KIND).map(function (c) { var l = b.places_all.filter(function (p) { return p.kind === c; }); return K.list('n-' + c, KIND[c][0], l.map(function (p) { return { t: p.name, w: p.active ? null : ['متوقف', ''], g: K.go('f:place', 'تعديل', p.id) }; }), KIND[c][1], K.btn('f:place', 'إضافة', 'quiet', 'new-' + c)); }).join('') + '</div>';
      },
      check: function (n, id, v) { K.act('service', { service: id, on: v === 'on' }, 'تم الحفظ'); },
      acts: { drop: function (id) { var S = K.S, p; S.b.duties_all.forEach(function (x) { x.people.forEach(function (y) { if (y.id === +id) p = [x.name, y.name]; }); }); K.open('unassign', id + '|' + p.join('|')); } },
      forms: {
        person: { open: function (c) { return { duty: c, admin_id: '' }; }, html: function (F) { var x = K.S.b.duties_all.find(function (y) { return y.code === F.duty; }); K.show('إضافة شخص', K.form(K.auto('المهمة', x.name), K.drop('الشخص', 'admin_id', K.S.b.people.filter(function (p) { return !x.people.some(function (y) { return y.name === p.name; }); }).map(function (p) { return [p.id, p.name]; }))), { ok: 'إضافة', foot: 'تظهر حسابات هذا الفرع فقط.' }); }, save: function (F) { return F.admin_id ? ['assign', { duty: F.duty, admin_id: F.admin_id }, 'تمت الإضافة'] : 'اختر الشخص'; } },
        unassign: { open: function (id) { var p = id.split('|'); return { id: p[0], duty: p[1], who: p[2] }; }, html: function (F) { K.show('حذف من المهمة', K.kv([['المهمة', F.duty], ['الشخص', F.who]]), { ok: 'حذف' }); }, save: function (F) { return ['unassign', { id: F.id }, 'تم الحذف']; } },
        key: {
          open: function (c) { var k = K.S.b.keys.find(function (x) { return x.key === c; }), v = k.value; return { k: k, v: v == null ? '' : k.kind === 'bool' ? String(v) : k.kind === 'lines' ? v.join('\n') : k.kind === 'times' ? v.join('، ') : String(v) }; },
          html: function (F) { var k = F.k; K.show(esc(k.label), K.form(k.kind === 'bool' ? K.choice('الحالة', 'v', { 'true': 'مفعَّل', 'false': 'متوقف' }, { 'true': 'ok' }) : k.kind === 'lines' ? K.area('كل سطر خطوة', 'v') : k.kind === 'times' ? K.input('المواعيد، بينها فاصلة', 'v', { x: 'placeholder="08:00، 20:00" autocomplete="off"' }) : K.number('القيمة', 'v', { u: esc(k.unit) })), { ok: 'حفظ', foot: k.note || (k.required ? '' : 'يمكن تركها فارغة: تظهر «لم يُحدد».') }); },
          save: function (F) { var v = String(F.v).trim(), k = F.k; return ['setting', { key: k.key, value: v === '' ? null : k.kind === 'bool' ? v === 'true' : k.kind === 'int' ? v : v.split(k.kind === 'lines' ? /\n/ : /[،,\s]+/).filter(function (x) { return x.trim(); }) }, 'تم الحفظ']; }
        },
        place: {
          open: function (id) { if (/^new-/.test(id)) return { kind: id.slice(4), name: '', active: 'yes' }; var p = K.S.b.places_all.find(function (x) { return x.id === +id; }); return { id: p.id, kind: p.kind, name: p.name, active: p.active ? 'yes' : 'no' }; },
          html: function (F) { K.show(F.id ? 'تعديل الاسم' : KIND[F.kind][0] + ': إضافة', K.form(K.input('الاسم', 'name', { x: 'maxlength="60"' }), F.id ? K.choice('الحالة', 'active', { yes: 'يعمل', no: 'متوقف' }, { yes: 'ok' }) : ''), { ok: 'حفظ' }); },
          save: function (F) { return !F.name.trim() ? 'اكتب الاسم' : F.id ? ['place_edit', { id: F.id, name: F.name, active: F.active === 'yes' }, 'تم الحفظ'] : ['place_add', { kind: F.kind, name: F.name }, 'تمت الإضافة']; }
        }
      }
    };
  });

  /* host · list: hospital_home's answer for the picked branch · o.close */
  w.SSMPDHospitalShell = { open: open, render: function (host, b, o) { var l = b.services.filter(function (s) { return SRC[s.code]; }); if (l.length === 1 && !b.setup) return open(host, b, l[0].code, o); home(host, b, o); } };
})(window, document);

/* The sale prices of hotel services in a hospital (91p, pictures approved 2026-12-29): one approved list, and a new version that a second person approves with a reason.
   Frame: hospital-ops-kit.js. Every rule is on the server (20261230220000_hospital_kitchen.sql). A price that was approved is never changed: a new version is. */
(function (w) {
  'use strict';
  var KIND = { drink: 'مشروبات', food: 'مأكولات', meal: 'وجبات' }, DIET = { normal: 'عادي', diabetic: 'سكري', low_salt: 'قليل ملح', liquids: 'سوائل', vegetarian: 'نباتي' };
  function pairs(o) { return Object.keys(o).map(function (k) { return [k, o[k]]; }); }
  function day(K, v) { return v ? K.date(K.ms(v + 'T12:00:00Z')) : '—'; }
  function suits(i) { return i.diets.length ? i.diets.map(function (d) { return DIET[d]; }).join(' · ') : 'غير مصنف'; }
  function item(K, id) { return K.S.b.items.find(function (i) { return i.id === +id; }); }

  function current(K) {
    var b = K.S.b, c = b.current, l = b.items.filter(function (i) { return i.in_current; });
    return (c ? K.hero({ l: 'أصناف معتمدة', n: l.length, how: 'how', p: K.esc('إصدار ' + c.version + ' · سارٍ من ' + day(K, c.from) + (c.to ? ' إلى ' + day(K, c.to) : '')) }) + K.list('الأسعار', l.length, l.map(function (i) { return { t: i.name, p: KIND[i.kind] + ' · ' + suits(i), w: i.included ? ['ضمن الخدمة', 'ink'] : ['معتمد', 'ok'], k: [['سعر البيع', i.included ? '—' : K.money(i.price)], ['الوحدة', i.unit], ['المخزن', b.store_name || 'لم يُحدد']] }; }))
      : '<section class="calm-card calm-empty">' + K.cir('doc') + '<b>لا توجد أسعار معتمدة بعد</b>' + (K.can('edit') ? 'ابدأ إصدارًا جديدًا وأضف الأصناف.' : 'تعدّها الحسابات.') + '</section>') + (K.can('edit') && !b.next ? K.foot('draft', 'إصدار جديد من القائمة', 'السعر المعتمد لا يُعدَّل. يُنشأ إصدار جديد ويعتمده شخص آخر.') : '');
  }
  function changes(K, i) { return !i.in_next ? ['محذوف من الإصدار', 'no'] : !i.in_current ? ['صنف جديد', 'ink'] : +i.new_price > +i.price ? ['سعر أعلى', 'wait'] : +i.new_price < +i.price ? ['سعر أقل', 'ok'] : ['دون تغيير', '']; }
  function next(K) {
    var b = K.S.b, x = b.next, no = b.last_no; if (!x) return (no ? K.note('no', 'doc', 'إصدار ' + no.version, 'مرفوض', no.note) : '') + '<section class="calm-card calm-empty">' + K.cir('doc') + '<b>لا يوجد إصدار مفتوح</b>' + (K.can('edit') ? '' : 'تعدّه الحسابات.') + '</section>' + (K.can('edit') ? K.foot('draft', no ? 'تصحيح الإصدار المرفوض' : 'إصدار جديد من القائمة') : '');
    var draft = x.state === 'draft', step = x.approval && x.approval.steps[0], can = step && step.can, l = b.items.filter(function (i) { return i.in_next || i.in_current; });
    return K.note(draft ? '' : 'wait', 'doc', 'إصدار ' + x.version, draft ? 'مسودة' : 'قيد المراجعة', (draft ? 'يعدّه ' : 'أعدّه ') + x.made_by + (x.from ? ' · يسري من ' + day(K, x.from) : ''), draft && K.can('edit') ? K.go('send', 'إرسال للمراجعة') + K.btn('drop', 'حذف المسودة') : can ? K.go('decide', 'مراجعة واعتماد') : '') +
      K.list('التغييرات', l.length, l.map(function (i) { return { t: i.name, p: KIND[i.kind] + ' · ' + suits(i), w: changes(K, i), k: [['الحالي', i.in_current ? K.money(i.price) : '—'], ['الجديد', i.in_next ? K.money(i.new_price) : '—'], ['التكلفة', i.cost == null ? 'غير معروفة' : K.money(i.cost)]], g: draft && K.can('edit') && i.in_next ? K.go('item', 'تعديل', i.id) : '', q: draft && K.can('edit') && i.in_next ? K.btn('remove', 'حذف', 'quiet', i.id) : '' }; }), '', 'أضف الصنف الأول.') +
      (draft && K.can('edit') ? K.foot('item', 'إضافة صنف') : !draft && !can ? '<p class="calm-u">' + (x.mine ? 'لا يراجع القائمة من أعدّها.' : 'بانتظار معتمد الأسعار.') + '</p>' : '');
  }
  var W = {
    item: function (K, F) {
      var b = K.S.b, st = b.stock_items.find(function (s) { return s.id === F.stock_item; });
      return { t: F.id ? 'تعديل صنف' : 'إضافة صنف', b: K.form(K.input('اسم الصنف', 'name'), K.choice('النوع', 'kind', pairs(KIND)), K.input('الوحدة', 'unit', { h: 1, x: 'maxlength="30"', list: b.items.map(function (i) { return i.unit; }).filter(function (v, i, a) { return a.indexOf(v) === i; }) }), K.input('سعر البيع', 'price', { h: 1, num: 1, u: 'ج.م' }), b.stock_items.length ? K.drop('نفس الصنف في مخزن الفندقة (اختياري)', 'stock_item', b.stock_items.map(function (s) { return [s.id, s.name]; })) : '', K.auto('التكلفة من المخزن', st ? K.money(st.cost) : 'غير معروفة')) +
        '<fieldset class="fl"><legend>يناسب الأنظمة الغذائية</legend><div class="ch">' + pairs(DIET).map(function (d) { return '<button type="button" data-a="diet" data-id="' + d[0] + '" aria-pressed="' + (F.diets.indexOf(d[0]) >= 0) + '">' + d[1] + '</button>'; }).join('') + '</div></fieldset>' + K.choice('الحساب', 'included', [['false', 'على المريض أو يُسدد الآن'], ['true', 'ضمن الخدمة']]), ok: F.id ? 'حفظ الصنف' : 'إضافة إلى المسودة', a: 'item-save', p: 'يُستخدم التصنيف الغذائي لمقارنة الطلب بنظام المريض. الصنف غير المصنف ينتظر الطبيب دائمًا.' };
    },
    send: function (K) { return { t: 'إرسال للمراجعة', b: K.form(K.auto('الإصدار', String(K.S.b.next.version)), K.input('يسري من', 'from', { x: 'type="date"' })), ok: 'إرسال', a: 'send-save', p: 'بعد الإرسال لا يتغير السعر. يعتمده شخص آخر.' }; },
    decide: function (K, F) { var b = K.S.b, l = b.items.filter(function (i) { return i.in_next; }); return { t: 'مراجعة الإصدار ' + b.next.version, b: K.kv([['الأصناف', String(l.length)], ['تغيّر السعر', String(l.filter(function (i) { return i.in_current && +i.price !== +i.new_price; }).length)], ['أصناف جديدة', String(l.filter(function (i) { return !i.in_current; }).length)]]) + K.form(K.auto('أعدّه', b.next.made_by), K.auto('المراجع', b.me.name), K.choice('القرار', 'ok', [['yes', 'اعتماد'], ['no', 'رفض']], { yes: 'ok', no: 'no' }), K.area('سبب القرار', 'note')), ok: 'تأكيد القرار', a: 'decide-save', p: 'لا يراجع القائمة من أعدّها.' }; },
    drop: function (K) { return { t: 'حذف المسودة', b: '<p>تُحذف مسودة الإصدار ' + K.S.b.next.version + '. القائمة المعتمدة لا تتغير.</p>', ok: 'حذف المسودة', a: 'drop-save' }; },
    store: function (K) { return { t: 'مخزن الفندقة', b: K.form(K.drop('المخزن', 'store', K.S.b.stores.map(function (s) { return [s.id, s.name]; }))), ok: 'حفظ', a: 'store-save', p: 'تُقرأ منه التكلفة فقط. لا يُصرف منه شيء من هنا.' }; }
  };
  var GO = {
    draft: function (K) { K.act('draft', {}, 'تم فتح إصدار جديد', function () { K.show('next'); }); },
    item: function (K, id) { var i = id && item(K, id); K.win(i ? { id: i.id, name: i.name, kind: i.kind, unit: i.unit, price: i.new_price, diets: i.diets.slice(), included: String(i.included), stock_item: i.stock_item || '' } : { name: '', kind: '', unit: '', price: '', diets: [], included: 'false', stock_item: '' }, W.item); },
    diet: function (K, id, F) { var n = F.diets.indexOf(id); if (n >= 0) F.diets.splice(n, 1); else F.diets.push(id); K.draw(); },
    'item-save': function (K, id, F) { if (String(F.name).trim().length < 2) return K.fail('اكتب اسم الصنف'); if (!F.kind) return K.fail('اختر النوع'); if (!String(F.unit).trim()) return K.fail('اكتب الوحدة'); var v = K.val(F.price); if (isNaN(v)) return K.fail('اكتب سعر البيع'); K.act('item', { id: F.id, name: F.name, kind: F.kind, unit: F.unit, price: String(v), diets: F.diets, included: F.included, stock_item: F.stock_item }, 'تم الحفظ'); },
    remove: function (K, id) { K.act('item_remove', { id: id }, 'حُذف الصنف من المسودة'); }, send: function (K) { K.win({ from: K.day(K.now()) }, W.send); }, 'send-save': function (K, id, F) { if (!F.from) return K.fail('اكتب تاريخ السريان'); K.act('send', { from: F.from }, 'تم الإرسال للمراجعة'); },
    drop: function (K) { K.win({}, W.drop); }, 'drop-save': function (K) { K.act('drop', {}, 'حُذفت المسودة'); },
    decide: function (K) { K.win({}, W.decide); }, 'decide-save': function (K, id, F) { if (!F.ok) return K.fail('اختر القرار'); if (String(F.note || '').trim().length < 3) return K.fail('اكتب سبب القرار'); K.act('decide', { ok: F.ok === 'yes', note: F.note }, 'تم حفظ القرار'); },
    store: function (K) { K.win({ store: K.S.b.store || '' }, W.store); }, 'store-save': function (K, id, F) { if (!F.store) return K.fail('اختر المخزن'); K.act('store', { store: F.store }, 'تم حفظ المخزن'); },
    how: function (K) { K.info('شرح', ['هذه الأسعار هي التي تظهر في طلبات المطبخ. لا يُكتب سعر في الطلب نفسه.', 'السعر المعتمد لا يُعدَّل. يُنشأ إصدار جديد، ويُرسل للمراجعة، ويعتمده شخص آخر بسبب مكتوب.', 'الإصدار الجديد يبدأ من تاريخ سريانه، والحالي يعمل حتى ذلك اليوم.', '«ضمن الخدمة»: الصنف يُسجَّل على المريض دون مبلغ.']); }
  };
  w.SSMPDHospOps.prices = { render: function (host, o) { return w.SSMPDHospKit.screen(host, o, { service: 'prices', title: 'أسعار خدمات الفندقة', tabs: [['current', 'القائمة المعتمدة'], ['next', 'قيد المراجعة']], view: { current: current, next: next }, go: GO, more: [['store', 'مخزن الفندقة', 'edit']] }); } };
})(window);

/* «تشغيل اليوم» reviewer inbox (owner 2026-11-22 «طبق يلا», mockup docs/ui-references/mockups/today-reviewer-inbox.*).
   For super_admin / general_manager / financial_manager / accountant only, at the top of «تشغيل اليوم»:
     * «الخزينة الرئيسية» — balance, custodian, last count, «جرد الخزينة الرئيسية» (the existing SSMPDMainCount flow);
     * «ورديات مستنية استلام (N)» — closed shifts waiting for review (+ open ones, read-only) and cash handovers to the main treasury;
     * «طلبات مستنية موافقة (N)» — every pending approval the person may decide, with «اعتماد» / «رفض» / «تفاصيل».
   Data: public.clinic_review_inbox() (read-only, 20261122250000; each section follows its source's own permission). Decisions call the
   EXISTING review RPCs only (no new write path; maker ≠ checker is enforced by each RPC; own items show without «اعتماد»).
   A decided item disappears at once and the inbox refetches; it also refreshes every 60 seconds and when the page comes back. Empty
   sections are hidden; when nothing waits: «مفيش حاجة مستنياك ✓». The count shows as a badge on the «الاستقبال والخدمات» tab.
   Mount point: [data-review-inbox-host] inside the «تشغيل اليوم» root when present, else right after its top bar. */
(function (w, d) {
  'use strict';
  if (w.__SWNWTodayReviewInbox) return; w.__SWNWTodayReviewInbox = true;
  var ROLES = ['super_admin', 'general_manager', 'financial_manager', 'accountant'];
  var LOCALE = 'ar-EG-u-nu-latn', POLL = 60000;
  var state = { data: null, loading: false, again: false, at: 0, hidden: {}, open: {} }, timer = null, observer = null;

  var RX_KIND = { method_fix: 'تصحيح طريقة الدفع', receipt_amount_fix: 'تصحيح مبلغ إيصال', service_void: 'إلغاء خدمة', credit_note: 'إشعار دائن', package_cancel: 'إيقاف باكج',
    refund: 'استرداد', doctor_payout: 'صرف أتعاب طبيب', supplier_payout: 'سداد مورد', expense: 'مصروف', fund: 'تغذية خزينة', waste: 'هالك',
    transfer_loss: 'فقد تحويل', claim_correction: 'تصحيح مطالبة', claim_submit: 'إعادة تقديم مطالبة', claim_contractual: 'تخفيض تعاقدي',
    claim_loss: 'خسارة ائتمان', claim_payment: 'تحصيل من جهة', visit_edit: 'تعديل زيارة', service_swap: 'تبديل خدمة بعد التنفيذ', late_add: 'خدمة اتاخدت ونُسيت' };
  var FIN_KIND = { refund: 'استرداد', expense: 'مصروف', general_expense: 'مصروف عام', fund: 'تغذية خزينة', deposit: 'إيداع', opening: 'رصيد افتتاحي', void: 'إلغاء إيصال' };
  var BIZ_KIND = { employment: 'تعيين', payroll: 'مرتبات', salary_payment: 'صرف مرتبات', advance: 'سلفة', asset: 'أصل', depreciation: 'إهلاك',
    tax: 'ضريبة', tax_payment: 'سداد ضريبة', statutory_payment: 'سداد تأمينات' };
  var SUP_KIND = { supplier_payment: 'سداد مورد', supplier_refund: 'استرداد من مورد', supplier_return: 'مرتجع لمورد', patient_return: 'مرتجع من مريض', supplier_opening: 'رصيد افتتاحي لمورد' };  // supplier_opening: owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد)

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return window.SSMPDMoney.format(v, { locale: LOCALE }); }
  function hm(v) { if (!v) return ''; var t = new Date(v); if (isNaN(t)) return ''; return t.toLocaleTimeString(LOCALE, { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'Africa/Cairo' }); }
  function when(v) {
    if (!v) return ''; var t = new Date(v); if (isNaN(t)) return '';
    var day = function (x) { return x.toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); };
    return day(t) === day(new Date()) ? hm(v) : t.toLocaleDateString(LOCALE, { day: 'numeric', month: 'short', timeZone: 'Africa/Cairo' }) + ' ' + hm(v);
  }
  function uuid() { if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID(); return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) { var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16); }); }
  function toast(m, bad) { if (w.SSMPDToast) { if (bad && w.SSMPDToast.error) w.SSMPDToast.error(m); else if (w.SSMPDToast.show) w.SSMPDToast.show(m, bad ? 'error' : 'success'); } }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c) return Promise.reject(new Error('مفيش اتصال'));
    return Promise.resolve(c.rpc(name, args || {})).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حصل خطأ'); e.hint = r.error.hint; throw e; } return r ? r.data : null; });
  }
  /* «اقفل الموافقات على المالي» (owner 2026-11-29, mig 20261129240000): reception money requests are decided only by the finance reviewer */
  var MONEY_KINDS = ['refund', 'service_void', 'method_fix', 'credit_note', 'package_cancel', 'receipt_amount_fix', 'doctor_payout', 'supplier_payout', 'expense', 'fund',
    'claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment', 'visit_edit'];
  function financeReviewer() { var r = roles(); return ['super_admin', 'general_manager', 'financial_manager'].some(function (x) { return r.indexOf(x) >= 0; }); }
  function roles() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) return []; return w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; }
  /* owner 2026-12-20 «أمناء المخازن كمان يوصلهم الأورنج وموظفي شؤون العاملين والمديرين المباشرين» (mig 20261220040000): those staff have no
     finance role, so the server says it — one read per sign-in; «narrow» = only the inventory / HR rows their own RPCs let them decide */
  var narrow = { who: null, on: false };
  function adminId() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a && a.id || null; }
  function byRole() { var r = roles(); return ROLES.some(function (x) { return r.indexOf(x) !== -1; }); }
  function eligible() { return byRole() || (narrow.on && narrow.who === adminId()); }
  function root() { var r = d.querySelector('[data-journey-root]'); if (!r || r.dataset.journeyMode === 'trial') return null; return r; }

  /* ---------- item model ---------- */
  function key(it) { return (it.source || it.group) + ':' + it.id; }
  function title(it) {
    switch (it.source) {
      case 'rx_request': return (it.visit_void ? 'الزيارة اتسجلت غلط' : (RX_KIND[it.kind] || it.kind)) + (it.ops_pending ? ' — مستني اعتماد التشغيل' : '');
      case 'rx_discount': return 'خصم ' + money(it.percent) + '%';
      case 'rx_cross_payment': return 'دفعة لأكتر من مريض';
      /* «اعتماد صرف» (owner 2026-12-14, mig 20261214230000): a shift expense above the threshold waits here before any money moves */
      case 'fin_request': return it.spend_approval ? 'اعتماد صرف — ' + (it.spend_source === 'float_spend' ? 'من عهدة الدرج' : 'مصروف وردية') + (it.item ? ': ' + it.item : '') : (FIN_KIND[it.kind] || it.kind);
      case 'doctor_payout': return 'مستحقات دكتور';
      case 'desk_payout': return 'صرف من الديسك';
      case 'business': return BIZ_KIND[it.kind] || it.kind;
      case 'booking_advance': return 'مقدم حجز';
      case 'supplier': return SUP_KIND[it.kind] || it.kind;
      case 'instapay_deposit': return (it.method === 'bank_cash' ? 'إيداع نقدي في البنك — ' : 'توريد بانستاباي — ') + (it.account_kind === 'owner' ? 'حساب مالك: ' + (it.owner || it.account) : (it.account || '')) + (it.reference ? ' · ' + it.reference : '');
      case 'source_fix': return 'تصحيح مصدر الحجز: ' + (it.from_label || 'غير معروف') + ' ← ' + (it.to_label || it.to || '');
      case 'supplies_mode': return '«شاملة الأدوية والمستلزمات»: ' + (it.service || '');
      /* reception requests added to the orange card (owner 2026-12-09, mig 20261209300000) */
      case 'legacy_package': return 'باكج مدفوع قبل السيستم';
      case 'family_legacy': return 'زيارات كارت العيلة القديمة: ' + it.visits + (it.old_visits != null ? ' (بدل ' + it.old_visits + ')' : '');
      case 'patient_note': return it.new_note == null ? 'مسح ملاحظة المريض' : 'تعديل ملاحظة المريض';
      case 'follow_up_ext': return 'مدّ صلاحية المتابعة ' + it.days + (it.days === 1 ? ' يوم' : ' أيام');
      case 'pharmacy': return 'شراء من برا (صيدلية)' + (it.money_pending ? ' — اعتماد صرف من الدرج' : '');
      case 'error_report': return 'بلاغ غلطة من الاستقبال: ' + (REPORT_KIND[it.kind] || 'تاني');
      case 'drawer': return (DRAWER_KIND[it.kind] || 'صرف من الدرج') + (it.kind !== 'supplier' ? ' — موافقة ' + (it.step === 2 ? 'تانية' : 'أولى') : '');
      /* requests that waited in no inbox (finance audit 2026-12-18 item 10, mig 20261218280000) */
      case 'month_end_settlement': return (it.direction === 'receivable' ? 'تحصيل من ' : 'سداد لـ') + (it.party || 'منصة') + ' — حسابات آخر الشهر';
      case 'cash_voucher': return it.kind === 'receive' ? 'سند قبض' : 'سند صرف';
      case 'cash_case_settle': return 'تسوية فرق خزينة — ' + (CASE_SETTLE[it.kind] || 'تسوية');
      case 'cash_case': return 'فرق خزينة — ' + (it.by || '');
      case 'platform_repair': return 'رجوع فلوس المنصات';
      case 'stock_opening': return 'رصيد افتتاحي للمخزون';
      case 'asset_classification': return (it.kind === 'asset' ? 'أصل ثابت' : 'مصروف') + ' — ' + (it.name || '') + ' (' + (ASSET_FUND[it.funding] || it.funding || '') + ')';
      case 'late_handover': return 'تسليم مستني استلام' + (it.hours ? ' من ' + Math.floor(it.hours) + ' ساعة' : '');
      default: return it.kind || 'طلب';
    }
  }
  function tone(it) { return ({ rx_request: 'v', rx_discount: 's', rx_cross_payment: 'p', doctor_payout: 'd', desk_payout: 'd', business: 'p', booking_advance: 'p', supplier: 's', source_fix: 's', supplies_mode: 's', legacy_package: 'p', family_legacy: 's', patient_note: 'v', follow_up_ext: 's', pharmacy: 'p', drawer: 'd', error_report: 'v', month_end_settlement: 'p', cash_voucher: 'd', cash_case_settle: 's', asset_classification: 'p' })[it.source] || ''; }
  function subject(it) {
    var parts = [];
    if (it.visit_no != null) parts.push('زيارة ' + it.visit_no);
    if (it.source === 'rx_cross_payment' && it.patients && it.patients.length) parts.push(it.patients.join(' + '));
    else if (it.patient) parts.push(it.patient);
    if (it.doctor) parts.push(it.doctor);
    if (it.supplier) parts.push(it.supplier);
    else if (it.source === 'drawer' && it.subject) parts.push(it.subject);
    if (it.service) parts.push(it.service);
    if (it.spend_approval && it.register) parts.push(it.register + (it.cashier ? ' — ' + it.cashier : ''));
    if (STUCK[it.source]) {
      if (it.source === 'month_end_settlement') parts.push((it.month ? String(it.month).slice(0, 7) + ' · ' : '') + (METHOD[it.method] || it.method || '') + (it.reference ? ' · ' + it.reference : ''));
      if (it.source === 'cash_voucher') parts.push((it.voucher_no != null ? 'رقم ' + it.voucher_no + ' · ' : '') + (it.recipient || '') + (it.reference ? ' · ' + it.reference : ''));
      if (it.register) parts.push(it.register);
    }
    if (it.source === 'asset_classification') parts.push((it.funding === 'gift' ? (it.donor || '') + (it.gift_ref ? ' · ' + it.gift_ref : '') : it.supplier_ref ? 'فاتورة ' + it.supplier_ref : '') + (it.invoice ? 'فاتورة ' + it.invoice : '') + (it.item ? ' · ' + it.item : ''));
    if (it.source === 'late_handover') parts.push((it.from || '') + ' ← ' + (it.to || '') + (it.register ? ' · ' + it.register : '') + (it.to_shift_open === false ? ' · وردية المستلم اتقفلت' : ''));
    return parts.join(' · ') || title(it);
  }
  var EFFECT = {
    rx_request: 'الطلب بيتنفذ بقيود عكسية (مفيش حاجة بتتمسح)، وبيتسجل مين اعتمده والسبب.',
    service_void: 'الخدمة تتلغي، والمدفوع يرجع رصيد للمريض (جلسة الباكج ترجع هي وقيمتها للباكج)، وأتعاب الدكتور تتعكس — كله بقيود عكسية.',
    rx_discount: 'الخصم يتطبق على الخدمة قبل التحصيل.',
    rx_cross_payment: 'شخص واحد دفع عن زيارات أكتر من مريض بتحويل/إيصال واحد. المراجعة دي للاطلاع بس — مفيش فلوس بتتحرك.',
    fin_request: 'الطلب يترحّل في الحسابات بعد موافقتك.',
    doctor_payout: 'المبلغ يتصرف للدكتور ويتخصم من رصيده.',
    desk_payout: 'الاستقبال يصرف المبلغ للدكتور من كاش الوردية — ولو الكاش مش كفاية من عهدة الدرج.',
    business: 'الطلب يتسجل ويترحّل في الحسابات.',
    booking_advance: 'المقدم يتأكد إنه وصل ويتسجل للمريض.',
    supplier: 'الحركة تترحّل في حساب المورد.',
    /* «شاملة / غير شاملة» (owner 2026-12-06, mig 20261206650000) */
    supplies_mode: 'الخدمة دي للزيارة دي بس تتحاسب «شاملة»: الأدوية والمستلزمات بتتصرف بالتكلفة والمريض بيدفع الخدمة بس، والفاتورة تكتب «شاملة الأدوية والمستلزمات» بأسماء الأصناف. لو الخدمة اتنفذت قبل الموافقة، الاعتماد مش هيمشي (اتحاسبت غير شاملة).',
    /* «تصحيح المصدر» (owner 2026-12-02, mig 20261202210000) */
    source_fix: 'مصدر الحجز هو اللي بيتغيّر، والزيارة تدخل في حساب المنصة آخر الشهر. الفاتورة والتحصيل زي ما هم. لو الخدمة اتنفذت، أتعاب الدكتور بتتحسب تاني على المصدر الجديد بقيد تصحيح (20261206560000). بيتسجل مين طلب ومين اعتمد وامتى ومن إيه لإيه.',
    source_fix_void: 'على نفس الزيارة طلب إلغاء مفتوح — لو سببه إن المريض جه من منصة، اعتمد التصحيح هنا وارفض طلب الإلغاء.',
    receipt_amount_fix: 'مبلغ الإيصال يتصحح للمبلغ اللي اتدفع فعلاً (نفس رقم الإيصال): الفرق يتشال من الدرج ويرجع مطلوب على المريض، أو لو المريض دفع أكتر يتزود للدرج ويتحسب الأول من الباقي على الزيارة، واللي يفضل يبقى رصيد للمريض. بيظهر في التقارير «تصحيح مبلغ إيصال» مش استرداد.',
    credit_note_refund: 'سعر الخدمة يقل بالفرق، والفلوس اللي الموظف رجّعها كاش للمريض تتسجل استرداد من درجه في نفس القرار.',
    shift: 'الوردية تتقفل كمراجَعة، وأي فرق بيتسجل بسبب — من غير خصم تلقائي.',
    handover: 'المبلغ يتنقل من خزنة الوردية للخزينة الرئيسية (لازم تكون فاتح الخزينة الرئيسية باسمك).',
    /* «توريد بانستاباي» (20261205470000) */
    instapay_deposit: 'اتأكد إن المبلغ نزل فعلاً في كشف الحساب ده الأول. «اتأكد» = بيتقيّد في حساب الشركة (أو جاري الشريك لو حساب مالك). «ما وصلش» = المبلغ يفضل عهدة على الموظف لحد ما يتحل.'
  };
  /* finance audit 2026-12-18 item 10 (mig 20261218280000): pending month-end settlements, cash vouchers and cash-case settlements */
  var STUCK = { month_end_settlement: 1, cash_voucher: 1, cash_case_settle: 1, platform_repair: 1 };
  var METHOD = { cash: 'كاش من الخزينة', bank: 'تحويل بنكي', wallet: 'محفظة' };
  var CASE_SETTLE = { surplus_income: 'الزيادة إيراد', shortage_expense: 'العجز مصروف', shortage_employee: 'العجز على الموظف' };
  EFFECT.month_end_settlement = 'السداد / التحصيل يتقيّد في حساب المنصة أو الشريك لشهره. لو كاش: المبلغ يطلع من (أو يدخل) الخزينة اللي اتعمل عليها الطلب، ولازم ورديتها تكون لسه مفتوحة. اللي عمل الطلب ما يعتمدهوش.';
  EFFECT.cash_voucher = 'السند يترحّل: سند الصرف بيطلّع المبلغ (بعد الاستقطاع لو فيه) من الخزينة الرئيسية على الحساب المختار، وسند القبض بيدخّله. لازم وردية الخزينة تكون لسه مفتوحة. اللي عمل السند ما يراجعهوش.';
  /* «تنبيه الأصول» (owner 2026-12-19, mig 20261219350000): a pending «مصروف أو أصل ثابت» request, decided by the existing 'review' */
  var ASSET_FUND = { store: 'من المخزن', supplier: 'على حساب المورد', cash: 'كاش من الخزينة', bank: 'من البنك', gift: 'هدية من شركة' };
  EFFECT.asset_classification = 'عند الاعتماد يُرحَّل القيد المعروض (مدين / دائن)، وإذا كان أصلاً ثابتاً يُضاف إلى سجل الأصول ويبدأ إهلاكه الشهري. لا يعتمد صاحب الطلب طلبه، ويمكنه إلغاؤه من شاشة «تصنيفات مستنية الاعتماد» ما دام لم يُعتمد.';
  EFFECT.cash_case_settle = 'فرق الخزينة يتسوّى بقيد واحد على وردية الفرق: الزيادة إيراد «فروق زيادة الخزينة»، والعجز مصروف «عجز الخزينة» أو ذمة على الموظف لو القرار كده — من غير أي خصم من المرتب. اللي طلب التسوية وكاشير الوردية ما يراجعوهاش.';
  /* P5 «للمراجعة اليوم» (cashier-flow plan 2026-12-18 §P5, mockup screens 12–13): a cash case waiting for its decision (source 'cash_case',
     Finance 6 #1582) gets «قرّر» → the cash-case sheet (today-cash-case.js, lazy); the chips filter the requests by kind. */
  EFFECT.cash_case_settle_todo = 'الفرق ده اتقرر خلاص، وفاضل قيد التسوية اللي يرجّع رصيد الخزنة: «اطلب التسوية»، وبعدها يعتمدها شخص تاني من نفس الصندوق. القرار نفسه ما بيتغيّرش من هنا.';
  EFFECT.stock_opening = 'بعد الموافقة قيمة البضاعة اللي كانت موجودة قبل الداشبورد تتسجل في الحسابات مرة واحدة بتاريخ النهارده. الربح والخزنة وكميات المخازن مش بيتغيّروا. الرفض مش بيسجّل حاجة.';
  EFFECT.platform_repair = 'فلوس منصات اتعدّت مع الدرج: بعد الموافقة ترجع من الخزنة الرئيسية لظرف المنصات ومش بتتسجّل إيراد. يوافق اللي ماسك الخزنة الرئيسية أو صاحب المركز، ومش اللي طلب ولا كاشير الوردية ولا مسؤول عهدة المنصات.';
  EFFECT.cash_case = 'فرق خزينة لسه ما اتقررش: «قرّر» تختار فيه مصروف على المركز أو على الموظف (دَين يظهر في المرتب) أو إيراد للزيادة، وبعدها يعتمده شخص تاني من نفس الصندوق.';
  var CHIPS = [['all', 'الكل'], ['diff', 'فروق'], ['pay', 'صرف'], ['ret', 'مرتجعات'], ['vouch', 'سندات'], ['other', 'أخرى']];
  var CASE_DECISION = { correct_records: 'طلب تصحيح السجلات', further_investigation: 'استكمال التحقيق', refer_management: 'إحالة للإدارة', no_employee_charge: 'عدم تحميل الموظف' };
  var RET_KINDS = ['refund', 'credit_note', 'service_void', 'package_cancel', 'supplier_refund', 'supplier_return', 'patient_return'];
  var PAY_SOURCES = ['doctor_payout', 'desk_payout', 'drawer', 'pharmacy', 'business', 'supplier', 'month_end_settlement', 'booking_advance'];
  function chipOf(it) {
    if (it.source === 'cash_case' || it.source === 'cash_case_settle' || it.source === 'platform_repair') return 'diff';
    if (it.source === 'cash_voucher') return 'vouch';
    if (it.source === 'late_handover') return 'other';
    if ((it.source === 'rx_request' || it.source === 'supplier') && RET_KINDS.indexOf(it.kind) >= 0) return 'ret';
    if (PAY_SOURCES.indexOf(it.source) >= 0 || (it.source === 'fin_request' && it.spend_approval)) return 'pay';
    return 'other';
  }
  /* Finance 6 #1582: a handover pending > 12 h carries late + hours; peer handovers pending > 12 h come as the read-only source late_handover
     (no amount for the receiver — blind count) */
  function lateTag(it) { return it.late === true ? ' · <span class="tri-neg" data-tri-late-tag>متأخر' + (it.hours ? ' ' + Math.floor(it.hours) + ' ساعة' : '') + '</span>' : ''; }
  EFFECT.late_handover = 'تسليم كاش بين خزنتين مستني «استلمت» أكتر من 12 ساعة. المستلِم يعدّه ويستلمه من شاشته؛ هنا للمتابعة بس.';
  function chipsHtml(reqs) {
    var n = { all: 0 }; reqs.forEach(function (x) { if (x.mine) return; var c = chipOf(x); n[c] = (n[c] || 0) + 1; n.all++; });
    var cur = state.chip && n[state.chip] ? state.chip : 'all'; state.chip = cur;
    return '<div class="tri-chips" role="group" aria-label="نوع الطلب" data-tri-chips>' + CHIPS.filter(function (c) { return c[0] !== 'other' || n.other; }).map(function (c) {
      var k = n[c[0]] || 0;
      return '<button type="button" class="tri-chip' + (k ? '' : ' is-zero') + '" data-tri-chip="' + c[0] + '" aria-pressed="' + (cur === c[0]) + '"' + (k || c[0] === 'all' ? '' : ' disabled') + '>' + c[1] + ' <b>' + k + '</b></button>';
    }).join('') + '</div>';
  }
  var NO_AMOUNT = { family_legacy: 1, patient_note: 1, follow_up_ext: 1 };   /* no money in these requests: no «0» amount */
  var NO_AMOUNT_RX = { visit_edit: 1 };   /* «تعديل زيارة»: the fee move is in «قبل / بعد», not one amount */
  function noAmount(it) { return !!((it.source === 'late_handover' && it.amount == null) || NO_AMOUNT[it.source] || (it.source === 'rx_request' && NO_AMOUNT_RX[it.kind])); }
  var REPORT_KIND = { service: 'خدمة غلط', medicine: 'دوا غلط', price: 'سعر غلط', source: 'مصدر غلط', other: 'تاني' };
  var DRAWER_KIND = { advance: 'صرف سلفة من الدرج', incentive: 'صرف حافز من الدرج', supplier: 'صرف لمورد من الدرج' };
  /* reception requests added to the orange card (owner 2026-12-09, mig 20261209300000): what each decision does */
  EFFECT.legacy_package = 'الباكج يتسجل للمريض بالجلسات اللي اتدفعت قبل السيستم، والمبلغ يتسجل في الحسابات بتاريخ الاعتماد. اللي سجّله ما يقدرش يعتمده.';
  EFFECT.family_legacy = 'عدد زيارات العيلة القديمة يدخل في حساب خصم كارت العيلة. لو محتاج أكتر من اعتماد، الطلب يفضل مستني لحد ما يكمل.';
  EFFECT.patient_note = 'الملاحظة الدائمة للمريض تتغيّر (أو تتمسح) زي ما الاستقبال طلب.';
  EFFECT.follow_up_ext = 'صلاحية المتابعة المجانية تتمد بعدد الأيام ده.';
  EFFECT.pharmacy = 'الشراء اتسجل بالفعل (الفلوس والمخزن) — الاعتماد بيأكده، والرفض بيسجّل الملاحظة للمراجعة.';
  EFFECT.error_report = 'الاستقبال بلّغ عن غلطة في الزيارة. «افتح وعدّل» بيفتح شاشة «تعديل» بتاعة الحسابات: تختار نوع التعديل وتشوف الأثر قبل ما تبعته للاعتماد. ولو مفيش غلطة فعلاً: «رفض» هنا (بسبب) بيقفل البلاغ «مفيش غلطة» — زي الزرار اللي في «بلاغات الغلطات».';
  var REPORT_REJECT = 'البلاغ يتقفل «مفيش غلطة» من غير أي تعديل في الزيارة أو الفلوس، والاستقبال بيشوف «الحسابات قالت مفيش غلطة» والسبب اللي كتبته.';
  /* «تعديل الزيارة» (owner 2026-12-12, mig 20261212300000) */
  EFFECT.visit_edit = 'دكتور الخدمة بيتغيّر زي «قبل / بعد» تحت: أتعابها بتتشال من الدكتور الأول وتتحسب للدكتور الجديد من عقده بقيد تصحيح، ولو الأتعاب اتصرفت للأول بتتسجل عليه. الخدمة وسعرها والفاتورة وتحصيل المريض زي ما هم. الرفض ما بيغيّرش حاجة.';
  EFFECT.drawer = 'الكاشير يقدر يصرف المبلغ من درجه بعد الموافقة الأخيرة بس. السلفة والحافز محتاجين موافقتين: المدير العام أو السوبر أدمن، وبعدها المدير المالي.';
  EFFECT.spend_approval = 'صرف محتاج «اعتماد صرف» قبل ما يطلع: أكبر من حد اعتماد الصرف من درج كاشير، أو أي صرف من الخزينة الرئيسية أو من المدير المالي أو المحاسب. «اعتماد» = المبلغ يتخصم من الدرج / الخزينة بنفس قيد «مصروفات الوردية» وبعدها يتصرف (لو الكاش مش كفاية الاعتماد مش هيمشي). «رفض» = مفيش فلوس بتتصرف وصاحب الطلب بيشوف السبب. اللي طلب الصرف ما يعتمدهوش.';
  EFFECT.spend_float = 'صرف من عهدة الدرج أكبر من حد اعتماد الصرف. «اعتماد» = المبلغ يتخصم من العهدة بنفس قيد صرف العهدة (لو العهدة مش كفاية الاعتماد مش هيمشي). «رفض» = مفيش فلوس بتتصرف. اللي طلب الصرف ما يعتمدهوش.';
  function verbOf(it, approve) { if (it.source === 'rx_cross_payment') return approve ? 'اطّلعت' : 'عليها ملاحظة'; if (it.source === 'instapay_deposit') return approve ? 'اتأكد' : 'ما وصلش'; return approve ? 'اعتماد' : 'رفض'; }
  EFFECT.pharmacy_money = 'اعتماد صرف: الصنف اتسجّل واتصرف على المريض، بس الفلوس لسه في الدرج. «اعتماد» = المبلغ يتخصم من درج اللي اشترى بنفس قيد الشراء. «رفض» = الفلوس ما تطلعش من الدرج، والشراء يتسجّل على «صيدليات خارجية» ويتدفع من الخزنة الرئيسية بعدين (بموافقة).';
  function assetDetails(it) {
    var asset = it.kind === 'asset';
    return '<br><span data-tri-asset-details>القيد: مدين ' + esc(it.debit) + ' / دائن ' + esc(it.credit) + ' — ' + money(it.amount) +
      (asset ? ' · نوع الأصل: ' + esc(it.type || '') + ' · العمر ' + esc(it.life_years) + ' سنة' + (it.edited ? ' (معدّل — ' + esc(it.edit_reason || '') + ')' : '') + ' · الإهلاك الشهري ' + money(it.monthly) + ' × ' + esc(it.months) : ' · حساب المصروف: ' + esc(it.expense_account || '') + ' ' + esc(it.expense_name || '')) +
      (it.reason ? ' · ملاحظة: ' + esc(it.reason) : '') + '</span>';
  }
  function effect(it) { if (it.source === 'cash_case' && it.todo === 'settle') return EFFECT.cash_case_settle_todo; if (it.source === 'pharmacy' && it.money_pending) return EFFECT.pharmacy_money; if (it.source === 'fin_request' && it.spend_approval) return it.spend_source === 'float_spend' ? EFFECT.spend_float : EFFECT.spend_approval; if (it.source === 'supplies_mode') return EFFECT.supplies_mode; if (it.source === 'source_fix') return EFFECT.source_fix + (it.void_pending ? ' ' + EFFECT.source_fix_void : ''); if (it.group === 'shift') return EFFECT.shift; if (it.group === 'handover') return EFFECT.handover; if (it.source === 'rx_request' && it.kind === 'service_void') return EFFECT.service_void; if (it.source === 'rx_request' && it.kind === 'visit_edit') return EFFECT.visit_edit; if (it.source === 'rx_request' && it.kind === 'receipt_amount_fix') return EFFECT.receipt_amount_fix; if (it.source === 'rx_request' && it.kind === 'credit_note' && it.refund_now) return EFFECT.credit_note_refund; return EFFECT[it.source] || ''; }

  /* the existing RPC for each kind of decision */
  function decide(it, approve, note) {
    var tok = uuid();
    if (it.group === 'shift') {
      // Every shift (reception-opened too) is reviewed on its finance row: the live reception workspace refuses
      // clinic_reception_command 'shift_review' («استخدم النموذج الموجود في الحسابات…»), same as the accounts screen.
      return rpc('clinic_finance_review_shift', { p_shift: it.id, p_note: note });
    }
    if (it.group === 'handover') return rpc('clinic_finance_treasury_command', { p_action: 'transfer_review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
    switch (it.source) {
      case 'rx_request': return rpc('clinic_reception_command', { p_workspace: it.workspace_id, p_action: 'request_review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'rx_discount': return rpc('clinic_reception_command', { p_workspace: it.workspace_id, p_action: 'discount_review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'rx_cross_payment': return rpc('clinic_reception_command', { p_workspace: it.workspace_id, p_action: 'cross_payment_review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'fin_request': return rpc('clinic_finance_review_request', { p_id: it.id, p_approve: approve, p_note: note });
      case 'doctor_payout': return rpc('clinic_finance_doctor_command', { p_action: 'payout_review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'desk_payout': return rpc('clinic_reception_doctor_payout', { p_action: approve ? 'approve' : 'reject', p_payload: { id: it.id, note: note }, p_token: tok });
      case 'business': return rpc('clinic_finance_business_command', { p_action: 'review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'booking_advance': return rpc('clinic_booking_command', { p_action: 'verify', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'supplier': return rpc('clinic_finance_supplier_command', { p_action: 'review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'instapay_deposit': return rpc('clinic_finance_instapay', { p_action: approve ? 'confirm' : 'reject', p: { id: it.id, note: note } });
      case 'supplies_mode': return rpc('clinic_reception_supplies_mode', { p_workspace: it.workspace_id, p_action: approve ? 'approve' : 'reject', p_payload: { id: it.id, note: note } });
      case 'source_fix': return rpc('clinic_reception_source_fix', { p_workspace: it.workspace_id, p_action: approve ? 'approve' : 'reject', p_payload: { id: it.id, note: note } });
      /* each kind's EXISTING review RPC (mig 20261209300000 only lists them) */
      case 'legacy_package': return rpc('clinic_reception_legacy_package_review', { p_id: it.id, p_approve: approve, p_note: note });
      case 'family_legacy': return rpc('clinic_reception_family_legacy_review', { p_id: it.id, p_approve: approve, p_note: note });
      case 'patient_note': return rpc('clinic_reception_patient_extras', { p_workspace: it.workspace_id, p_action: 'note_review', p_payload: { id: it.id, approve: approve, review_note: note } });
      case 'follow_up_ext': return rpc('clinic_reception_follow_up', { p_workspace: it.workspace_id, p_action: 'extend_review', p_payload: { id: it.id, approve: approve, note: note } });
      case 'pharmacy': return rpc('clinic_reception_pharmacy_review', { p_workspace: it.workspace_id, p_action: approve ? 'approve' : 'reject', p_payload: { id: it.id, note: note } });
      case 'drawer': return rpc('clinic_finance_drawer_request', { p_action: 'review', p: Object.assign({ id: it.id, ok: approve, note: note }, it.invoices ? { invoices: it.invoices } : {}) });
      case 'month_end_settlement': return rpc('clinic_finance_month_end', { p_action: 'settle_review', p: { id: it.id, ok: approve, note: note } });
      case 'cash_voucher': return rpc('clinic_finance_cash_voucher_command', { p_action: 'review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'platform_repair': return rpc('clinic_finance_platform_repair', { p_action: 'review', p: { id: it.id, approve: approve, note: note, shortage: Number(it.shortage || 0) }, p_token: tok });
      case 'cash_case_settle': return rpc('clinic_finance_case_settle', { p_action: 'review', p_payload: { id: it.id, approve: approve, note: note }, p_token: tok });
      case 'asset_classification': return rpc('clinic_finance_asset_choice', { p_action: 'review', p: { id: it.id, approve: approve, note: note } });
      /* «رفض» on a reception error report = the accounts' EXISTING «مفيش غلطة» (clinic_finance_corrections 'close', mig 20261206700000);
         there is no approve here — fixing goes through «افتح وعدّل» */
      case 'error_report': if (approve) break;
        return rpc('clinic_finance_corrections', { p_action: 'close', p_payload: it.workspace_id ? { id: it.id, workspace_id: it.workspace_id, note: note } : { id: it.id, note: note } });
    }
    return Promise.reject(new Error('نوع طلب غير معروف'));
  }

  /* «مشي من غير كشف — رجّع فلوسه» (mig 20261218473000_arrival_void): the server lists source 'arrival_void' — a return waiting for
     approval (status pending: «اعتماد» / «رفض») or a return already done and not yet reviewed (status done: «راجعت» only).
     Owner standing rule 2026-12-19 «اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Before this it showed «نوع طلب غير معروف». */
  var AV_REASON = { doctor_late: 'تأخّر الطبيب', could_not_wait: 'لم يستطع الانتظار', changed_mind: 'غيّر رأيه', other: 'سبب آخر' };
  STUCK.arrival_void = 1; /* a pending return whose cashier shift closed: only «رفض» (approve_blocked from the server) */
  EFFECT.arrival_void = 'مريض انصرف دون كشف: عند الاعتماد يُرَدّ المبلغ المحسوب على السيرفر من درج الكاشير نفسه بقيد واحد (مدين 2150 / دائن 1111)، وتُلغى طلبات الزيارة غير المنفّذة وتُغلق الزيارة، بشرط أن تكون وردية الكاشير ما زالت مفتوحة. الرفض يُبقي الزيارة والمبلغ كما هما.';
  var AV_DONE = 'رُدّ المبلغ بالفعل من درج الكاشير دون اعتماد مسبق. «راجعت» يسجّل أنك راجعت العملية، ولا يغيّر أي مبلغ.';
  title = (function (base) { return function (it) {
    if (it.source !== 'arrival_void') return base(it);
    return (it.status === 'done' ? 'رُدّ مبلغ — للمراجعة' : 'رد مبلغ — بانتظار الاعتماد') + (it.late ? ' (من يوم سابق)' : '');
  }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'arrival_void' ? 'd' : base(it); }; })(tone);
  subject = (function (base) { return function (it) {
    if (it.source !== 'arrival_void') return base(it);
    var t = it.cashier_today || {};
    return 'الكاشير: ' + (it.by || '') + ' · ' + (AV_REASON[it.reason_code] || '') + ' · ردود اليوم: ' + (t.count != null ? t.count : 0) + ' بإجمالي ' + money(t.amount || 0);
  }; })(subject);
  effect = (function (base) { return function (it) { return it.source === 'arrival_void' && it.status === 'done' ? AV_DONE : base(it); }; })(effect);
  verbOf = (function (base) { return function (it, approve) { return it.source === 'arrival_void' && it.status === 'done' ? (approve ? 'راجعت' : 'رجوع') : base(it, approve); }; })(verbOf);
  decide = (function (base) { return function (it, approve, note) {
    if (it.source !== 'arrival_void') return base(it, approve, note);
    var act = it.status === 'done' ? 'reviewed' : approve ? 'approve' : 'reject';
    return rpc('clinic_finance_arrival_void_review', { p_action: act, p_payload: { id: it.id, note: note }, p_token: uuid() });
  }; })(decide);

  /* «إلغاء واسترداد» (owner 2026-12-21, mig 20261222110000_cancel_refund): source 'cancel_refund' = money reception already gave back for a
     service that was not performed («راجعت» only; above the old shift limits it comes first with «فوق الحد»), and the one 'service_void'
     request of a performed service carries refund_settle / refund_amount — the same approval cancels and pays. */
  var CR_REASON = { changed_mind: 'المريض مش عايز يكمّل', wrong_service: 'الخدمة اتسجلت غلط', doctor_excused: 'الدكتور اعتذر', other: 'سبب آخر' };
  var CR_WAY = { cash: 'كاش', pos: 'فيزا', instapay: 'إنستا باي', bank: 'تحويل بنكي', wallet: 'محفظة' };
  function crVoid(it) { return it.source === 'rx_request' && it.kind === 'service_void' && !!it.refund_settle; }
  function crBack(it) { return Number(it.refund_amount) > 0 && !!CR_WAY[it.refund_settle]; }
  title = (function (base) { return function (it) {
    if (crVoid(it)) return crBack(it) ? 'إلغاء خدمة واسترداد' : 'إلغاء خدمة';
    if (it.source === 'cancel_refund' && it.direct) return 'خدمة اتعملت واتلغت — للمراجعة' + (it.late ? ' (من يوم سابق)' : '');
    return it.source === 'cancel_refund' ? 'رجع للمريض — للمراجعة' + (it.over_cap ? ' · فوق الحد' : '') + (it.late ? ' (من يوم سابق)' : '') : base(it);
  }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'cancel_refund' ? 'd' : base(it); }; })(tone);
  subject = (function (base) { return function (it) {
    if (crVoid(it)) return base(it) + (crBack(it) ? ' · يرجع ' + money(it.refund_amount) + ' ' + CR_WAY[it.refund_settle] + (it.refund_payer ? ' من درج ' + it.refund_payer : '') : Number(it.refund_amount) > 0 ? ' · ' + money(it.refund_amount) + ' رصيد للمريض' : '');
    if (it.source === 'cancel_refund' && it.direct) return 'الموظف: ' + (it.by || '') + ' · ' + (it.reason || '') + (Number(it.payer_amount) > 0 ? ' · منها ' + money(it.payer_amount) + ' كانت على الجهة' : '');
    return it.source === 'cancel_refund' ? 'الكاشير: ' + (it.by || '') + ' · ' + (CR_REASON[it.reason_code] || '') + ' · رجع ' + (CR_WAY[it.settle] || '') : base(it);
  }; })(subject);
  effect = (function (base) { return function (it) {
    if (crVoid(it) && it.refund_blocked) return 'الرفض يسيب الخدمة والفلوس زي ما هي، والاستقبال يبعت طلب جديد.';
    if (crVoid(it) && crBack(it)) return 'اعتماد واحد للاتنين: الخدمة تتلغي وأتعاب الدكتور تتعكس، ' + (it.refund_settle === 'cash' ? 'والمبلغ يطلع كاش من درج ' + (it.refund_payer || 'الكاشير اللي طلب') + '.' : 'والاستقبال يرجّع المبلغ ' + CR_WAY[it.refund_settle] + ' ويكتب رقم العملية.') + ' الرفض يسيب كل حاجة زي ما هي.';
    if (it.source === 'cancel_refund' && it.direct) return 'الخدمة كانت متسجلة إنها اتعملت وما اتحصّلش منها حاجة. الموظف لغاها، وأتعاب الدكتور ومطالبة الجهة اتلغوا معاها. «راجعت» يسجّل إنك راجعت العملية، ومش بيغيّر أي مبلغ.';
    return it.source === 'cancel_refund' ? 'الخدمة ما اتعملتش، والمبلغ رجع للمريض خلاص. «راجعت» يسجّل إنك راجعت العملية، ومش بيغيّر أي مبلغ.' : base(it);
  }; })(effect);
  noAmount = (function (base) { return function (it) { return crVoid(it) || base(it); }; })(noAmount);
  /* «إهلاك الشهر» (mig 20261222180000, owner 2026-12-22 «موافق ابدأ البناء»): the whole month is ONE row; «افتح وراجع» opens the lazy
     sheet (finance/finance-month-depreciation.js) with the summary, «اعتماد» and «رفض» — there is no quick approve on the row */
  var MDP_MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  function mdpMonth(it) { var p = String(it.month || '').split('-'); return (MDP_MON[Number(p[1]) - 1] || '') + ' ' + p[0]; }
  title = (function (base) { return function (it) { return it.source === 'month_depreciation' ? 'إهلاك' : base(it); }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'month_depreciation' ? '' : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return it.source === 'month_depreciation' ? 'إهلاك ' + mdpMonth(it) : base(it); }; })(subject);
  effect = (function (base) { return function (it) { return it.source === 'month_depreciation' ? 'عند الاعتماد إهلاك كل الأصول دي ينزل في الدفاتر مرة واحدة (مدين 5221 / دائن 1291). الرفض لا ينزّل أي حاجة، والمحاسب يبعته من جديد.' : base(it); }; })(effect);
  verbOf = (function (base) { return function (it, approve) { return it.source === 'cancel_refund' ? (approve ? 'راجعت' : 'رجوع') : base(it, approve); }; })(verbOf);
  chipOf = (function (base) { return function (it) { return it.source === 'cancel_refund' ? 'ret' : base(it); }; })(chipOf);
  decide = (function (base) { return function (it, approve, note) { return it.source === 'cancel_refund' ? rpc('clinic_finance_cancel_refund_review', { p_id: it.id, p_note: note || null }) : base(it, approve, note); }; })(decide);

  /* «الموظف يصلّح غلطته بنفسه» (owner 2026-12-24, migs 20261224140000 + 20261224170000): already corrected by the employee in the open shift with a
     written reason. «راجعت» only — it changes no amount. source 'self_fix' (method / amount / expense) and 'source_fix_direct' (booking source).
     A 'source_fix' request that would change the doctor's fee carries old_fee / new_fee: the numbers are on the card before «اعتماد». */
  var SF_TITLE = { method: 'تصليح طريقة الدفع', amount: 'تصليح مبلغ إيصال', expense: 'إلغاء مصروف' };
  function sfDone(it) { return it.source === 'self_fix' || it.source === 'source_fix_direct'; }
  title = (function (base) { return function (it) { return sfDone(it) ? (it.source === 'self_fix' ? SF_TITLE[it.fix] || 'تصليح من الموظف' : 'تصليح مصدر الحجز') + (it.late ? ' (من يوم سابق)' : '') : base(it); }; })(title);
  tone = (function (base) { return function (it) { return sfDone(it) ? 's' : base(it); }; })(tone);
  subject = (function (base) { return function (it) {
    var x = it.detail || {}, rc = 'إيصال ' + (x.receipt_no || '');
    if (it.source === 'source_fix_direct') return (it.visit_no ? 'زيارة #' + it.visit_no + ': ' : '') + (it.from_label || 'غير معروف') + ' ← ' + (it.to_label || it.to || '');
    if (it.source === 'source_fix' && it.new_fee != null) return base(it) + ' · أتعاب الدكتور من ' + money(it.old_fee) + ' لـ ' + money(it.new_fee);
    if (it.source !== 'self_fix') return base(it);
    if (it.fix === 'method') return rc + ': ' + (CR_WAY[x.method_from] || '') + ' ← ' + (CR_WAY[x.method_to] || '');
    if (it.fix === 'amount') return rc + ': ' + money(x.amount_from) + ' ← ' + money(x.amount_to);
    return (x.item || 'مصروف') + (x.expense_reason ? ' · ' + x.expense_reason : '');
  }; })(subject);
  effect = (function (base) { return function (it) {
    if (it.source === 'source_fix_direct') return 'الموظف صلّح مصدر حجز فتحه في ورديته. أتعاب الدكتور والفاتورة والتحصيل زي ما هم. «راجعت» يسجّل إنك راجعت التصليح، ومش بيغيّر أي مبلغ.';
    if (it.source !== 'self_fix') return base(it);
    return (it.fix === 'method' ? 'المبلغ اتنقل من حساب ' + (CR_WAY[(it.detail || {}).method_from] || '') + ' لحساب ' + (CR_WAY[(it.detail || {}).method_to] || '') + '.' : it.fix === 'amount' ? 'المريض كان دافع أكتر من المكتوب، والإيصال اتزوّد بالفرق.' : 'المصروف اتسجل غلط، والمبلغ رجع لحساب الدرج.') +
      ' الموظف عملها في ورديته المفتوحة. «راجعت» يسجّل إنك راجعت التصليح، ومش بيغيّر أي مبلغ. لو التصليح نفسه غلط، عدّله من «بلاغات الغلطات».';
  }; })(effect);
  noAmount = (function (base) { return function (it) { return it.source === 'source_fix_direct' || base(it); }; })(noAmount);
  verbOf = (function (base) { return function (it, approve) { return sfDone(it) ? (approve ? 'راجعت' : 'رجوع') : base(it, approve); }; })(verbOf);
  decide = (function (base) { return function (it, approve, note) {
    if (it.source === 'self_fix') return rpc('clinic_finance_self_fix_review', { p_id: it.id, p_note: note || null });
    if (it.source === 'source_fix_direct') return rpc('clinic_reception_source_fix', { p_workspace: it.workspace_id, p_action: 'direct_review', p_payload: { id: it.id, note: note || null } });
    return base(it, approve, note);
  }; })(decide);

  /* Finance batch 2a (mig 20261219370000_inbox_finance_2a, owner standing rule 2026-12-19 «اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار
     الاورنج»): seven finance requests, each decided here by its EXISTING RPC with the same payload its own screen sends. */
  var F2 = {
    supplier_discount: { t: function () { return 'خصم مورد شهري'; }, tone: 's',
      s: function (it) { return [it.supplier, it.month ? String(it.month).slice(0, 7) : '', it.percent ? money(it.percent) + '%' : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُسجَّل الخصم على حساب المورد لشهره ويُخفِّض رصيده المستحق. الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_supplier_discount', { p_action: 'review', p_payload: { id: it.id, approve: ok, note: note } }); } },
    float_refill: { t: function (it) { return 'تزويد عهدة الدرج' + ({ shift: ' — من وردية', main: ' — من الخزينة الرئيسية', account: ' — من حساب' }[it.kind] || ''); }, tone: 'd',
      s: function (it) { return [it.float, it.register || it.account].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُحوَّل المبلغ إلى عهدة الدرج من المصدر المختار ليعود رصيدها إلى الحد المحدد. الرفض لا يحرّك أي مبلغ.',
      call: function (it, ok, note) { return rpc('clinic_finance_drawer_float', { p_action: 'refill_decide', p: { id: it.id, approve: ok, note: note }, p_token: null }); } },
    platform_audit: { t: function (it) { return 'مراجعة منصة — ' + (it.party || ''); }, tone: 'p',
      s: function (it) { return [String(it.from_month || '').slice(0, 7) + (it.to_month && it.to_month !== it.from_month ? ' إلى ' + String(it.to_month).slice(0, 7) : ''), 'رقمنا ' + money(it.ours), 'رقمهم ' + money(it.theirs)].join(' · '); },
      e: 'عند الاعتماد يُعتمد المبلغ المتفق عليه مع المنصة للفترة، ويُسجَّل الفرق إن وُجد. الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_month_end', { p_action: 'audit_review', p: { id: it.id, ok: ok, note: note } }); } },
    partner_move: { t: function (it) { return (it.kind === 'withdrawal' ? 'سحب شريك' : 'إيداع شريك') + ' — ' + (it.partner || ''); }, tone: 'p',
      s: function (it) { return [it.method === 'cash' ? 'كاش من الخزينة الرئيسية' : 'بنك', it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُقيَّد المبلغ على جاري الشريك ويدخل (أو يخرج) من الخزينة أو البنك. الرفض لا يحرّك أي مبلغ.',
      call: function (it, ok, note) { return rpc('clinic_finance_partner', { p_action: 'review', p: { id: it.id, ok: ok, note: note } }); } },
    employee_debt: { t: function () { return 'على حساب الموظف'; }, tone: 'v',
      s: function (it) { return [it.employee, it.months ? it.months + (it.months === 1 ? ' قسط' : ' أقساط') : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُسجَّل المبلغ دَينًا على الموظف ويُخصم من مرتبه على الأقساط المحددة. الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_employee_debt', { p_action: 'review', p: { id: it.id, ok: ok, note: note } }); } },
    debt_change: { t: function (it) { return it.kind === 'postpone' ? 'تأجيل أقساط موظف' : 'إعادة تقسيم أقساط موظف'; }, tone: 'v',
      s: function (it) { return it.employee || ''; },
      e: 'عند الاعتماد يُطبَّق جدول الأقساط الجديد على دَين الموظف. الرفض يُبقي الجدول كما هو.',
      call: function (it, ok, note) { return rpc('clinic_finance_employee_debt_change', { p_action: 'review', p: { id: it.id, ok: ok, note: note } }); } },
    interbranch: { t: function () { return 'تحويل بين الفروع'; }, tone: 's',
      s: function (it) { return (it.from || '') + ' ← ' + (it.to || '') + (it.evidence ? ' · ' + it.evidence : ''); },
      e: 'عند الاعتماد يُقيَّد التحويل بين حسابي الفرعين. الرفض لا يحرّك أي مبلغ.',
      call: function (it, ok, note) { return rpc('clinic_finance_interbranch', { p_action: ok ? 'approve' : 'reject', p_payload: { id: it.id, note: note }, p_token: uuid() }); } }
  };
  Object.keys(F2).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F2[k].e; });
  title = (function (base) { return function (it) { return F2[it.source] ? F2[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F2[it.source] ? F2[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F2[it.source] ? F2[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F2[it.source] ? F2[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);

  /* Finance batch 2b (mig 20261219380000_inbox_finance_2b, same owner rule): ten more finance requests, each to its EXISTING RPC with the
     payload its own screen sends (tokens where the RPC needs one). */
  var INS_KIND = { correction: 'تصحيح مطالبة', resubmit: 'إعادة تقديم مطالبة', contractual: 'خصم تعاقدي', credit_loss: 'إعدام جزء من مطالبة', payment: 'تحصيل مطالبة' };
  var BATCH_KIND = { opening: 'قيد افتتاحي', correction: 'قيد تصحيح', reversal: 'قيد عكسي' };
  var ADV_METHOD = { cash: 'كاش', pos: 'بطاقة', bank: 'بنك', wallet: 'محفظة' };
  var F2B = {
    legacy_asset: { t: function () { return 'أصل قديم (رصيد افتتاحي)'; }, tone: 's', s: function (it) { return [it.subject, it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُضاف الأصل القديم إلى سجل الأصول بتكلفته ومجمع إهلاكه حتى تاريخ الافتتاح. الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_legacy_asset', { p_action: 'review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    advance_refund: { t: function () { return 'رد مقدم حجز'; }, tone: 'd', s: function (it) { return [ADV_METHOD[it.method] || it.method, it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُرَدّ المبلغ من مقدم الحجز إلى المريض بنفس طريقة الدفع، ويقل رصيد المقدم. الرفض يُبقي المقدم كما هو.',
      call: function (it, ok, note) { return rpc('clinic_booking_command', { p_action: 'refund_review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    ec_post: { t: function () { return 'ترحيل سحبات البطاقات'; }, tone: 's', s: function (it) { return (it.rows || 0) + ' سطر'; },
      e: 'عند الاعتماد تُرحَّل سحبات البطاقات المختارة إلى المصروفات وجاري الشركاء بقيودها. الرفض لا يرحّل شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_expenses_claims', { p_action: 'post_review', p: { id: it.id, ok: ok, note: note } }); } },
    ec_claim_pay: { t: function (it) { return 'سداد مطالبة منصة — ' + (it.party || ''); }, tone: 'p',
      s: function (it) { return [String(it.month || '').slice(0, 7), it.claim_no ? 'مطالبة ' + it.claim_no : '', it.method === 'cash' ? 'كاش من الخزينة الرئيسية' : 'بنك'].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُعتمد مراجعة المنصة للشهر ويُسجَّل السداد من الخزينة الرئيسية أو البنك. الرفض لا يحرّك أي مبلغ.',
      call: function (it, ok, note) { return rpc('clinic_finance_expenses_claims', { p_action: 'claim_pay_review', p: { id: it.id, ok: ok, note: note } }); } },
    own_case_retro: { t: function () { return 'نسبة حالات الطبيب الخاصة بأثر رجعي'; }, tone: 'd', noAmount: true,
      s: function (it) { return [it.doctor, money(it.rate) + '%', it.effective_from ? 'من ' + it.effective_from : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُطبَّق النسبة على حالات الطبيب الخاصة من التاريخ المحدد وتُعاد حساب أتعابها. الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_own_case_retro', { p_action: 'review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    doctor_contract: { t: function (it) { return it.kind === 'revision' ? 'تعديل عقد طبيب' : 'عقد طبيب جديد'; }, tone: 'd', noAmount: true,
      s: function (it) { return [it.doctor, it.scope, it.fee_kind === 'fixed' ? money(it.fixed_amount) + ' ج.م للحالة' : money(it.rate) + '%', it.valid_from ? 'من ' + it.valid_from : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يصبح العقد ساريًا من تاريخه وتُحسب أتعاب الطبيب عليه (والتعديل يحل محل العقد السابق من تاريخ سريانه). الرفض لا يغيّر شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_doctor_command', { p_action: 'contract_review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    journal_correction: { t: function () { return 'تصحيح قيد'; }, tone: 's', s: function (it) { return [it.entry, it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُعكس القيد الأصلي ويُرحَّل القيد البديل. الرفض يُبقي القيد الأصلي كما هو.',
      call: function (it, ok, note) { return rpc('clinic_finance_ledger_command', { p_action: 'correction_review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    manual_batch: { t: function (it) { return BATCH_KIND[it.kind] || 'قيد يدوي'; }, tone: 's', s: function (it) { return it.reference || ''; },
      e: 'عند الاعتماد يُرحَّل القيد اليدوي إلى الدفاتر كما هو. الرفض لا يرحّل شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_finance_manual_command', { p_action: 'review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    pos_settlement: { t: function () { return 'تسوية ماكينة البطاقات'; }, tone: 'p', s: function (it) { return [it.reference, 'الرسوم ' + money(it.fee)].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُنقل صافي التسوية من وسيط البطاقات إلى البنك وتُسجَّل الرسوم مصروفًا. الرفض لا يحرّك أي مبلغ.',
      call: function (it, ok, note) { return rpc('clinic_finance_bank_command', { p_action: 'pos_review', p_payload: { id: it.id, approve: ok, note: note }, p_token: uuid() }); } },
    insurance_action: { t: function (it) { return (INS_KIND[it.kind] || 'إجراء مطالبة') + ' — ' + (it.insurer || ''); }, tone: 'p', s: function (it) { return [it.claim ? 'مطالبة ' + it.claim : '', it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُطبَّق الإجراء على رصيد مطالبة التأمين بقيده. الرفض لا يغيّر رصيد المطالبة.',
      call: function (it, ok, note) { return rpc('clinic_finance_insurance_review', { p_id: it.id, p_approve: ok, p_note: note }); } }
  };
  Object.keys(F2B).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F2B[k].e; if (F2B[k].noAmount) NO_AMOUNT[k] = 1; });
  title = (function (base) { return function (it) { return F2B[it.source] ? F2B[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F2B[it.source] ? F2B[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F2B[it.source] ? F2B[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F2B[it.source] ? F2B[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);

  /* Finance batch 3 — pricing (mig 20261219390000_inbox_finance_3, same owner rule): price lists, custom packages, exceptional discounts /
     doctor waivers on a line, permanent waiver terms — each to its EXISTING RPC with the payload its own screen sends. A doctor waiver approved
     by the super admin on the doctor's behalf needs the doctor's confirmation reference (5+ characters), asked in the decision window. */
  var PL_KIND = { center: 'لائحة المركز', offer: 'عرض أسعار', reference: 'لائحة مرجعية' };
  var F3 = {
    price_list: { t: function (it) { return 'اعتماد ' + (it.contract ? 'لائحة جهة' : PL_KIND[it.kind] || 'لائحة أسعار') + ' — ' + (it.name || ''); }, tone: 's', noAmount: true,
      s: function (it) { return [it.entity, it.version ? 'إصدار ' + it.version : '', (it.valid_from || '') + (it.valid_to ? ' ← ' + it.valid_to : ''), (it.items || 0) + ' بند'].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تصبح اللائحة سارية في فترتها وتُسعَّر بها الخدمات. يُنصح بمراجعة البنود أولًا من «المالية» ← «التسعير» ← «لوائح الأسعار». الرفض يعيدها لمن أعدّها.',
      call: function (it, ok, note) { return rpc('price_lists_command', { p_action: 'review', p_payload: { id: it.id, decision: ok ? 'active' : 'rejected', review_note: note } }); } },
    custom_package: { t: function (it) { return 'باكج مخصوص — ' + (it.service || ''); }, tone: 'p',
      s: function (it) { return [it.doctor, it.visits + ' زيارة × ' + money(it.price_per_visit), it.off_percent ? 'خصم ' + money(it.off_percent) + '%' : '', it.upfront_discount > 0 ? 'خصم مقدّم ' + money(it.upfront_discount) + '%' : '', it.file_no ? 'ملف ' + it.file_no : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُنشأ باكج خاص بهذا المريض وحده، يُباع مرة واحدة خلال 30 يومًا بالسعر المعتمد. الرفض لا يُنشئ شيئًا.',
      call: function (it, ok, note) { return rpc('clinic_reception_custom_package', { p_workspace: it.workspace_id, p_action: 'review', p_payload: { id: it.id, approve: ok, note: note } }); } },
    line_relief: { t: function (it) { return it.kind === 'waiver' ? 'تنازل طبيب عن أتعابه — ' + (it.doctor || '') : 'خصم استثنائي ' + money(it.percent) + '%'; }, tone: 'd',
      /* 20261228140000: the price before and after in the one line; a request that still waits on a booking says its day */
      s: function (it) { return [it.service, it.file_no ? 'ملف ' + it.file_no : '', it.price_after != null ? 'قبل الخصم ' + money(it.price_before) + '، بعده ' + money(it.price_after) : 'قيمة الخدمة ' + money(it.gross), it.for_booking ? 'حجز يوم ' + (it.visit_day || '') : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُطبَّق الخصم (أو تنازل الطبيب عن نصيبه) على الخدمة قبل تحصيلها، وإذا كان الطلب على حجز يُطبَّق عند وصول المريض. الرفض يُبقي سعر الخدمة كما هو.',
      call: function (it, ok, note) {
        var p = { id: it.id, approve: ok, note: note };
        if (ok && it.confirm_ref_required) {
          var ref = String(it._confirm_ref || '').trim();
          if (ref.length < 5) return Promise.reject(new Error('اكتب مرجع تأكيد الطبيب (5 حروف على الأقل)'));
          p.confirm_ref = ref;
        }
        return rpc('clinic_reception_line_relief', { p_workspace: it.workspace_id, p_action: 'decide', p_payload: p, p_token: null });
      } },
    waiver_term: { t: function (it) { return 'تنازل دائم في عقد طبيب — ' + (it.doctor || ''); }, tone: 'd', noAmount: true,
      s: function (it) { return [it.service, it.valid_from ? 'من ' + it.valid_from : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يتنازل الطبيب عن أتعابه في هذه الخدمة من تاريخ السريان، ويُطبَّق على الخدمات المفتوحة. الرفض لا يغيّر العقد.',
      call: function (it, ok, note) { return rpc('clinic_reception_line_relief', { p_workspace: it.workspace_id, p_action: 'term_decide', p_payload: { id: it.id, approve: ok, note: note }, p_token: null }); } }
  };
  Object.keys(F3).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F3[k].e; if (F3[k].noAmount) NO_AMOUNT[k] = 1; });
  title = (function (base) { return function (it) { return F3[it.source] ? F3[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F3[it.source] ? F3[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F3[it.source] ? F3[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F3[it.source] ? F3[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);
  /* the confirmation-reference field, only when the super admin approves a doctor waiver on the doctor's behalf */
  dialog = (function (base) { return function (it, approve, prefill) {
    var r = base(it, approve, prefill);
    if (it && it.source === 'line_relief' && approve && it.confirm_ref_required) {
      var fs = d.querySelectorAll('[data-tri-form]'), f = fs[fs.length - 1];
      if (f && !f.querySelector('[data-tri-confirm-ref]')) {
        var lab = d.createElement('label'); lab.textContent = 'مرجع تأكيد الطبيب (إجباري — رقم رسالة أو تسجيل موافقته)';
        var inp = d.createElement('input'); inp.name = 'confirm_ref'; inp.maxLength = 300; inp.required = true; inp.setAttribute('data-tri-confirm-ref', '');
        inp.oninput = function () { it._confirm_ref = inp.value; };
        lab.appendChild(inp); f.insertBefore(lab, f.firstChild);
      }
    }
    return r;
  }; })(dialog);

  /* Batch 4 — inventory (mig 20261220010000_inbox_inventory_4, same owner rule): staff supply requests, purchase / issue requests, store-to-store
     transfers (the lane this reviewer can still sign), submitted stock counts (approve only — the count RPC has no reject) and imported opening
     balances / counts — each to its EXISTING RPC with the arguments its own inventory screen sends. */
  var INV_LANE = { storekeeper: 'موافقة مسؤول مخزن المصدر', manager: 'موافقة المدير' };
  var INV_NEEDED = { today: 'مطلوب اليوم', week: 'مطلوب خلال أسبوع', normal: 'عادي' };
  var F4 = {
    /* kind 'missing' = «طلب النواقص» of the head nurse (20261228130000): the store's manager agrees, nothing leaves the store */
    inv_supply: { t: function (it) { return (it.kind === 'missing' ? 'طلب نواقص — ' : 'طلب مستلزمات — ') + (it.store || ''); }, tone: 's',
      s: function (it) { return [it.items, it.kind === 'missing' ? INV_NEEDED[it.needed] : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُصرف الكمية كاملة من المخزن فورًا وتُخصم من رصيده وتُسلَّم لصاحب الطلب. الرفض لا يصرف شيئًا ويُبلَّغ صاحب الطلب بالسبب.',
      call: function (it, ok, note) { if (it.kind === 'missing') return rpc('inventory_missing', { p_action: ok ? 'approve' : 'reject', p: { id: it.id, note: note || '' } }); return rpc('inventory_supply_process', { p_id: it.id, p_action: ok ? 'dispatch' : 'reject', p_note: ok ? '' : note }); } },
    inv_request: { t: function (it) { return it.kind === 'purchase' ? 'طلب شراء' + (it.supplier ? ' — ' + it.supplier : '') : 'طلب صرف من المخزن الرئيسي'; }, tone: 'p',
      s: function (it) { return it.items || ''; },
      e: 'عند الاعتماد يصبح الطلب معتمدًا: طلب الشراء يُستلم بعد ذلك بفاتورة المورد، وطلب الصرف يُصرف من المخزن. الرفض يغلق الطلب. الاعتماد لا يغيّر الرصيد بذاته.',
      call: function (it, ok, note) { return rpc('inventory_review_request', { p_id: it.id, p_approve: ok, p_note: note || '' }); } },
    inv_transfer: { t: function (it) { return 'تحويل مخزني — ' + (it.from || '') + ' ← ' + (it.to || ''); }, tone: 'd',
      s: function (it) { return [INV_LANE[it.lane] + (it.other_signed ? ' (الموافقة الأخرى تمت)' : ''), it.items].filter(Boolean).join(' · '); },
      e: 'التحويل يحتاج موافقتين من شخصين مختلفين: مسؤول مخزن المصدر والمدير. بعد الموافقتين يُجهَّز ويُرسَل ويُستلم من شاشة المخزن. الرفض يرفض التحويل كله.',
      call: function (it, ok, note) { return rpc('inventory_review_transfer', { p_id: it.id, p_lane: it.lane, p_approve: ok, p_note: note || '' }); } },
    inv_count: { t: function (it) { return 'اعتماد جرد — ' + (it.name || it.store || ''); }, tone: 'v',
      s: function (it) { return [it.store, (it.lines || 0) + ' صنف', (it.diffs || 0) + ' بفرق'].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُسجَّل فروق الجرد في رصيد المخزن (زيادة أو عجز بتكلفة الصنف) وتُغلق مهمة الجرد. لا يوجد رفض للجرد؛ للتعديل افتحه من شاشة المخزن.',
      call: function (it) { return rpc('inventory_approve_count', { p_session_id: it.id }); } },
    inv_import: { t: function (it) { return (it.kind === 'opening' ? 'رصيد افتتاحي مستورد' : 'جرد مستورد') + ' — ' + (it.store || ''); }, tone: 'v',
      s: function (it) { return [it.file, (it.rows || 0) + ' سطر', it.as_of ? 'بتاريخ ' + String(it.as_of).slice(0, 10) : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُضاف أسطر الملف إلى رصيد المخزن بتكلفتها (والأصناف الجديدة تُنشأ). الرفض لا يغيّر شيئًا.',
      call: function (it, ok) { return rpc('inventory_approve_import', { p_id: it.id, p_approve: ok }); } }
  };
  Object.keys(F4).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F4[k].e; });
  effect = (function (base) { return function (it) { return it.source === 'inv_supply' && it.kind === 'missing' ? 'عند الاعتماد تُسجَّل الموافقة فقط: لا يُخصم شيء من المخزن ولا تُسجَّل فاتورة ولا قيد. المورد والسعر تكتبهما الحسابات وقت الشراء. الرفض يُبلَّغ به صاحب الطلب بالسبب.' : base(it); }; })(effect);
  title = (function (base) { return function (it) { return F4[it.source] ? F4[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F4[it.source] ? F4[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F4[it.source] ? F4[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F4[it.source] ? F4[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);
  /* a submitted count has no reject on the server: never offer «رفض» for it (rule 9) */
  itemHtml = (function (base) { return function (it) {
    var h = base(it);
    if (it && it.approve_only) h = h.replace(/<button type="button" class="btn tri-no" data-tri-do="reject"[^>]*>[^<]*<\/button>/g, '');
    return h;
  }; })(itemHtml);

  /* Batch 5a — HR (mig 20261220020000_inbox_hr_5a, same owner rule): leave / permission and other HR requests, external missions and their
     travel hours, attendance waiting for review (manual lines, imported files), overtime and shift swaps — each to its EXISTING RPC with the
     payload its own HR screen sends. */
  var HR_KIND = { leave: 'إجازة', permission: 'إذن', training: 'تدريب', advance: 'طلب سلفة', overtime: 'ساعات إضافية', holiday_comp: 'بدل يوم إجازة رسمية', leave_credit: 'إضافة رصيد إجازات' };
  var HR_LEAVE = { annual: 'اعتيادية', casual: 'عارضة', sick: 'مرضية', birth: 'وضع', excused: 'بدون أجر' };
  var HR_SWAP = { same_day: 'تبديل وردية', cross_day: 'تبديل يومين', cover: 'تغطية وردية', credit_use: 'استخدام يوم بديل' };
  function hrD(d) { return d ? '\u2066' + String(d).slice(0, 10) + '\u2069' : ''; }
  function hrDays(it) { var a = hrD(it.from), b = hrD(it.to); return a + (b && b !== a ? ' ← ' + b : ''); }
  function hrHm(v) { return v ? String(v).slice(0, 5) : ''; }
  function hrClock(v) { if (!v) return '—'; var t = new Date(v); return isNaN(t) ? String(v) : t.toLocaleTimeString('ar-EG-u-nu-latn', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: 'Africa/Cairo' }); }
  function hrMins(m) { m = Number(m || 0); var h = Math.floor(m / 60), r = m % 60; return (h ? h + ' ساعة' : '') + (h && r ? ' و' : '') + (r ? r + ' دقيقة' : ''); }
  var F5A = {
    hr_request: { t: function (it) { return (HR_KIND[it.kind] || 'طلب موارد بشرية') + (it.kind === 'leave' && HR_LEAVE[it.leave_type] ? ' ' + HR_LEAVE[it.leave_type] : '') + ' — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return [it.department, hrDays(it), it.units != null ? money(it.units) + (it.kind === 'permission' ? ' ساعة' : ' يوم') : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُسجَّل الطلب معتمدًا في ملف الموظف (والإجازة تُخصم من رصيده السنوي). سبب القرار إجباري في الحالتين. الرفض يغلق الطلب ويُبلَّغ الموظف.',
      call: function (it, ok, note) { return rpc('hr_command', { p_action: 'request_review', p_payload: { id: it.id, decision: ok ? 'approved' : 'rejected', review_note: note } }); } },
    hr_mission: { t: function (it) { return (it.kind === 'travel' ? 'ساعات سفر مهمة خارجية' : 'مهمة خارجية') + ' — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return it.kind === 'travel' ? [it.place, hrDays(it), hrMins(it.travel_minutes)].filter(Boolean).join(' · ') : [it.place, hrDays(it), it.from_time ? hrHm(it.from_time) + ' ← ' + hrHm(it.to_time) : 'الوردية كاملة'].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُحتسب المهمة وقت عمل للموظف (وساعات السفر تُضاف لحسابه). الرفض لا يحتسبها. سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { return rpc('hr_mission', { p_action: it.kind === 'travel' ? 'travel_review' : 'review', p_payload: { id: it.id, decision: ok ? 'approved' : 'rejected', note: note } }); } },
    hr_attendance: { t: function (it) { return it.kind === 'import' ? 'ملف حضور مستورد — ' + (it.file || '') : 'حضور يدوي — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return it.kind === 'import' ? [(it.rows || 0) + ' سطر', (it.people || 0) + ' موظف', it.absent ? it.absent + ' غياب' : '', hrDays(it)].filter(Boolean).join(' · ') :
        [hrD(it.day), 'الموعد ' + hrClock(it.scheduled_start) + ' ← ' + hrClock(it.scheduled_end), 'الفعلي ' + hrClock(it.actual_start) + ' ← ' + hrClock(it.actual_end)].join(' · '); },
      e: 'عند الاعتماد يُعتمد الحضور ويدخل في حساب المرتب (التأخير والغياب). الملف المستورد يُعتمد أو يُرفض كله مرة واحدة. سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { var d = { decision: ok ? 'approved' : 'rejected', review_note: note };
        return it.kind === 'import' ? rpc('hr_payroll_command', { p_action: 'attendance_import_review', p_payload: Object.assign({ id: it.id }, d) }) : rpc('hr_command', { p_action: 'attendance_review', p_payload: Object.assign({ id: it.id }, d) }); } },
    hr_overtime: { t: function (it) { return 'ساعات إضافية — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return [hrD(it.day), hrMins(it.minutes), it.task ? 'مهمة: ' + it.task : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُعتمد المدة المطلوبة كاملة. لتعديل المدة المعتمدة افتح شاشة الساعات الإضافية. الرفض يحتاج سببًا.',
      call: function (it, ok, note) { return rpc('hr_overtime', { p_action: 'review', p_payload: { id: it.id, approve: ok, note: note } }); } },
    hr_swap: { t: function (it) { return (HR_SWAP[it.kind] || 'تبديل وردية') + (it.emergency ? ' (طارئ)' : '') + ' — ' + (it.person || '') + (it.partner ? ' و' + it.partner : ''); }, tone: 'v',
      s: function (it) { return [it.department, hrD(it.day_a) + (it.day_b ? ' ↔ ' + hrD(it.day_b) : ''), it.partner_note ? 'رد الزميل: ' + it.partner_note : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تتغيّر الورديات في الجدول حسب الطلب (والتغطية تعطي الزميل يومًا بديلًا صالحًا 30 يومًا). سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { return rpc('hr_shift_swap_command', { p_action: ok ? 'approve' : 'reject', p_payload: { id: it.id, note: note } }); } }
  };
  Object.keys(F5A).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F5A[k].e; NO_AMOUNT[k] = 1; });
  title = (function (base) { return function (it) { return F5A[it.source] ? F5A[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F5A[it.source] ? F5A[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F5A[it.source] ? F5A[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F5A[it.source] ? F5A[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);

  /* ---------- batch 5b (20261220030000): HR money items — salary items, pay rules, early return from leave, final settlement, commitment deductions ---------- */
  var HR_ADJ = { bonus: 'مكافأة', deduction: 'خصم', commission: 'عمولة' };
  function hrMonth(d) { return d ? '\u2066' + String(d).slice(0, 7) + '\u2069' : ''; }
  var F5B = {
    hr_pay_adjustment: { t: function (it) { return (HR_ADJ[it.kind] || 'بند مرتب') + ' — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return [it.department, 'مرتب شهر ' + hrMonth(it.month), it.reference].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يدخل البند في مرتب الشهر المذكور (المكافأة والعمولة تُضاف، والخصم يُخصم). الرفض يلغي البند. سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { return rpc('hr_payroll_command', { p_action: 'adjustment_review', p_payload: { id: it.id, decision: ok ? 'approved' : 'rejected', review_note: note } }); } },
    hr_pay_rule: { t: function (it) { return (it.kind === 'replace' ? 'قاعدة أجر بديلة' : 'قاعدة أجر') + ' — ' + (it.person || ''); }, tone: 'v', noAmt: 1,
      s: function (it) { return [it.department, hrDays(it), 'الغياب ' + money(it.absence_day) + ' لليوم', 'التأخير ' + money(it.late_minute) + ' للدقيقة' + (it.late_grace ? ' بعد ' + it.late_grace + ' دقيقة سماح' : ''),
        'الإضافي ' + money(it.overtime_hour) + ' للساعة', it.guaranteed_minimum ? 'حد أدنى مضمون' : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تُستخدم القاعدة في حساب المرتب خلال فترة سريانها (والقاعدة البديلة تنهي القاعدة القديمة). سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { return rpc('hr_payroll_command', { p_action: 'rule_review', p_payload: { id: it.id, decision: ok ? 'approved' : 'rejected', review_note: note } }); } },
    hr_leave_return: { t: function (it) { return 'رجوع مبكر من إجازة — ' + (it.person || ''); }, tone: 'v', noAmt: 1,
      s: function (it) { return [it.department, 'الإجازة ' + hrDays(it), 'يرجع ' + hrD(it.return_date), it.units_back != null ? money(it.units_back) + ' يوم للرصيد' : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد تنتهي الإجازة قبل يوم الرجوع، وترجع الأيام لرصيد الموظف، ولو مرتب الشهر اتبعت للحسابات يتعمل بند استرداد يراجعه الموارد البشرية. الرفض يُبقي الإجازة كما هي. سبب القرار إجباري في الحالتين.',
      call: function (it, ok, note) { return rpc('hr_leave_return', { p_action: 'review', p_payload: { id: it.id, decision: ok ? 'approved' : 'rejected', note: note } }); } },
    hr_offboarding: { t: function (it) { return 'مخالصة نهاية خدمة — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return [it.department, 'آخر يوم ' + hrD(it.last_day), 'له ' + money(it.to_him), 'عليه ' + money(it.on_him)].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُقفل كشف المخالصة بصافي المبلغ الظاهر ويُجهَّز نص المخالصة للتوقيع. «إعادة الكشف» ترجعه للموارد البشرية بالسبب لتعديله.',
      call: function (it, ok, note) { return ok ? rpc('hr_offboarding_command', { p_action: 'approve', p_payload: { id: it.id, revision: it.revision } }) : rpc('hr_offboarding_command', { p_action: 'return_sheet', p_payload: { id: it.id, note: note } }); } },
    staff_commit: { t: function (it) { return 'خصم الالتزام — ' + (it.person || ''); }, tone: 'v',
      s: function (it) { return [it.department, hrDays(it), money(it.days) + ' يوم خصم', it.work_days ? it.work_days + ' أيام شغل بدون حالات' : '', it.over_cap ? 'يتخطى سقف الخصم الشهري' : ''].filter(Boolean).join(' · '); },
      e: 'عند الاعتماد يُنشأ بند خصم في مرتب الشهر (بقيمة يوم الغياب من قاعدة الأجر) وينتظر مراجعة الموارد البشرية. لو الخصم يتخطى سقف الشهر، الاعتماد هنا تأكيد لتخطيه. الرفض يغلق الحالة بدون خصم.',
      call: function (it, ok, note) { return rpc('staff_commitment_decide', { p_event: it.id, p_action: ok ? 'approve' : 'reject', p_payload: { note: note, confirm_over_cap: !!it.over_cap } }); } }
  };
  Object.keys(F5B).forEach(function (k) { STUCK[k] = 1; EFFECT[k] = F5B[k].e; if (F5B[k].noAmt) NO_AMOUNT[k] = 1; });
  title = (function (base) { return function (it) { return F5B[it.source] ? F5B[it.source].t(it) : base(it); }; })(title);
  tone = (function (base) { return function (it) { return F5B[it.source] ? F5B[it.source].tone : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return F5B[it.source] ? F5B[it.source].s(it) : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return F5B[it.source] ? F5B[it.source].call(it, approve, note) : base(it, approve, note); }; })(decide);
  noAmount = (function (base) { return function (it) { return base(it) || !!(F5B[it.source] && it.amount == null); }; })(noAmount);
  /* inventory rows: the money comes only to those who may see costs — hidden (null) money is no «0» (mig 20261220040000) */
  noAmount = (function (base) { return function (it) { return base(it) || !!(F4[it.source] && it.amount == null); }; })(noAmount);
  verbOf = (function (base) { return function (it, approve) { return it.source === 'hr_offboarding' && !approve ? 'إعادة الكشف' : base(it, approve); }; })(verbOf);

  /* ---------- nurse share (20261220060000): the queued reversal of in-centre nurse shares — ONE row, per nurse lines / amount, owner's rule as the
     reason; «اعتماد» / «رفض» → clinic_finance_nurse_share_fix (finance review, never the requester; paid out meanwhile → «رفض» only) ---------- */
  STUCK.nurse_share_fix = 1;
  EFFECT.nurse_share_fix = 'عند الاعتماد يُقيَّد عكس كل نسبة تمريض على خدمة داخل المركز (مدين 2120 مستحقات / دائن 5111 مصروف) بالمبلغ الذي ما زال للممرض/ة على كل خدمة، ولا تُحسب نسبة على هذه الخدمات بعد ذلك. نسب الزيارات المنزلية لا تتغير. الرفض يلغي الطلب ولا يُقيَّد شيء. لا يعتمد صاحب الطلب طلبه.';
  title = (function (base) { return function (it) { return it.source === 'nurse_share_fix' ? 'عكس نسب تمريض داخل المركز' : base(it); }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'nurse_share_fix' ? 'd' : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return it.source === 'nurse_share_fix' ? (it.nurses || []).map(function (n) { return (n.nurse || n.nurse_key || '') + ': ' + n.lines + (n.lines >= 3 && n.lines <= 10 ? ' خدمات' : ' خدمة') + ' — ' + money(n.amount); }).join(' · ') : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return it.source === 'nurse_share_fix' ? rpc('clinic_finance_nurse_share_fix', { p_action: approve ? 'approve' : 'reject', p: { note: note } }) : base(it, approve, note); }; })(decide);

  /* ---------- a direct discount / card percent waiting for approval (mig 20261222100000 «أنواع الجهات»): up to 30 % the financial manager, above it the
     general manager / super admin; same RPC as the contracts screen (contracting_entity_kinds_command approve / reject) ---------- */
  STUCK.entity_discount = 1; NO_AMOUNT.entity_discount = 1;
  EFFECT.entity_discount = 'عند الاعتماد يظهر الخصم للاستقبال في الفترة المكتوبة، والمريض يدفع كاش بعد الخصم من غير مطالبة على الجهة. الرفض (بسبب) يقفل الطلب.';
  title = (function (base) { return function (it) { return it.source === 'entity_discount' ? 'خصم جهة ' + (+it.percent) + '٪ — ' + (it.entity || '') : base(it); }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'entity_discount' ? 'd' : base(it); }; })(tone);
  subject = (function (base) { return function (it) { return it.source === 'entity_discount' ? [it.entity_type, ({ all: 'كل الخدمات', consultation: 'الكشف', other: 'باقي الخدمات' })[it.kind] + (it.excluded ? ' ماعدا ' + it.excluded : ''), 'من ' + (it.from || '') + (it.to ? ' لحد ' + it.to : '')].filter(Boolean).join(' · ') : base(it); }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return it.source === 'entity_discount' ? rpc('contracting_entity_kinds_command', { p_action: approve ? 'approve' : 'reject', p_payload: { term_id: it.id, note: note } }) : base(it, approve, note); }; })(decide);

  /* ---------- leave: the direct manager first, then HR (owner 2026-12-20 «الاتنين», mig 20261220080000) ---------- */
  STUCK.hr_leave_manager = 1; NO_AMOUNT.hr_leave_manager = 1;
  EFFECT.hr_leave_manager = 'أنت المدير المباشر للموظف. «اعتماد» = موافقتك، وبعدها يروح الطلب للموارد البشرية للاعتماد النهائي (والإجازة لا تُخصم من الرصيد إلا بعده). «رفض» = الطلب يتقفل مرفوضًا بسببك، والموارد البشرية تشوفه في ملف الموظف. سبب القرار إجباري في الحالتين.';
  title = (function (base) { return function (it) { return it.source === 'hr_leave_manager' ? 'إجازة ' + (HR_LEAVE[it.leave_type] || '') + ' — موافقة المدير المباشر — ' + (it.person || '') : base(it); }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'hr_leave_manager' ? 'v' : base(it); }; })(tone);
  subject = (function (base) { return function (it) {
    if (it.source === 'hr_leave_manager') return [it.department, hrDays(it), it.units != null ? money(it.units) + ' يوم' : ''].filter(Boolean).join(' · ');
    var t = base(it); return it.source === 'hr_request' && it.manager_waiting ? t + ' · لسه مستني موافقة المدير المباشر' : t; }; })(subject);
  decide = (function (base) { return function (it, approve, note) { return it.source === 'hr_leave_manager' ? rpc('hr_leave_manager', { p_action: approve ? 'approve' : 'reject', p: { id: it.id, note: note } }) : base(it, approve, note); }; })(decide);

  /* ---------- simple store transfers (mig 20261220110000, owner «موافق على التلاتة»): the approval row says when the approval sends the items at
     once; «وصلك نقل من …» → «استلم» opens the receive card (lazy inventory-store-transfer.js: «✓ استلمت» in one tap / «الكمية مختلفة» + reason); «تم
     استلام النقل» / «اتستلم بفرق» for the storekeeper of «من» → «تمام» (inventory_transfer_dismiss). No reason box for these two. ---------- */
  STUCK.inv_transfer_receive = 1; NO_AMOUNT.inv_transfer_receive = 1; NO_AMOUNT.inv_transfer_done = 1;
  EFFECT.inv_transfer_receive = 'افتح النقل وأكّد اللي وصل: «✓ استلمت» لو كله وصل، أو «الكمية مختلفة» واكتب الكمية والسبب. الرصيد يدخل مخزنك لحظة التأكيد.';
  EFFECT.inv_transfer_done = 'للعلم: مخزن «إلى» أكّد استلام النقل. «تمام» يشيل السطر من القايمة.';
  title = (function (base) { return function (it) {
    if (it.source === 'inv_transfer_receive') return 'وصلك نقل من ' + (it.from || '');
    if (it.source === 'inv_transfer_done') return (it.kind === 'discrepancy' ? 'اتستلم بفرق — ' : 'تم استلام النقل — ') + (it.from || '') + ' ← ' + (it.to || '');
    return base(it); }; })(title);
  tone = (function (base) { return function (it) { return it.source === 'inv_transfer_receive' || it.source === 'inv_transfer_done' ? 'd' : base(it); }; })(tone);
  subject = (function (base) { return function (it) {
    if (it.source === 'inv_transfer_receive') return [it.to ? 'إلى ' + it.to : '', it.items].filter(Boolean).join(' · ');
    if (it.source === 'inv_transfer_done') return [it.items, it.by ? 'استلم: ' + it.by : ''].filter(Boolean).join(' · ');
    var t = base(it);
    return it.source === 'inv_transfer' && it.final ? t + ' · موافقتك بتبعت الأصناف على طول' : t; }; })(subject);
  effect = (function (base) { return function (it) {
    if (it.source === 'inv_transfer' && it.final === true) return 'عند الموافقة تخرج الأصناف من مخزن «من» فورًا (الأقرب انتهاءً أولاً) وتبقى «في الطريق» لحد ما حد من مخزن «إلى» يأكد الاستلام. الرفض يقفل النقل كله ومفيش حاجة بتتحرك.';
    if (it.source === 'inv_transfer' && it.final === false) return 'دي الموافقة الأولى من اتنين (النقل بين فرعين مختلفين): بعد موافقتك يستنى الموافقة التانية من شخص تاني، وبعدها الأصناف تخرج على طول. الرفض يقفل النقل كله.';
    return base(it); }; })(effect);
  itemHtml = (function (base) { return function (it) {
    var h = base(it);
    if (it.source !== 'inv_transfer_receive' && it.source !== 'inv_transfer_done') return h;
    var btn = it.source === 'inv_transfer_receive' ? '<button type="button" class="btn tri-ok" data-tri-xfer="recv" data-tri-key="' + esc(key(it)) + '">استلم</button>'
      : '<button type="button" class="btn tri-ok" data-tri-xfer="seen" data-tri-key="' + esc(key(it)) + '">تمام</button>';
    return h.replace(/<button type="button" class="btn tri-no" data-tri-do="reject"[^>]*>[^<]*<\/button>/g, '').replace(/<button type="button" class="btn tri-ok" data-tri-do="approve"[^>]*>[^<]*<\/button>/, btn);
  }; })(itemHtml);
  function xferDone(it, msg) { state.hidden[key(it)] = Date.now(); paint(); if (w.SSMPDApprovalsBanner) w.SSMPDApprovalsBanner.tick(); decided('inbox', it.source); if (msg) toast(msg); load(true); }
  function xferWire(h) {
    h.querySelectorAll('[data-tri-xfer]').forEach(function (b) { b.onclick = function () {
      var it = find(b.getAttribute('data-tri-key')); if (!it) return;
      if (b.getAttribute('data-tri-xfer') === 'seen') {
        b.disabled = true;
        rpc('inventory_transfer_dismiss', { p_id: it.id }).then(function () { xferDone(it, 'تمام ✓'); }, function (e) { b.disabled = false; toast(e.message || 'حصل خطأ', true); });
        return;
      }
      var L = w.SSMPDLazy; if (!L) return toast('حدّث الصفحة', true);
      L.css('assets/css/inventory-store-transfer.css?v=h-1fe075ac3bdd');
      L.script(['assets/js/inventory/inventory-store-transfer.js?v=h-76eb33d772cb']).then(function () { w.SSMPDStoreTransfer.receive(it.id, { onDone: function () { xferDone(it, ''); } }); },
        function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
    }; });
  }
  wire = (function (base) { return function (h) { base(h); xferWire(h); }; })(wire);

  /* open shifts (read-only). Name + kind on the start side, the amount always on the end side of the first line (owner 2026-12-21:
     same place on every row). «قفل وردية موظف ساب الشغل» (owner 2026-12-21 «موافق ابنيه»): a super admin gets
     «🔒 قفل (موظف ساب الشغل)» on an EMPTY shift (expected 0) that is not theirs — the sheet is lazy (today-abandon-shift.js) */
  function canAbandon(s) { return roles().indexOf('super_admin') >= 0 && !s.mine && s.id && Number(s.expected || 0) === 0; }
  function openRow(s) {
    var ab = canAbandon(s);
    return '<div class="tri-item tri-ro tri-open' + (ab ? ' tri-abl' : '') + '" data-tri-open="' + esc(s.id || '') + '"><div class="tri-it tri-oit"><span class="tri-oname"><span class="tri-kind s">' + esc(s.register || 'خزنة') + '</span><b>وردية ' + esc(s.cashier || '') + '</b></span><span class="tri-amt">' + money(s.expected) + '</span></div><div class="tri-sub">مفتوحة من ' + esc(when(s.opened_at)) + ' · لسه ما اتسلمتش</div>' +
      (ab ? '<div class="tri-ab"><button type="button" class="btn" data-tri-abandon="' + esc(s.id) + '">🔒 قفل (موظف ساب الشغل)</button></div>' : '') + '</div>';
  }
  function abandonWire(h) {
    h.querySelectorAll('[data-tri-abandon]').forEach(function (b) { b.onclick = function () {
      var id = b.getAttribute('data-tri-abandon'), s = ((state.data && state.data.open_shifts) || []).filter(function (x) { return x.id === id; })[0];
      if (!s) return;
      var L = w.SSMPDLazy; if (!L) return toast('حدّث الصفحة', true);
      L.script(['assets/js/today/today-abandon-shift.js?v=h-6b701f8f44b0']).then(function () {
        w.SSMPDAbandonShift.open(s, { modal: modal, rpc: rpc, toast: toast, when: when, money: money,
          onDone: function () { state.data.open_shifts = (state.data.open_shifts || []).filter(function (x) { return x.id !== id; }); paint(); load(true); } });
      }, function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
    }; });
  }
  wire = (function (base) { return function (h) { base(h); abandonWire(h); mdpWire(h); pprWire(h); sopWire(h); }; })(wire);
  /* «رجوع فلوس المنصات»: the approver reads the figures and says the cash left the safe (lazy window) */
  function pprWire(h) {
    h.querySelectorAll('[data-tri-ppr]').forEach(function (b) { b.onclick = function () {
      var it = find(b.getAttribute('data-tri-ppr')), L = w.SSMPDLazy; if (!it) return; if (!L) return toast('حدّث الصفحة', true);
      L.css(['assets/css/platform-repair.css?v=h-c138379bb678']);
      L.script(['assets/js/finance/finance-platform-repair.js?v=h-6904250c11c8']).then(function () {
        w.SSMPDPlatformRepair.review(it, { onDone: function (ok) { state.hidden[key(it)] = Date.now(); paint(); decided('inbox', 'platform_repair'); toast(ok ? 'اتوافق عليها. حطّ الفلوس في ظرف المنصات.' : 'اترفض الطلب.'); load(true); }, onStale: function () { load(true); } });
      }, function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
    }; });
  }
  /* «رصيد افتتاحي للمخزون»: the approver opens the page itself (lazy); there is no quick approve on the row */
  function sopWire(h) {
    h.querySelectorAll('[data-tri-sop]').forEach(function (b) { b.onclick = function () {
      var it = find(b.getAttribute('data-tri-sop')), L = w.SSMPDLazy; if (!it) return; if (!L) return toast('حدّث الصفحة', true);
      L.css(['assets/css/stock-opening.css?v=h-d4a1d04b9ac1']);
      L.script(['assets/js/finance/finance-stock-opening.js?v=h-75e3a5da8a9a']).then(function () {
        w.SSMPDStockOpening.open({ onDone: function () { state.hidden[key(it)] = Date.now(); paint(); decided('inbox', 'stock_opening'); load(true); }, onStale: function () { load(true); } });
      }, function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
    }; });
  }
  function mdpWire(h) {
    h.querySelectorAll('[data-tri-mdp]').forEach(function (b) { b.onclick = function () {
      var id = b.getAttribute('data-tri-mdp'), L = w.SSMPDLazy; if (!L) return toast('حدّث الصفحة', true);
      L.script(['assets/js/finance/finance-month-depreciation.js?v=h-962f5f852178']).then(function () {
        w.SSMPDMonthDepreciation.review(id, function () { xferDone({ source: 'month_depreciation', id: id }); });
      }, function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
    }; });
  }

  /* ---------- render ---------- */
  function items(list, group) { return (list || []).map(function (x) { var o = Object.assign({}, x); o.group = group; return o; }).filter(function (x) { return !state.hidden[key(x)]; }); }
  function cases(it) { var D = w.SSMPDReviewDetails; return D && D.fullSlot ? D.fullSlot(it, { data: state.data }) : D && D.casesSlot ? D.casesSlot(it) : ''; }
  function itemHtml(it) {
    var k = key(it), acts;
    /* P4 blind receipt (owner «موافق» 2026-12-18; server #1571 marks each handover to the holder's main blind_receipt): no amount,
       «عُدّ واستلم» + «استلمت 0», and NO «رفض» (owner order 2026-12-18, hidden not deleted — the old path stays when the flag is absent) */
    if (it.group === 'handover' && it.blind_receipt === true) acts = it.mine ? '<span class="tri-mine">تسليمك — لازم حد تاني يستلمه</span>' : '<button type="button" class="btn tri-ok" data-tri-do="approve" data-tri-key="' + esc(k) + '" data-tri-blind>عُدّ واستلم</button><button type="button" class="btn" data-tri-do="zero" data-tri-key="' + esc(k) + '" data-tri-blind-zero>استلمت 0</button>';
    else if (it.group === 'shift') acts = it.mine ? '<span class="tri-mine">ورديتك — لازم حد تاني يستلمها</span>' : '<button type="button" class="btn tri-ok" data-tri-do="approve" data-tri-key="' + esc(k) + '">استلام</button>';
    else if (it.source === 'pharmacy' && it.money_pending && !it.mine && !financeReviewer()) acts = '<span class="tri-mine" data-tri-finance-only>اعتماد الصرف للمدير المالي أو الإدارة بس</span>';
    else if (it.source === 'rx_request' && MONEY_KINDS.indexOf(it.kind) >= 0 && !financeReviewer()) acts = '<span class="tri-mine" data-tri-finance-only>للمدير المالي أو الإدارة بس</span>';
    // 20261206620000: a deposit from the intermediate treasury is confirmed only by the FM / GM / owner (server can_confirm)
    else if (it.source === 'instapay_deposit' && !it.mine && it.can_confirm === false) acts = '<span class="tri-mine" data-tri-manager-only>توريد الخزينة الوسيطة — يأكده المدير المالي أو المدير العام أو المالك</span>';
    /* «في غلطة» (mig 20261209300000): «افتح وعدّل» opens the accounts' own «تعديل» window for this report.
       Owner 2026-12-11 («عايز اوبشن فيها رفض الطلب … زرار التفاصيل متكرر … شيل واحد منهم وخليه رفض»): the second «تفاصيل» (it toggled the
       same details as the one below) is now «رفض» — the same decision window (mandatory reason) → the accounts' EXISTING «مفيش غلطة» close. */
    else if (it.source === 'error_report') acts = it.mine ? '<span class="tri-mine">بلاغك — لازم حد تاني يعدّله</span>' : '<button type="button" class="btn tri-ok" data-tri-report="' + esc(it.id) + '">افتح وعدّل</button>' +
      '<button type="button" class="btn tri-no" data-tri-do="reject" data-tri-key="' + esc(k) + '">رفض</button>';
    /* the cash shift of this request already ended (orphaned before 20261218270000): approval would be refused — only «رفض» (rule 9) */
    else if (STUCK[it.source] && it.approve_blocked && !it.mine) acts = '<span class="tri-mine" data-tri-blocked>' + esc(it.approve_blocked) + '</span>' +
      '<button type="button" class="btn tri-no" data-tri-do="reject" data-tri-key="' + esc(k) + '">رفض</button>';
    /* a colleague who took this refund onto their own drawer never decides it (owner 2026-12-23, mig 20261223230000; the server refuses too) */
    else if (crVoid(it) && it.refund_payer_me && !it.mine) acts = '<span class="tri-mine" data-tri-payer>هتدفعها من درجك — لازم حد تاني يعتمدها</span>';
    /* «إلغاء واسترداد» of a performed service whose cashier closed the shift: approving would be refused — only «رفض» (rule 9) */
    else if (crVoid(it) && it.refund_blocked && !it.mine) acts = '<span class="tri-mine" data-tri-blocked>' + esc(it.refund_blocked) + '</span>' +
      '<button type="button" class="btn tri-no" data-tri-do="reject" data-tri-key="' + esc(k) + '">رفض</button>';
    else if (it.source === 'cancel_refund') acts = it.mine ? '<span class="tri-mine">عمليتك — يراجعها غيرك</span>' : '<button type="button" class="btn tri-ok" data-tri-do="approve" data-tri-key="' + esc(k) + '" data-tri-cr-reviewed>راجعت</button>';
    else if (it.source === 'arrival_void' && it.status === 'done') acts = it.mine ? '<span class="tri-mine">عمليتك — يراجعها غيرك</span>' : '<button type="button" class="btn tri-ok" data-tri-do="approve" data-tri-key="' + esc(k) + '" data-tri-av-reviewed>راجعت</button>';
    else if (sfDone(it)) acts = (it.mine ? '<span class="tri-mine">تصليحك — يراجعه غيرك</span>' : '<button type="button" class="btn tri-ok" data-tri-sf-reviewed="' + esc(k) + '">راجعت</button>') +
      (it.detail && it.detail.proof ? '<button type="button" class="btn" data-tri-proof="' + esc(it.detail.proof) + '">شوف صورة التحويل</button>' : '');
    else if (it.source === 'month_depreciation') acts = it.mine ? '<span class="tri-mine">طلبك — لازم حد تاني يعتمده</span>' : '<button type="button" class="btn tri-ok" data-tri-mdp="' + esc(it.id) + '">افتح وراجع</button>';
    else if (it.source === 'stock_opening') acts = it.mine ? '<span class="tri-mine">طلبك — لازم حد تاني يوافق</span>' : '<button type="button" class="btn tri-ok" data-tri-sop="' + esc(k) + '">افتح وراجع</button>';
    else if (it.source === 'platform_repair') acts = it.mine ? '<span class="tri-mine">لازم حد تاني يوافق</span>' : '<button type="button" class="btn tri-ok" data-tri-ppr="' + esc(k) + '">افتح وراجع</button>';
    else if (it.source === 'late_handover') acts = '<span class="tri-mine" data-tri-late>للمتابعة — يستلمه المستلِم بالعدّ من شاشته</span>';
    else if (it.source === 'cash_case' && it.todo === 'settle' && !it.platform && !it.mine && it.owner_refused && it.owner_refused.me) acts = '<span class="tri-mine" data-tri-owner>سبق أن رفضت هذه التسوية — يطلبها شخص آخر وتعتمدها أنت</span>';
    else if (it.source === 'cash_case') acts = it.mine ? '<span class="tri-mine">فرق ورديتك — لازم حد تاني ' + (it.todo === 'settle' ? 'يطلب تسويته' : 'يقرّر') + '</span>' : '<button type="button" class="btn tri-ok" data-tri-case="' + esc(k) + '">' + (it.todo === 'settle' ? 'اطلب التسوية' : 'قرّر') + '</button>';
    else acts = (it.mine ? '<span class="tri-mine">' + (it.source === 'rx_cross_payment' ? 'تحصيلك — لازم حد تاني يراجعه' : 'طلبك — لازم حد تاني يعتمده') + '</span>' : '<button type="button" class="btn tri-ok" data-tri-do="approve" data-tri-key="' + esc(k) + '">' + verbOf(it, true) + '</button><button type="button" class="btn tri-no" data-tri-do="reject" data-tri-key="' + esc(k) + '">' + verbOf(it, false) + '</button>');
    acts += '<button type="button" class="btn" data-tri-details="' + esc(k) + '" aria-expanded="' + (state.open[k] ? 'true' : 'false') + '">تفاصيل</button>';
    var head, sub, why = '';
    if (it.group === 'shift') {
      var diff = Number(it.difference || 0);
      head = '<span class="tri-kind s">' + esc(it.register || 'خزنة') + '</span><b>وردية ' + esc(it.cashier || '') + '</b><span class="tri-amt">' + money(it.counted) + '</span>';
      sub = 'قفلت ' + esc(when(it.closed_at)) + ' · المعدود ' + money(it.counted) + ' · المتوقع ' + money(it.expected) + (diff ? ' · <span class="' + (diff < 0 ? 'tri-neg' : 'tri-pos') + '">' + (diff < 0 ? 'عجز ' : 'زيادة ') + money(Math.abs(diff)) + '</span>' : ' · مظبوط ✓');
    } else if (it.group === 'handover') {
      head = '<span class="tri-kind s">تسليم للرئيسية</span><b>' + esc(it.by || '') + '</b>' + (it.blind_receipt === true ? '' : '<span class="tri-amt">' + money(it.amount) + '</span>');
      sub = esc(when(it.at)) + (it.reason ? ' · ' + esc(it.reason) : '') + lateTag(it);
    } else {
      if (it.source === 'cash_case') head = '<span class="tri-kind s">' + esc(it.register || 'خزنة') + '</span><b>' + esc(title(it)) + '</b><span class="tri-amt"><bdi dir="ltr" class="' + (Number(it.difference) < 0 ? 'tri-neg' : 'tri-pos') + '">' + (Number(it.difference) < 0 ? '-' : '+') + money(Math.abs(Number(it.difference || it.amount || 0))) + '</bdi></span>';
      else head = '<span class="tri-kind ' + tone(it) + '">' + esc(title(it)) + '</span><b>' + esc(subject(it)) + '</b>' + (noAmount(it) ? '' : '<span class="tri-amt">' + money(it.amount) + '</span>');
      /* owner 2026-12-23: a decided case never asks for a decision again — it says «محتاجة تسوية» with the decision that was taken */
      sub = it.source === 'cash_case' && it.todo === 'settle' ? '<span data-tri-decided><b>محتاجة تسوية</b> · اتقرر قبل كده: ' + esc(CASE_DECISION[it.decision] || 'صدر قرار') + (it.decision_note ? ' — «' + esc(it.decision_note) + '»' : '') + (it.decided_by ? ' · ' + esc(it.decided_by) : '') + (it.decided_at ? ' · ' + esc(when(it.decided_at)) : '') + '</span>'
        : it.source === 'month_depreciation' ? (Number(it.count) === 1 ? 'أصل واحد' : Number(it.count) === 2 ? 'أصلين' : esc(it.count) + (it.count % 100 >= 3 && it.count % 100 <= 10 ? ' أصول' : ' أصل')) + (it.approve_blocked ? ' · <span class="tri-neg">فيه أصل اتغيّر بعد الإرسال</span>' : '') : '';
      why = '<div class="tri-why">' + (it.reason ? '«' + esc(it.reason) + '» — ' : '') + esc(it.by || '') + (it.at ? ' · ' + esc(when(it.at)) : '') + '</div>';
    }
    /* owner 2026-12-11 «لما ادوس تفاصيل يظهر لي تفاصيل الحالات اللي هيتعمل لها صرف»: a desk payout also lists its cases + the doctor's % (today-review-details.js) */
    var details = state.open[k] ? '<div class="tri-details">' + esc(effect(it)) + (it.source === 'instapay_deposit' && it.proof_path ? ' <button type="button" class="btn tri-sm" data-tri-proof="' + esc(it.proof_path) + '">شوف صورة التحويل</button>' + (it.reason ? '<br>السبب: ' + esc(it.reason) : '') : '') + (it.spend_approval && it.receipt && it.receipt !== 'no-receipt' ? ' <button type="button" class="btn tri-sm" data-tri-receipt="' + esc(it.receipt) + '">شوف الإيصال</button>' : '') + (it.group === 'shift' && it.rpc === 'clinic_reception_command' ? ' (وردية استقبال)' : '') + (it.source === 'asset_classification' ? assetDetails(it) : '') + '</div>' + cases(it) : '';
    return '<div class="tri-item" data-tri-item="' + esc(k) + '"><div class="tri-it">' + head + '</div>' + (sub ? '<div class="tri-sub">' + sub + '</div>' : '') + why + details + '<div class="tri-acts">' + acts + '</div></div>';
  }
  /* Owner 2026-11-30 («الورديات يا عم، طويلة»): each waiting shift is ONE short line «وردية مازن · قفلت 29 نوفمبر 16:34 · 1,000 ✓» with a
     small «استلام» (same dialog + RPC as before; no «استلام الكل» — money is received one by one). Tapping the line shows counted /
     expected / difference and what happens. Shifts with a difference or older than 24 h come first, then the oldest; 4 shown, then
     «عرض الكل (N)», with a name search when there are more than 9. The register is written once (or as small headings when several). */
  /* Owner 2026-11-30 («عايز الورديات زرار برضه لما احب اشوف التفاصيل ادوس عليه يفتحهالي»): every long group inside «💰 الخزن» is ONE closed
     button with its count (orange + «⚠ N» when something needs attention); the main treasury card stays visible. Open/closed per user. */
  function grpOpen(g) { try { return w.localStorage.getItem(foldKey() + '.' + g) === '1'; } catch (_) { return !!state['grp_' + g]; } }
  function grpSet(g, on) { state['grp_' + g] = on; try { w.localStorage.setItem(foldKey() + '.' + g, on ? '1' : '0'); } catch (_) {} }
  function grpHtml(g, label, n, urg, inner) {
    var on = grpOpen(g);
    return '<section class="tri-card tri-grp' + (urg ? ' is-urgent' : '') + (on ? ' is-open' : '') + '" data-tri-grp-sec="' + g + '"><button type="button" class="tri-grp-bar" data-tri-grp="' + g + '" aria-expanded="' + on + '"><h3>' + label + '</h3>' +
      (n ? '<span class="tri-cnt">' + n + '</span>' : '') + (urg ? '<span class="tri-fold-urgent">⚠ ' + urg + '</span>' : '') + '<span class="tri-fold-caret" aria-hidden="true">' + (on ? '▴' : '▾') + '</span></button>' +
      '<div class="tri-grp-body"' + (on ? '' : ' hidden') + '>' + inner + '</div></section>';
  }
  function shiftFlag(it) { return Number(it.difference || 0) !== 0 || old(it.closed_at); }
  function shiftRow(it, showReg) {
    var k = key(it), diff = Number(it.difference || 0), open = !!state.open[k];
    var tail = diff ? '<span class="' + (diff < 0 ? 'tri-neg' : 'tri-pos') + '">' + (diff < 0 ? 'عجز ' : 'زيادة ') + money(Math.abs(diff)) + '</span>' : '<span class="tri-okmark">✓</span>';
    var act = it.mine ? '<span class="tri-mine">ورديتك — لازم حد تاني يستلمها</span>' : '<button type="button" class="btn tri-ok tri-sm" data-tri-do="approve" data-tri-key="' + esc(k) + '">استلام</button>';
    var det = open ? '<div class="tri-details">' + (showReg ? esc(it.register || 'خزنة') + ' · ' : '') + 'المعدود ' + money(it.counted) + ' · المتوقع ' + money(it.expected) + (diff ? ' · ' + tail : ' · مظبوط ✓') + '<br>' + esc(effect(it)) + (it.rpc === 'clinic_reception_command' ? ' (وردية استقبال)' : '') + '</div>' : '';
    return '<div class="tri-row' + (shiftFlag(it) ? ' is-flag' : '') + '" data-tri-item="' + esc(k) + '" data-tri-name="' + esc((it.cashier || '') + ' ' + (it.register || '')) + '">' +
      '<button type="button" class="tri-row-main" data-tri-details="' + esc(k) + '" aria-expanded="' + open + '"><b>وردية ' + esc(it.cashier || '') + '</b><span class="tri-row-when">قفلت ' + esc(when(it.closed_at)) + (old(it.closed_at) ? ' <span class="tri-neg">· أكتر من يوم</span>' : '') + '</span><span class="tri-row-amt">' + money(it.counted) + ' ' + tail + '</span></button>' + act + det + '</div>';
  }
  function shiftsHtml(shifts) {
    var list = shifts.slice().sort(function (a, b) { var fa = shiftFlag(a) ? 0 : 1, fb = shiftFlag(b) ? 0 : 1; if (fa !== fb) return fa - fb; return new Date(a.closed_at || 0) - new Date(b.closed_at || 0); });
    var regs = []; list.forEach(function (x) { var r = x.register || 'خزنة'; if (regs.indexOf(r) < 0) regs.push(r); });
    var many = regs.length > 1, out = '', i = 0;
    if (!many && list.length) out += '<div class="tri-reg">' + esc(regs[0]) + '</div>';
    (many ? regs : [null]).forEach(function (r) {
      var part = list.filter(function (x) { return r == null || (x.register || 'خزنة') === r; });
      if (many) out += '<div class="tri-reg">' + esc(r) + '</div>';
      out += part.map(function (x) { var row = shiftRow(x, many); if (i++ >= 4 && !state.allShifts) row = row.replace('class="tri-row', 'hidden class="tri-row'); return row; }).join('');
    });
    var tools = '';
    if (list.length > 4) tools += '<button type="button" class="btn tri-sm" data-tri-all aria-expanded="' + !!state.allShifts + '">' + (state.allShifts ? 'اعرض أول 4 بس' : 'عرض الكل (' + list.length + ')') + '</button>';
    if (list.length > 9) tools += '<input type="search" class="tri-q" data-tri-q placeholder="دوّر باسم الموظف" aria-label="دوّر باسم الموظف">';
    return out + (tools ? '<div class="tri-more">' + tools + '</div>' : '');
  }
  function treasuryHtml(t) {
    if (!t || !t.configured) return '';
    var c = t.count || {}, lc = c.last_count, sh = t.shift;
    var last = lc ? 'آخر جرد: ' + esc(when(lc.at)) + ' — ' + (Number(lc.difference || 0) === 0 ? 'مظبوط ✓' : (Number(lc.difference) < 0 ? 'عجز ' : 'زيادة ') + money(Math.abs(lc.difference))) : 'لسه ما اتعملش جرد';
    return '<section class="tri-card" data-tri-treasury><div class="tri-ch"><h3>الخزينة الرئيسية</h3>' + (sh && sh.custodian ? '<span class="tri-muted">مع: ' + esc(sh.custodian) + '</span>' : '') + '</div>' +
      '<div class="tri-tre"><div><div class="tri-big">' + money(t.balance) + '</div><div class="tri-muted">الرصيد دلوقتي (جنيه)</div></div>' +
      '<button type="button" class="btn btn-primary" data-tri-count>جرد الخزينة الرئيسية</button></div><div class="tri-muted">' + last + '</div></section>';
  }
  /* Finance 4 review of «تبديل خدمة بعد التنفيذ» (mig 20261214140000): a swap that is approved («اتعتمد») or whose visit was re-opened
     but whose new service is NOT executed yet shows here read-only (no amount, no decision) so a re-opened visit never stays open
     silently. It leaves the list by itself once the reception executes the new service. */
  function swapsOpenHtml(list) {
    list = list || []; if (!list.length) return '';
    var urg = list.filter(function (x) { return old(x.since); }).length;
    return grpHtml('swaps', 'تبديلات مستنية تنفيذ', list.length, urg, '<div data-tri-swaps>' + list.map(function (x) {
      return '<div class="tri-item tri-ro" data-tri-swap="' + esc(x.id) + '"><div class="tri-it"><span class="tri-kind s">تبديل خدمة</span><b>' + esc(x.patient || '') + (x.file_no ? ' · ' + esc(x.file_no) : '') + '</b></div>' +
        '<div class="tri-sub">' + esc(x.old_service || '') + ' ← ' + esc(x.new_service || '') + ' · ' + (x.status === 'reopened' ? 'الزيارة مفتوحة من ' : 'اتعتمد من ') + esc(when(x.since)) +
        (old(x.since) ? ' <span class="tri-neg">· أكتر من يوم</span>' : '') + ' · الاستقبال لازم ينفّذ الخدمة الجديدة' + (x.created_by ? ' (طلب ' + esc(x.created_by) + ')' : '') + '</div></div>';
    }).join('') + '</div>');
  }
  /* «خدمة اتاخدت ونُسيت» (mig 20261215540000): approved / re-opened but not executed yet — read-only, no amount, no button; it leaves the
     list by itself once the reception executes the service. */
  function lateAddsOpenHtml(list) {
    list = list || []; if (!list.length) return '';
    var urg = list.filter(function (x) { return old(x.since); }).length;
    return grpHtml('lateadds', 'خدمات منسية مستنية تنفيذ', list.length, urg, '<div data-tri-lateadds>' + list.map(function (x) {
      return '<div class="tri-item tri-ro" data-tri-lateadd="' + esc(x.id) + '"><div class="tri-it"><span class="tri-kind s">خدمة منسية</span><b>' + esc(x.patient || '') + (x.file_no ? ' · ' + esc(x.file_no) : '') + '</b></div>' +
        '<div class="tri-sub">' + esc(x.service || '') + (Number(x.qty) > 1 ? ' × ' + esc(x.qty) : '') + ' · ' + (x.status === 'reopened' ? 'الزيارة مفتوحة من ' : 'اتعتمد من ') + esc(when(x.since)) +
        (old(x.since) ? ' <span class="tri-neg">· أكتر من يوم</span>' : '') + ' · الاستقبال لازم يضيفها وينفّذها' + (x.created_by ? ' (طلب ' + esc(x.created_by) + ')' : '') + '</div></div>';
    }).join('') + '</div>');
  }
  function html() {
    var v = state.data;
    if (!v || !v.visible) return '';
    var shifts = items(v.shifts, 'shift'), hand = items(v.handovers, 'handover'), reqs = items(v.requests, 'request');
    var openS = (v.open_shifts || []);
    var nShift = shifts.filter(function (x) { return !x.mine; }).length + hand.filter(function (x) { return !x.mine; }).length;
    var nReq = reqs.filter(function (x) { return !x.mine; }).length;
    var out = treasuryHtml(v.treasury);
    if (shifts.length || hand.length || openS.length) {
      var shUrg = shifts.concat(hand).filter(function (x) { return !x.mine && (Number(x.difference || 0) !== 0 || x.late === true || old(x.closed_at || x.at)); }).length;
      out += grpHtml('shifts', 'ورديات مستنية استلام', nShift, shUrg, '<div data-tri-shifts>' + shiftsHtml(shifts) + hand.map(itemHtml).join('') +
        openS.map(openRow).join('') + '</div>');
    }
    if (reqs.length) out += grpHtml('requests', 'طلبات مستنية موافقة', nReq, 0, chipsHtml(reqs) + '<div data-tri-requests>' + reqs.filter(function (x) { var c = state.chip || 'all'; return c === 'all' || chipOf(x) === c; }).map(itemHtml).join('') + '</div>');
    out += swapsOpenHtml(v.swaps_open);
    out += lateAddsOpenHtml(v.late_adds_open);
    if (!nShift && !nReq && v.can_review) out += '<div class="tri-empty" data-tri-empty>مفيش حاجة مستنياك ✓</div>';
    return out;
  }
  function total() {
    var v = state.data; if (!v || !v.visible) return 0;
    return items(v.shifts, 'shift').concat(items(v.handovers, 'handover'), items(v.requests, 'request')).filter(function (x) { return !x.mine; }).length;
  }
  function all() { var v = state.data || {}; return items(v.shifts, 'shift').concat(items(v.handovers, 'handover'), items(v.requests, 'request')); }
  function find(k) { return all().filter(function (x) { return key(x) === k; })[0]; }

  function host(create) {
    var r = root(); if (!r) return null;
    var h = r.querySelector('[data-review-inbox]'); if (h || !create) return h;
    h = d.createElement('div'); h.className = 'tri'; h.setAttribute('data-review-inbox', ''); h.setAttribute('dir', 'rtl');
    /* Owner 2026-11-30 («اقفلي الخزن دي كلها في زرار انا اللي افتحه… ماتخليش الخزن تفصل بين هيدر تشغيل اليوم والتايم لاين»):
       everything lives in one fold «💰 الخزن» BELOW the timeline, closed by default (remembered per user), opened from the bar
       itself or from the small «💰 الخزن» chip in the header. Nothing inside changed. */
    var fold = d.createElement('section'); fold.className = 'tri-fold'; fold.setAttribute('data-tri-fold', ''); fold.setAttribute('dir', 'rtl');
    fold.innerHTML = '<button type="button" class="tri-fold-bar" data-tri-fold-toggle aria-expanded="false"></button>';
    fold.appendChild(h);
    var slot = r.querySelector('[data-review-inbox-host]'), lay = r.querySelector('.journey-layout'), top = r.querySelector('.journey-top');
    if (slot) slot.appendChild(fold); else if (lay && lay.parentNode === r) r.insertBefore(fold, lay.nextSibling); else if (top && top.parentNode === r) r.insertBefore(fold, top.nextSibling); else r.appendChild(fold);
    fold.querySelector('[data-tri-fold-toggle]').onclick = function () { setOpen(!isOpen(), true); };
    return h;
  }
  function paint() {
    badge();
    if (!eligible()) return;
    var h = host(!!(state.data && state.data.visible)); if (!h) return;
    var markup = html();
    foldPaint(h, markup);
    if (h.__tri === markup) return; h.__tri = markup; h.innerHTML = markup; wire(h);
  }
  /* ---------- the fold «💰 الخزن» + the header chip (owner 2026-11-30) ---------- */
  function foldKey() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return 'ssmpd.triFold.' + (a && a.id || 'me'); }
  var openNow = null;
  function isOpen() { if (openNow == null) { try { openNow = w.localStorage.getItem(foldKey()) === '1'; } catch (_) { openNow = false; } } return openNow; }
  function setOpen(on, remember) {
    openNow = !!on; if (remember) { try { w.localStorage.setItem(foldKey(), on ? '1' : '0'); } catch (_) {} }
    var h = host(false); if (h) foldPaint(h, h.__tri != null ? h.__tri : html());
  }
  function old(v) { var t = v ? new Date(v).getTime() : NaN; return !isNaN(t) && Date.now() - t > 24 * 3600 * 1000; }
  function summary() {
    var v = state.data || {}, sh = items(v.shifts, 'shift').concat(items(v.handovers, 'handover')), rq = items(v.requests, 'request');
    var nShift = sh.filter(function (x) { return !x.mine; }).length, nReq = rq.filter(function (x) { return !x.mine; }).length;
    var lc = v.treasury && v.treasury.count && v.treasury.count.last_count;
    var urgent = sh.filter(function (x) { return !x.mine && (Number(x.difference || 0) !== 0 || old(x.closed_at || x.at)); }).length + (lc && Number(lc.difference || 0) !== 0 ? 1 : 0);
    return { tre: v.treasury && v.treasury.configured !== false && v.treasury.balance != null ? v.treasury.balance : null, nShift: nShift, nReq: nReq, open: (v.open_shifts || []).length, urgent: urgent };
  }
  function foldPaint(h, markup) {
    var fold = h.parentNode && h.parentNode.matches && h.parentNode.matches('[data-tri-fold]') ? h.parentNode : null;
    var on = isOpen(), s = summary(), parts = [];
    if (s.tre != null) parts.push('الرئيسية ' + money(s.tre));
    if (s.nShift) parts.push(s.nShift + ' مستنية استلام'); else if (s.open) parts.push(s.open + ' وردية مفتوحة');
    if (s.nReq) parts.push(s.nReq + ' ' + (s.nReq === 1 ? 'طلب' : 'طلبات'));
    h.hidden = !markup || (fold ? !on : false);
    if (fold) {
      fold.hidden = !markup; fold.classList.toggle('is-open', on); fold.classList.toggle('is-urgent', !!s.urgent);
      var bar = fold.querySelector('[data-tri-fold-toggle]');
      var txt = '<span class="tri-fold-ic" aria-hidden="true">💰</span><b>الخزن</b>' + parts.map(function (x) { return '<span class="tri-fold-part">' + esc(x) + '</span>'; }).join('') +
        (s.urgent ? '<span class="tri-fold-urgent">⚠ ' + s.urgent + ' محتاج انتباه</span>' : '') + '<span class="tri-fold-caret" aria-hidden="true">' + (on ? '▴' : '▾') + '</span>';
      if (bar.__t !== txt) { bar.__t = txt; bar.innerHTML = txt; }
      bar.setAttribute('aria-expanded', String(on)); bar.setAttribute('aria-label', (on ? 'اقفل' : 'افتح') + ' الخزن');
    }
    chip(markup ? s : null);
  }
  function chip(s) {
    var r = root(), row = r && r.querySelector('.journey-top-row'); if (!row) return;
    var c = row.querySelector('[data-tri-chip]');
    if (!s) { if (c) c.remove(); return; }
    if (!c) {
      c = d.createElement('button'); c.type = 'button'; c.className = 'tri-chip'; c.setAttribute('data-tri-chip', '');
      var gap = row.querySelector('.journey-top-gap'); if (gap && gap.nextSibling) row.insertBefore(c, gap.nextSibling); else row.appendChild(c);
      c.onclick = function () { setOpen(true, true); var f = r.querySelector('[data-tri-fold]'); if (f) scrollToEl(f); };
    }
    var n = s.nShift + s.nReq, html2 = '<span aria-hidden="true">💰</span><span class="tri-chip-tx">الخزن</span>' + (n ? '<b>' + n + '</b>' : '');
    if (c.__t !== html2) { c.__t = html2; c.innerHTML = html2; }
    c.classList.toggle('is-urgent', !!s.urgent);
    c.title = 'الخزن' + (n ? ' — ' + n + ' مستنية موافقتك' : '') + (s.urgent ? ' — فيه ' + s.urgent + ' محتاج انتباه' : '');
    c.setAttribute('aria-label', c.title);
  }
  function scrollToEl(el) {
    var r = root(), top = r && r.querySelector('.journey-top'), bar = d.querySelector('.topbar'), off = (top && getComputedStyle(top).position === 'sticky' ? top.getBoundingClientRect().height : 0) + (bar ? bar.getBoundingClientRect().height : 0) + 8;
    try { w.scrollTo({ top: Math.max(0, el.getBoundingClientRect().top + (w.pageYOffset || 0) - off), behavior: reduced() ? 'auto' : 'smooth' }); } catch (_) { if (el.scrollIntoView) el.scrollIntoView(); }
  }
  function badge() {
    var btn = d.querySelector('#tabs-bar [data-tab="reception_services"], .tab-btn[data-tab="reception_services"]'); if (!btn) return;
    var b = btn.querySelector('[data-tri-badge]'), n = eligible() ? total() : 0;
    if (!n) { if (b) b.remove(); return; }
    if (!b) { b = d.createElement('span'); b.className = 'tri-badge'; b.setAttribute('data-tri-badge', ''); btn.appendChild(b); }
    if (b.textContent !== String(n)) { b.textContent = String(n); b.title = n + ' حاجة مستنية موافقتك'; }
  }

  /* Owner 2026-11-22 («لما يفتح التاب يروح علي المكان اللي عنه الإشعارات أوتوماتيك، لغاية ما نظبط الشكل»): a reviewer who opens
     «الاستقبال والخدمات» while something waits lands on «تشغيل اليوم» and the page scrolls to «اللي مستنيك». */
  var jump = 0;
  function reduced() { try { return w.matchMedia('(prefers-reduced-motion: reduce)').matches; } catch (_) { return false; } }
  function goInbox() {
    if (!jump || Date.now() - jump > 15000) { jump = 0; return; }
    var r = root();
    if (!r) { var s = d.querySelector('[data-rx-section="journey"]'); if (s && !s.__triJump) { s.__triJump = true; s.click(); } setTimeout(goInbox, 200); return; }
    var h = r.querySelector('[data-review-inbox]'); if (h && h.innerHTML && !isOpen()) setOpen(true, false);
    if (!h || h.hidden || !h.innerHTML) { setTimeout(goInbox, 200); return; }
    jump = 0;
    var top = r.querySelector('.journey-top'), bar = d.querySelector('.topbar'), off = (top && getComputedStyle(top).position === 'sticky' ? top.getBoundingClientRect().height : 0) + (bar ? bar.getBoundingClientRect().height : 0) + 8;
    try { w.scrollTo({ top: Math.max(0, h.getBoundingClientRect().top + (w.pageYOffset || 0) - off), behavior: reduced() ? 'auto' : 'smooth' }); } catch (_) { h.scrollIntoView(); }
    h.classList.add('tri-flash'); setTimeout(function () { h.classList.remove('tri-flash'); }, 2200);
  }
  d.addEventListener('click', function (e) {
    var t = e.target && e.target.closest && e.target.closest('#tabs-bar [data-tab="reception_services"], .tab-btn[data-tab="reception_services"]');
    if (!t || !eligible() || !total()) return;
    jump = Date.now(); d.querySelectorAll('[data-rx-section="journey"]').forEach(function (s) { s.__triJump = false; }); setTimeout(goInbox, 60);
  }, true);

  /* ---------- actions ---------- */
  function wire(h) {
    h.querySelectorAll('[data-tri-details]').forEach(function (b) { b.onclick = function () { var k = b.getAttribute('data-tri-details'); state.open[k] = !state.open[k]; h.__tri = null; paint(); }; });
    h.querySelectorAll('[data-tri-receipt]').forEach(function (b) { b.onclick = function () { var c = client(); if (!c || !c.storage) return; Promise.resolve(c.storage.from('shift-expense-receipts').createSignedUrl(b.getAttribute('data-tri-receipt'), 300)).then(function (r) { if (r && r.error) throw r.error; w.open(r.data.signedUrl, '_blank', 'noopener'); }).catch(function (e) { toast((e && e.message) || 'تعذر فتح الإيصال', true); }); }; });
    h.querySelectorAll('[data-tri-proof]').forEach(function (b) { b.onclick = function () { if (window.SSMPDPaymentProof && window.SSMPDPaymentProof.open) window.SSMPDPaymentProof.open(b.getAttribute('data-tri-proof')); }; });
    /* one press, as in the approved picture: nothing changes, so no reason is asked */
    h.querySelectorAll('[data-tri-sf-reviewed]').forEach(function (b) { b.onclick = function () {
      var it = find(b.getAttribute('data-tri-sf-reviewed')); if (!it) return; b.disabled = true;
      decide(it, true, '').then(function () { state.hidden[key(it)] = Date.now(); paint(); decided('inbox', it.source); toast('اتسجل إنك راجعت ✓'); load(true); }, function (e) { b.disabled = false; toast(e.message || 'حصل خطأ', 'error'); });
    }; });
    h.querySelectorAll('[data-tri-do]').forEach(function (b) { b.onclick = function () { var it = find(b.getAttribute('data-tri-key')); if (it) dialog(it, b.getAttribute('data-tri-do') === 'approve'); }; });
    var c = h.querySelector('[data-tri-count]'); if (c) c.onclick = countDialog;
    h.querySelectorAll('[data-tri-grp]').forEach(function (b) { b.onclick = function () { var g = b.getAttribute('data-tri-grp'); grpSet(g, !grpOpen(g)); h.__tri = null; paint(); }; });
    h.querySelectorAll('[data-tri-chip]').forEach(function (b) { b.onclick = function () { state.chip = b.getAttribute('data-tri-chip'); h.__tri = null; paint(); }; });
    h.querySelectorAll('[data-tri-case]').forEach(function (b) { b.onclick = function () { var it = find(b.getAttribute('data-tri-case')); if (it) caseSheet(it); }; });
    var all = h.querySelector('[data-tri-all]'); if (all) all.onclick = function () { state.allShifts = !state.allShifts; h.__tri = null; paint(); };
    var q = h.querySelector('[data-tri-q]'); if (q) q.oninput = function () {
      var f = w.SSMPDSelectSearch && w.SSMPDSelectSearch.norm, nz = function (v) { return f ? f(v) : String(v || '').toLowerCase(); }, t = nz(q.value).trim();
      h.querySelectorAll('[data-tri-shifts] .tri-row').forEach(function (r, i) { r.hidden = t ? nz(r.getAttribute('data-tri-name')).indexOf(t) < 0 : (i >= 4 && !state.allShifts); });
    };
  }
  function modal(inner) {
    var m = d.createElement('div'); m.className = 'tri-modal'; m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('dir', 'rtl');
    m.innerHTML = '<div class="tri-box">' + inner + '</div>';
    m.addEventListener('click', function (e) { if (e.target === m) m.remove(); });
    d.body.appendChild(m); return m;
  }
  /* P4: the blind count for a handover to the main (shared sheet in finance-handover-inbox.js, lazy); «استلمت 0» = counted 0 at once */
  function blindReceive(it, counted, note) {
    return rpc('clinic_finance_treasury_command', { p_action: 'transfer_review', p_payload: { id: it.id, approve: true, counted: counted, note: note || '' }, p_token: uuid() })
      .then(function () { state.hidden[key(it)] = Date.now(); paint(); decided('inbox', 'handover'); toast('تم تسجيل الاستلام — شكرًا.'); load(true); });
  }
  function blindDialog(it, zero) {
    if (zero) return blindReceive(it, 0, '').catch(function (e) { toast(e.message || 'حصل خطأ', true); if (e.hint === 'open_main_shift' || /افتح وردية/.test(e.message || '')) countDialog(); });
    var L = w.SSMPDLazy; if (!L) return toast('حدّث الصفحة', true);
    L.css('assets/css/handover-inbox.css?v=h-76ea0e94e269');
    return L.script(['assets/js/finance/finance-handover-inbox.js?v=h-1bb1b0fe1a4a']).then(function () {
      w.SSMPDHandoverInbox.countSheet({ title: 'استلام تسليم ' + (it.by || ''), explain: 'يدخل الخزينة الرئيسية المبلغ المعدود.', submit: function (v, note) { return blindReceive(it, v, note); },
        onError: function (er, errEl, root) { w.SSMPDHandoverInbox.openShiftButton(errEl, root, countDialog, er); } });
    }, function (e) { toast(e.message, true); });
  }
  function dialog(it, approve, prefill) {
    if (it.group === 'handover' && it.blind_receipt === true) return blindDialog(it, !approve);
    var verb = it.group === 'shift' ? 'استلام' : verbOf(it, approve);
    /* owner 2026-12-08 «طب ما يبقى في التفاصيل … اللي محتاجها عشان يراجع»: what to review sits here, before «سبب القرار»
       (today-review-details.js, read-only), and the window has a ✕ (rule 10) */
    /* a supplier paid from a drawer: no approval without the invoice it settles (owner 2026-12-24, finance-drawer-invoices.js) */
    var picks = approve && it.source === 'drawer' && it.kind === 'supplier', pick = null, pickErr = 'استنى لحظة، الفواتير لسه بتتحمّل';
    /* the two months of an expense or a salary, and the profit after the approval (owner 2027-01-01, finance-charge-month.js) */
    var chm = approve && ((it.source === 'fin_request' && it.kind === 'general_expense') || (it.source === 'business' && it.kind === 'payroll')), months = null;
    var rvd = !!(w.SSMPDReviewDetails && w.SSMPDReviewDetails.mount);
    var m = modal('<div class="tri-ch tri-dh"><h3>' + verb + ' — ' + esc(it.group === 'shift' ? 'وردية ' + (it.cashier || '') : it.group === 'handover' ? 'تسليم للرئيسية' : title(it)) + '</h3><button type="button" class="tri-x" data-tri-x aria-label="قفل">✕</button></div>' +
      '<p class="tri-muted">' + esc(it.group === 'request' ? subject(it) : (it.register || it.reference || '')) + (noAmount(it) ? '' : ' · ' + money(it.amount != null ? it.amount : it.counted)) + (it.by ? ' · ' + esc(it.by) : '') + '</p>' +
      (it.reason ? '<div class="tri-why">السبب: «' + esc(it.reason) + '»</div>' : '') +
      (approve ? '<p class="tri-note">اللي هيحصل: ' + esc(effect(it)) + '</p>' : it.source === 'error_report' ? '<p class="tri-note">اللي هيحصل: ' + esc(REPORT_REJECT) + '</p>' : '') +
      (rvd ? '<section class="rvd" data-rvd aria-live="polite"></section>' : '') +
      (chm ? '<section data-chm-slot></section>' : '') +
      (picks ? '<section data-tri-invoices><p class="rse-note" role="status">بنجيب فواتير المورد…</p></section>' : '') +
      '<form data-tri-form><label>' + (it.source === 'rx_cross_payment' ? (approve ? 'تعليقك (إجباري)' : 'الملاحظة (إجباري)') : approve ? 'سبب القرار (إجباري)' : 'سبب الرفض (إجباري)') + '<input name="note" maxlength="300" required placeholder="مثلاً: راجعت الفاتورة"></label>' +
      '<p class="tri-err" data-tri-err hidden></p><div class="tri-acts"><button type="submit" class="btn ' + (approve ? 'tri-ok' : 'tri-no') + '">' + verb + '</button><button type="button" class="btn" data-tri-cancel>رجوع</button></div></form>');
    var f = m.querySelector('form'), err = m.querySelector('[data-tri-err]');
    m.querySelector('[data-tri-cancel]').onclick = function () { m.remove(); };
    m.querySelector('[data-tri-x]').onclick = function () { m.remove(); }; /* rule 10: ✕ always (owner 2026-12-08) */
    if (rvd) { m.querySelector('.tri-box').classList.add('has-rvd'); w.SSMPDReviewDetails.mount(m.querySelector('[data-rvd]'), it, { data: state.data, onBlock: approve ? stop : null }); }
    if (picks) loadPick();
    if (chm && w.SSMPDLazy) w.SSMPDLazy.script(['assets/js/finance/finance-charge-month.js?v=h-b20d88fabca2']).then(function () {
      return w.SSMPDChargeMonth.review(m.querySelector('[data-chm-slot]'), { source: it.source === 'business' ? 'business' : 'request', id: it.id }); }).then(function (x) { months = x; }, function () {});
    function loadPick() {
      var L = w.SSMPDLazy, h = m.querySelector('[data-tri-invoices]');
      (w.SSMPDDrawerInvoices ? Promise.resolve() : L ? L.script(['assets/js/finance/finance-drawer-invoices.js?v=h-8010d9f438c8']) : Promise.reject(new Error('حدّث الصفحة وجرّب تاني')))
        .then(function () { return rpc('clinic_finance_drawer_request', { p_action: 'status', p: {} }); })
        .then(function (s) {
          var x = ((s && s.inbox) || []).filter(function (y) { return y.id === it.id; })[0];
          if (!x) throw new Error('الطلب ده مبقاش مستني موافقتك. حدّث الصفحة');
          pick = w.SSMPDDrawerInvoices.box(h, { supplier_id: x.supplier_id, request_id: x.id, amount: function () { return x.amount; }, preset: x.invoices, onChange: function () { err.hidden = true; } });
        }).catch(function (e) { pickErr = e.message || 'تعذر تحميل الفواتير'; h.innerHTML = '<p class="tri-err" role="alert">' + esc(pickErr) + '</p>'; });
    }
    /* the details found what the server will refuse for sure (a supplier's balance): «اعتماد» stops, with the reason next to it */
    var stopped = false;
    function stop(why) {
      stopped = true; var ok = f.querySelector('[type=submit]'), p = d.createElement('p'); ok.disabled = true;
      p.className = 'tri-err'; p.id = 'tri-block-why'; p.setAttribute('data-tri-block', ''); p.textContent = why;
      ok.setAttribute('aria-describedby', p.id); ok.parentNode.insertBefore(p, ok.nextSibling);
    }
    f.onsubmit = function (e) {
      e.preventDefault(); if (stopped) return; var note = String(f.elements.note.value || '').trim();
      if (note.length < 3) { err.hidden = false; err.textContent = 'اكتب سبب القرار (3 حروف على الأقل)'; return; }
      var inv = null;
      if (picks) { try { if (!pick) throw new Error(pickErr); inv = pick.value(); } catch (e1) { err.hidden = false; err.textContent = e1.message; return; } }
      var btn = f.querySelector('[type=submit]'); btn.disabled = true; err.hidden = true;
      var go; try { go = months ? months.decide(approve, note, uuid()) : decide(inv ? Object.assign({}, it, { invoices: inv }) : it, approve, note); } catch (e0) { go = Promise.reject(e0); }
      go.then(function () {
        m.remove(); state.hidden[key(it)] = Date.now(); paint();
        decided('inbox', it.source || it.group);
        toast(it.group === 'shift' ? 'اتسلمت الوردية ✓' : it.source === 'rx_cross_payment' ? (approve ? 'اتسجل إنك اطّلعت ✓' : 'اتسجلت الملاحظة ✓') : (approve ? 'اتعتمد ✓ — الطلب اتشال من القايمة' : 'اترفض — الطلب اتشال من القايمة'));
        load(true);
      }).catch(function (e2) {
        btn.disabled = stopped; err.hidden = false; err.textContent = e2.message || 'حصل خطأ';
        /* owner bug 2026-12-18 (visit 634): a discount on a line that was cancelled / done can't be approved — one click to reject it,
           the reason already written (server 20261218100000 lets «رفض» close it) */
        if (approve && it.source === 'rx_discount' && /ارفض الطلب/.test(err.textContent)) {
          var out = d.createElement('button'); out.type = 'button'; out.className = 'btn tri-no'; out.setAttribute('data-tri-reject-closed', ''); out.textContent = 'ارفض الطلب';
          err.appendChild(d.createTextNode(' ')); err.appendChild(out);
          out.onclick = function () { m.remove(); dialog(it, false, 'الخدمة اتلغت أو اتنفذت — الاستقبال يطلب الخصم تاني على الخدمة اللي لسه مفتوحة'); };
        }
      });
    };
    if (prefill) f.elements.note.value = prefill;
    setTimeout(function () { try { f.elements.note.focus(); } catch (_) {} }, 0);
  }
  function countDialog() {
    var M = w.SSMPDMainCount; if (!M || !M.mount) { toast('افتح «الحسابات» ← «الخزائن والورديات» للجرد', true); return; }
    var m = modal('<div class="tri-ch"><h3>جرد الخزينة الرئيسية</h3><button type="button" class="btn" data-tri-cancel>إغلاق</button></div><div data-tri-mc></div>');
    m.querySelector('[data-tri-cancel]').onclick = function () { m.remove(); load(true); };
    M.autoOpen = true; M.mount(m.querySelector('[data-tri-mc]'), { onDone: function () { m.remove(); load(true); } });
  }

  /* ---------- one approval → every approval list on the page refreshes at once (no manual refresh) ----------
     Event 'swnw:approval-decided' {from, source}: sent here after a decision, and by «التعاقدات والتصحيحات» (reception-workspace.js),
     «طلبات صرف من الدرج» (drawer-requests.js), «باكجات مدفوعة قبل السيستم» (reception-legacy-package.js) and the shift review
     (main-treasury-count.js). The inbox re-reads on any of them; the reception screen re-reads after an inbox decision. */
  /* P5: «قرّر» on a cash case → the lazy sheet (clinic_finance_case_decide, Finance 6 #1582); the request leaves this list and comes back as «تسوية فرق خزينة» for the second person */
  function caseSheet(it) {
    var L = w.SSMPDLazy; if (!L) return toast('حدّث الصفحة', true);
    return L.script(['assets/js/today/today-cash-case.js?v=h-36ff68b0aad5']).then(function () {
      w.SSMPDCashCase.open(it, { onDone: function (kind) {
        state.hidden[key(it)] = Date.now(); paint(); decided('inbox', 'cash_case');
        toast(kind === 'platform' ? 'اتطلب رجوع فلوس المنصات. مستنية موافقة شخص تاني.' : it.todo === 'settle' ? 'اتطلبت التسوية — مستنية اعتماد شخص تاني.' : kind === 'needs_review' ? 'اتسجّل السبب — الحالة فاضلة مفتوحة للمراجعة.' : 'اتسجّل القرار — مستني اعتماد شخص تاني.'); load(true);
      }, onStale: function () { load(true); } });
    }, function (e) { toast((e && e.message) || 'تعذّر التحميل', true); });
  }
  function decided(from, source) { try { d.dispatchEvent(new w.CustomEvent('swnw:approval-decided', { detail: { from: from, source: source || '' } })); } catch (_) {} }
  d.addEventListener('swnw:approval-decided', function (e) { if (e && e.detail && e.detail.from === 'inbox') return; load(true); });

  /* ---------- data ---------- */
  function probe() {
    var id = adminId(); if (!id || narrow.who === id || !client()) return Promise.resolve(null);
    narrow.who = id; narrow.on = false;
    return rpc('clinic_review_inbox').then(function (v) {
      if (narrow.who !== id || !v || !v.visible || !v.narrow) return null;
      narrow.on = true; state.data = v; state.at = Date.now(); paint(); return v;
    }).catch(function () { return null; });
  }
  function load(force) {
    if (!eligible()) return probe();
    if (!client()) return Promise.resolve(null);
    if (state.loading) { if (force) state.again = true; return Promise.resolve(state.data); }   // a decision while a read is in flight → read again after it
    if (!force && Date.now() - state.at < 5000) return Promise.resolve(state.data);
    state.loading = true; var started = Date.now();
    return rpc('clinic_review_inbox').then(function (v) {
      state.data = v || null; state.at = Date.now();
      // 2026-11-29 (financial manager: «لازم اعتمد واعمل ريفريش»): a read that STARTED before a decision must not bring the decided item back
      Object.keys(state.hidden).forEach(function (k) { if (state.hidden[k] < started) delete state.hidden[k]; });
      var h = host(false); if (h) h.__tri = null; paint(); return v; })
      .catch(function () { return null; }).then(function (v) { state.loading = false; if (state.again) { state.again = false; load(true); } return v; });
  }
  function onDom() {
    if (!eligible()) { if (adminId() && narrow.who !== adminId()) probe(); return; }
    var r = root(); if (!r) { if (!state.loading && (!state.at || Date.now() - state.at > POLL)) load(); badge(); return; }
    var hh = r.querySelector('[data-review-inbox]');
    if (!hh) { if (state.data) paint(); if (Date.now() - state.at > 15000) load(); } else { badge(); if (hh.innerHTML && !r.querySelector('[data-tri-chip]')) chip(summary()); }
  }
  function start() {
    if (observer) return;
    observer = new MutationObserver(function () { onDom(); });
    observer.observe(d.documentElement, { childList: true, subtree: true });
    timer = setInterval(function () { if (!d.hidden) load(true); }, POLL);
    d.addEventListener('visibilitychange', function () { if (!d.hidden) load(true); });
    load(true);
  }
  /* 2026-12-02 «شريط الموافقات» (approvals-banner.js): the same requests / item card / decision window, read-only access */
  function pendingRequests() { var v = state.data; return v && v.visible ? items(v.requests, 'request') : []; }
  /* «افتح وعدّل» on a reception error report (orange bar window or تشغيل اليوم): the EXISTING «تعديل» window of الحسابات
     (finance-corrections.js openReport → clinic_finance_corrections context / impact / prepare); after «ابعت للاعتماد» the inbox reloads. */
  d.addEventListener('click', function (e) {
    var b = e.target && e.target.closest ? e.target.closest('[data-tri-report]') : null; if (!b) return;
    var it = find('error_report:' + b.getAttribute('data-tri-report'));
    var C = w.SSMPDFinanceCorrections;
    if (!it || !C || !C.openReport) { toast('افتح «الحسابات» ← «بلاغات الغلطات»', true); return; }
    /* the orange bar's list window sits above any page modal: close it first so «تعديل» is on top (the bar itself stays) */
    if (w.SSMPDApprovalsBanner && w.SSMPDApprovalsBanner.close && d.querySelector('[data-apb-modal]')) w.SSMPDApprovalsBanner.close();
    C.openReport(it.report || it, function () { state.hidden[key(it)] = Date.now(); paint(); load(true); });
  });
  w.SSMPDReviewInbox = { load: load, paint: paint, goInbox: function () { jump = Date.now(); goInbox(); }, _state: state, _decide: decide,
    eligible: eligible, requests: pendingRequests, actionable: function (it) { return !it.mine && !(it.source === 'rx_request' && MONEY_KINDS.indexOf(it.kind) >= 0 && !financeReviewer()) && !(it.source === 'pharmacy' && it.money_pending && !financeReviewer()); }, itemHtml: itemHtml, wireExtra: function (h) { wire(h); }, dialog: dialog, find: find, title: title, subject: subject, when: when, stop: function () { if (observer) observer.disconnect(); if (timer) clearInterval(timer); observer = null; } };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);

// ci:fast
// «إرجاع سعر باكدج مدفوع» — the «دليل النظام» guide source (docs/guides/package-refund-guide-v1, owner rule 2026-12-09: a real phone screen
// with numbered call-outs on every page). Checks the committed source only (the PDF / pages are built locally, git-ignored): one title per
// PDF page, every page's picture is taken in shots.cjs, phone size + marks, the publish command (slug / roles / sort), no real staff names,
// English digits only, the button names the guide quotes are real labels in the screens' source, and every marked hook exists there.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');
const build = rd('docs/guides/package-refund-guide-v1/build.cjs'), shots = rd('docs/guides/package-refund-guide-v1/shots.cjs');
const titles = JSON.parse(rd('scripts/guides/package-refund.titles.json'));
assert.deepEqual(titles.slice(0, 2), ['الغلاف', 'المحتوى']);
assert.equal((build.match(/^page\(/gm) || []).length, titles.length - 2, 'one phone screen per page after the cover and the contents');
for (const m of build.matchAll(/^page\('([^']+)', '([a-z0-9-]+)'/gm)) {
  assert(titles.includes(m[1]), 'title in titles.json: ' + m[1]);
  assert(new RegExp("shot\\(page, '" + m[2] + "'").test(shots), 'screenshot taken in shots.cjs: ' + m[2]);
}
assert(/const W = 390, H = 844, DPR = 2/.test(shots) && /isMobile: true/.test(shots) && /mark\(page, marks/.test(shots), 'phone 390 × 844, scale 2, numbered marks');
assert(/--slug package-refund --title "إرجاع سعر باكدج مدفوع"/.test(build) && /--roles reception,financial_manager,accountant,super_admin,general_manager --titles scripts\/guides\/package-refund\.titles\.json --sort 93/.test(build));
for (const s of [build, shots]) assert(!/محمود|مريم|شروق|دينا|عبدالعال|مازن|(?<![\u0600-\u06FF])زينة/.test(s), 'no real staff names');
for (const s of [build, shots, JSON.stringify(titles)]) assert(!/[٠-٩۰-۹]/.test(s), 'English digits only (rule 8)');
// the quoted button / window / field names are real labels
const SRC = {
  'assets/js/ui-titles.js': ['خدمات العيادات الخارجية', 'تشغيل اليوم'],
  'assets/js/reception/reception-services.js': ['الباكجز وأرصدة المرضى', 'التحصيل والمستلزمات', 'التعاقدات والتصحيحات', 'طلب إيقاف وتسوية'],
  'assets/js/reception/reception-controls.js': ['طلب مالي / استرداد', 'طلب مالي — مراجعة شخص آخر مطلوبة', 'نوع الطلب', 'إيقاف باكج وتسوية غير المستخدم',
    'استرداد عبر وسيلة التحصيل الأصلية', 'الفاتورة / الباكج / الإيصال / الطرف', 'المبلغ اللي يرجع رصيد للمريض', 'باكدج بعرض مشروط', 'سبب الطلب', 'رقم المستند',
    'مرجع التحويل / المستند', 'وردية الكاش', 'طلبات مستنية موافقة', 'بانتظار المراجعة', 'معتمد', 'مرفوض', 'مراجعة مستقلة', 'للمدير المالي أو الإدارة',
    'قرار المراجعة المالية', 'القرار', 'اعتماد', 'رفض', 'سبب القرار ونتيجة المراجعة'],
  'assets/js/today/today-review-inbox.js': ['طلبات مستنية موافقة'],
  'assets/js/reception/reception-refund-settlement.js': ['فلوس رجعت لمريض خلاص — سجّلها']
};
for (const [file, labels] of Object.entries(SRC)) { const src = rd(file); for (const l of labels) { assert(src.includes(l), l + ' is a real label in ' + file); assert(build.includes(l), l + ' is named in the guide'); } }
// the hooks the marks sit on exist in the screens
const rx = ['assets/js/reception/reception-workspace.js', 'assets/js/reception/reception-services.js', 'assets/js/reception/reception-controls.js', 'assets/js/reception/reception-look.js'].map(rd).join('\n');
for (const h of ['data-rx-section="', 'class="rv-pk ', 'class="rv-menu"', "'request-package-cancel'", "'operations-tab'", "['request','طلب مالي / استرداد']", 'data-package-quote',
  'data-rx-pending-requests', "b('request_review'", 'data-guide-skip', 'name="kind"', 'name="shift_id"', "s('kind'", "s('subject_id'", "f('amount'", "f('reference'", "f('reason'", "f('evidence'", "s('approve'", "f('note'"])
  assert(rx.includes(h), 'marked hook exists in the reception screens: ' + h);
console.log('PASS package refund guide: ' + (titles.length - 2) + ' pages, each with its phone shot; labels and hooks are real; publish roles and sort 93.');

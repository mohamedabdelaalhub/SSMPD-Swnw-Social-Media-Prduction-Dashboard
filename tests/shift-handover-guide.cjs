// ci:fast
// «تسليم وتسلّم الوردية والخزن» — the «دليل النظام» guide source (docs/guides/shift-handover-guide-v1, owner rule 2026-12-09: a real
// phone screen with numbered call-outs on every page). Checks the committed source only (the PDF / pages are built locally, git-ignored):
// one title per PDF page, the publish command (slug / titles / roles), phone size + marks, no real staff names, English digits only, and
// that the button names the guide quotes are real labels in the screens' source. Fake data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');
const build = rd('docs/guides/shift-handover-guide-v1/build.cjs'), shots = rd('docs/guides/shift-handover-guide-v1/shots.cjs');
const titles = JSON.parse(rd('scripts/guides/shift-handover.titles.json'));
assert.deepEqual(titles.slice(0, 2), ['الغلاف', 'المحتوى']);
assert.equal((build.match(/^page\(/gm) || []).length, titles.length - 2, 'one phone screen per page after the cover and the contents');
for (const m of build.matchAll(/^page\('([^']+)', '([a-z0-9-]+)'/gm)) {
  assert(titles.includes(m[1]), 'title in titles.json: ' + m[1]);
  assert(new RegExp("shot\\(page, '" + m[2] + "'").test(shots), 'screenshot taken in shots.cjs: ' + m[2]);
}
assert(/const W = 390, H = 844, DPR = 2/.test(shots) && /isMobile: true/.test(shots) && /mark\(page, marks/.test(shots), 'phone 390 × 844, scale 2, numbered marks');
assert(/--slug shift-handover --title "تسليم وتسلّم الوردية والخزن"/.test(build) && /--roles reception,accountant,financial_manager,general_manager,super_admin --titles scripts\/guides\/shift-handover\.titles\.json/.test(build));
assert(!/محمود|مريم|شروق|دينا|عبدالعال/.test(build), 'no real staff names in the guide text');
assert(!/محمود|مريم|شروق|دينا|عبدالعال/.test(shots.replace(/const NAMES = \[[^\n]*\n/, '')), 'no real staff names in the screenshot data');
for (const s of [build, shots, JSON.stringify(titles)]) assert(!/[٠-٩۰-۹]/.test(s), 'English digits only (rule 8)');
// the quoted button / window names are real labels
const SRC = {
  'assets/js/reception/reception-shift-reminder.js': ['افتح وردية اليوم', 'فتح الوردية', 'بعدين', 'عرض الورديات', 'تسليم'],
  'assets/js/reception/reception-shift-guard.js': ['افتح وردية الخزينة الأول', 'افتح وردية', 'اقفل الوردية القديمة (سلّم الفلوس)'],
  'assets/js/finance/booking-cash-view.js': ['فتح وردية استقبال', 'اتحصّل في ورديتك', 'سلّم كاش لزميل أو للرئيسية', 'اقفل ورديتي وسلّم', 'طلب تسليم للرئيسية', 'عِد الجرد وسلّم تاني', 'محتاج منك'],
  'assets/js/finance/accountant-workspace.js': ['إنهاء الوردية وتسليم النقد', 'ملاحظات الجرد', 'مراجعة استلام الخزينة', 'استلمت النقد فعليًا — اعتماد', 'رفض التسليم', 'دور الخزينة', 'الموظف المسؤول', 'الخزينة الرئيسية المستلمة'],
  'assets/js/finance/count-check.js': ['راجع اللي كتبته', 'متأكد — سلّم', 'رجوع أعدّل', 'أعدّ تاني', 'متأكد من العد — سلّم', 'إيقاف التنبيه', 'تشغيل التنبيه'],
  'assets/js/reception/peer-handover.js': ['تسليم للخزينة الرئيسية', 'تسليم التحصيل لزميل', 'سلّم لـ', 'جزء من التحصيل (وأكمّل ورديتي)', 'إنهاء ورديتي وتسليم كل الكاش', 'سلّم', 'استلام تحصيل من زميل', 'المبلغ اللي عدّيته', 'استلمت', 'رفض', 'مطلوب منك تسلّم الكاش', 'سلّم دلوقتي', 'إلغاء التسليم'],
  'assets/js/finance/finance-cash.js': ['فتح وردية', 'الخزائن والورديات', 'استلم النقدية / رفض', 'اطلب منه يسلّم', 'خزن التحصيل المفتوحة', 'راجع الوردية', 'نتيجة المراجعة وتفسير الفرق', 'فروق الخزينة'],
  'assets/js/finance/main-treasury-count.js': ['جرد الخزينة الرئيسية', 'افتح الخزينة الرئيسية', 'حفظ الجرد', 'الإجمالي المعدود', 'اعتمد المراجعة'],
  'assets/js/finance/finance-controls.js': ['سجّل المراجعة', 'حدّد المسؤولية', 'سجّل القرار', 'سوّي الفرق', 'راجع التسوية', 'طلب تصحيح السجلات', 'إحالة للإدارة', 'عدم تحميل الموظف', 'نتيجة الإجراء وأدلته'],
  'assets/js/finance/finance-intermediate.js': ['سلّم للرئيسية', 'ورّد للبنك', 'صرف من خزنتي', 'الاستلامات'],
  'assets/js/finance/accounting-shell.js': ['الخزينة اليومية', 'المراجعة والتسويات', 'الخزينة الوسيطة', 'الخزن والإقفال'],
  'assets/js/branch-selector.js': ['كل الفروع', 'تقرير الفروع', 'الحساب الجاري بين الفروع'],
  'assets/js/finance/finance-day-movements.js': ['شغّل العدّ الأعمى', 'وقّف العدّ الأعمى']
};
for (const [file, labels] of Object.entries(SRC)) { const src = rd(file); for (const l of labels) { assert(src.includes(l), l + ' is a real label in ' + file); assert(build.includes(l), l + ' is named in the guide'); } }
// the server messages the guide quotes
assert(rd('supabase/migrations/20261204230000_branches_foundation.sql').includes('التحويل بين خزن فرعين مختلفين يتم من «الحساب الجاري بين الفروع»'));
assert(rd('supabase/migrations/20261019001000_treasury_shift_handover.sql').includes('الخزينة الرئيسية للمدير المالي أو الإدارة المخولة فقط'));
const pdf = path.join(ROOT, '.guide-out/shift-handover-src/تسليم-الوردية-والخزن.pdf');
if (fs.existsSync(pdf)) { const pages = (fs.readFileSync(pdf, 'latin1').match(/\/Type\s*\/Page[^s]/g) || []).length; assert.equal(pages, titles.length, 'built PDF has one page per title'); }
console.log('shift handover guide: ' + titles.length + ' pages, labels and publish command OK');

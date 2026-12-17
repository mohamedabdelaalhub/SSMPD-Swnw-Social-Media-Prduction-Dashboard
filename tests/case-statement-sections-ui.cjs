// ci:fast
// «بيان الحالات» + «توزيع الإيرادات» phase 1 (owner 2026-12-17, mockup #1539): Chromium, the real render-reports.js + lazy-load.js, the
// sections plugin loaded by SSMPDLazy only when the reports screen opens, mocked RPCs (a general manager's catalog: everything allowed but one).
// Clicks every new button at 390 px: the two home cards; ✕ and «جميع التقارير»; the calendar (presets, one day, a range, month arrows, ✕, Esc,
// apply); branch / department / doctor / employee selects; يومي / شهري / إجمالي; «ابحث عن تقرير»; each report in «بيان الحالات» (new ones with the
// section filters sent to the server, existing ones clamped to a year, «رجوع» back to the section); the three new reports' own filters and
// Excel; every distribution (chart, table, monthly trend, Excel, back, ✕); a locked report shows «غير متاح لك» with no button. Digits 0-9.
const assert = require('node:assert/strict'), path = require('node:path'), fs = require('node:fs');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const HTML = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/assets/css/reports-center.css"><style>body{margin:0;background:#F3F4F7;font-family:system-ui}main{padding:16px}</style></head>
<body><main id="v"></main></body></html>`;
(async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 } }), errors = [], fetched = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.route('**/*', r => {
      const u = new URL(r.request().url());
      if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: HTML });
      fetched.push(u.pathname);
      const f = path.join(root, u.pathname);
      if (f.startsWith(root) && fs.existsSync(f)) return r.fulfill({ path: f });
      return r.fulfill({ status: 404, body: '' });
    });
    await page.goto('https://reports.test/');
    for (const s of ['assets/js/lazy-load.js', 'assets/js/money-format.js', 'assets/js/management/render-reports.js']) await page.addScriptTag({ url: '/' + s });
    assert(!fetched.includes('/assets/js/management/business-intelligence-report-sections.js'), 'the sections file is not loaded with the dashboard');
    await page.evaluate(() => {
      const codes = ['revenue_by_doctor', 'entity_profitability', 'patient_sources', 'no_show_by_doctor', 'unbilled_services', 'service_profit', 'cash_closing',
        'case_statement', 'cases_by_employee', 'cases_compare', 'cases_by_department', 'cases_by_doctor', 'top_services', 'peak_hours', 'avg_case_value', 'discounts_by_employee', 'lost_followups'];
      const cat = { reports: codes.map((c, i) => ({ code: c, title: 'تقرير ' + c, area: c.startsWith('case') ? 'cases' : 'cash', sensitive: false, allowed: c !== 'service_profit' })),
        branches: [{ id: 'b1', name: 'حدائق الأهرام' }, { id: 'b2', name: 'الفرع الثاني' }], is_owner: false };
      const opts = { specialties: ['الأسنان', 'الجلدية'], doctors: [{ id: '00000000-0000-4000-8000-0000000000d1', name: 'د. أحمد سامي' }], employees: [{ id: '00000000-0000-4000-8000-0000000000e1', name: 'مروة' }] };
      const rev = (a) => ({ rows: [{ specialty: 'الأسنان', provider_id: 'd1', doctor: 'د. أحمد سامي', visits: 3, services: 4, gross: 1000, discount: 100, net: 900, insurance: 0, patient: 900 },
        { specialty: 'الجلدية', provider_id: 'd2', doctor: 'د. هبة أحمد', visits: 2, services: 2, gross: 800, discount: 0, net: 800, insurance: 300, patient: 500 }],
        totals: { visits: 5, services: 6, gross: 1800, discount: 100, net: a.p_branch === 'b2' ? 400 : 1700, insurance: 300 }, by_specialty: [], options: opts });
      window.calls = [];
      window.SSMPDDb = { client: { rpc: (n, a) => { window.calls.push([n, JSON.parse(JSON.stringify(a || {}))]); const d = {
        report_catalog: cat, report_target_can_propose: false, report_case_filters: opts,
        report_case_statement: { rows: [{ at: '2026-12-17T11:10:00Z', day: '2026-12-17', patient_file: 'F-2431', service: 'تنظيف جير', specialty: 'الأسنان', doctor: 'د. أحمد سامي', employee: 'مروة', gross: 500, discount: 100, net: 400, pay_method: 'instapay,pos', payer_kind: 'cash' }],
          totals: { cases: 1, services: 1, gross: 500, discount: 100, net: 400 }, shown: 1, options: opts },
        report_cases_by_employee: { group: (a.p_filters || {}).group, rows: [{ employee_id: 'e1', employee: 'مروة', period: '2026-12', cases: 2, services: 3, gross: 1100, discount: 100, net: 1000, discount_pct: 9.1 }], totals: { cases: 2, services: 3, gross: 1100, discount: 100, net: 1000, discount_pct: 9.1 }, options: opts },
        report_cases_compare: { previous: { from: '2026-11-01', to: '2026-11-17' }, rows: [{ name: 'الأسنان', cases_cur: 3, cases_prev: 2, cases_pct: 50, net_cur: 900, net_prev: 600, net_pct: 50 }], totals: { cases_cur: 3, cases_prev: 2, cases_pct: 50, net_cur: 900, net_prev: 600, net_pct: 50 }, options: opts },
        report_revenue_by_doctor: rev(a || {}),
        report_cases_by_department: { group: 'total', rows: [{ name: 'الأسنان', period: null, visits: 3, services: 4, gross: 1000, discount: 100, net: 900, avg_case: 300, new_patients: 1, returning_patients: 2 }], totals: { visits: 3, services: 4, gross: 1000, discount: 100, net: 900, avg_case: 300, new_patients: 1, returning_patients: 2 }, options: opts },
        report_cases_by_doctor: { group: 'total', rows: [{ name: 'د. أحمد سامي', specialty: 'الأسنان', period: null, visits: 3, services: 4, gross: 1000, discount: 100, net: 900, avg_case: 300, new_patients: 1, returning_patients: 2 }], totals: { visits: 3, services: 4, gross: 1000, discount: 100, net: 900, avg_case: 300, new_patients: 1, returning_patients: 2 }, options: opts },
        report_top_services: { order: 'count', rows: [{ rank: 1, service: 'كشف جلدية', specialty: 'الجلدية', services: 2, cases: 2, gross: 800, discount: 40, net: 760, share: 52.1 }], totals: { services: 4, cases: 3, gross: 1600, discount: 140, net: 1460, distinct_services: 3 }, options: opts },
        report_peak_hours: { cells: [{ dow: 2, hour: 18, cases: 6, avg: 2 }, { dow: 4, hour: 11, cases: 2, avg: 0.7 }], peak: { dow: 2, hour: 18, cases: 6, avg: 2 }, totals: { cases: 8, days: 17 }, options: opts },
        report_avg_case_value: { previous: { from: '2026-11-01', to: '2026-11-17' }, rows: [{ name: 'الأسنان', cases: 1, net: 700, avg: 700, prev_avg: 285, pct: 145.6 }], totals: { cases: 3, net: 1460, avg: 486.67, prev_avg: 285, pct: 70.8 }, options: opts },
        report_discounts_by_employee: { threshold: 8, rows: [{ employee_id: 'e1', employee: 'مروة', cases: 2, cases_discounted: 1, discount: 100, gross: 1100, pct: 9.1 }], totals: { cases: 2, cases_discounted: 1, discount: 100, gross: 1100, pct: 9.1 }, options: opts },
        report_lost_followups: { until: '2026-12-16', rows: [{ patient_file: 'F-5555', doctor: 'د. أحمد سامي', specialty: 'الأسنان', due_date: '2026-12-09', last_visit: '2026-11-25', attempts: 2, days_late: 8 }], totals: { missed: 1, due: 3, pct: 33.3 }, options: opts },
        report_entity_profitability: { rows: [], totals: {} }, report_patient_sources: { rows: [{ source: 'whatsapp', revenue: 700 }, { source: 'walk_in', revenue: 300 }], totals: {} },
        report_no_show_by_doctor: { rows: [], totals: {} }, report_unbilled_services: { rows: [], totals: {} },
        report_cash_closing: { rows: [], totals: { cash: 600, pos: 300, instapay: 100, bank: 0 } } }[n];
        return Promise.resolve(d === undefined ? { error: { message: 'غير متوقع ' + n } } : { data: d }); } } };
      window.SSMPDRenderReports.render(document.getElementById('v'));
    });
    const v = page.locator('#v');
    await page.waitForSelector('.rs-open-sec');
    assert(fetched.includes('/assets/js/management/business-intelligence-report-sections.js') && fetched.includes('/assets/css/reports-sections.css'), 'loaded with the reports screen');
    assert.equal(await page.locator('.rs-open-sec').count(), 2);
    const noScroll = async (tag) => assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), 'no sideways scroll: ' + tag);
    const latin = async (tag) => assert.doesNotMatch(await v.innerText(), /[٠-٩]/, 'digits 0-9: ' + tag);
    const lastCall = async (n) => [...(await page.evaluate(() => window.calls))].reverse().find(c => c[0] === n);
    const callsOf = async (n) => (await page.evaluate(() => window.calls)).filter(c => c[0] === n);
    const clear = () => page.evaluate(() => { window.calls = []; });
    const shot = async (name) => { if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, name + '.png'), fullPage: true }); };
    await shot('1-home');

    // ── «بيان الحالات» section ──
    await page.click('.rs-open-sec[data-sec="cases"]');
    await page.waitForSelector('.rs-bar select[data-sf="employee"] option[value="00000000-0000-4000-8000-0000000000e1"]', { state: 'attached' });
    assert.equal(await page.locator('h1').innerText(), 'بيان الحالات');
    assert(await page.isVisible('.rs-x[aria-label="إغلاق"]') && await page.isVisible('.rc-back[data-rs="home"]'), '✕ and back');
    const items = await page.locator('.rs-item').evaluateAll(els => els.map(e => [e.getAttribute('data-title'), e.querySelector('.rs-tag').textContent, e.tagName]));
    assert.deepEqual(items.map(i => i[0]), ['بيان الحالات التفصيلي', 'حالات وإيرادات كل موظف', 'حالات كل قسم', 'حالات كل طبيب', 'الحالات حسب جهة الدفع', 'الحالات حسب مصدر المريض',
      'مقارنة شهرية / سنوية', 'الخدمات الأكثر طلبًا', 'ساعات الذروة', 'متوسط قيمة الحالة', 'الخصومات حسب الموظف', 'الغياب والإلغاء', 'خدمات منفذة غير مفوترة', 'عملاء لم يعودوا للمتابعة']);
    assert.deepEqual(items.map(i => i[1]), ['جديد', 'جديد', 'موجود', 'موجود', 'موجود', 'موجود', 'جديد', 'جديد', 'جديد', 'جديد', 'جديد', 'موجود', 'موجود', 'جديد']);
    await noScroll('cases section'); await latin('cases section'); await shot('2-cases-section');
    // search
    await page.fill('[data-rs-q]', 'مقارنه'); // ة/ه folded
    assert.deepEqual(await page.locator('.rs-item:not([hidden])').evaluateAll(e => e.map(x => x.getAttribute('data-title'))), ['مقارنة شهرية / سنوية']);
    await page.fill('[data-rs-q]', 'لا شيء هنا'); assert(await page.isVisible('.rs-empty'));
    await page.fill('[data-rs-q]', '');
    // the calendar: open, presets, ✕, Esc, one day, a range, arrows, apply
    await page.click('[data-rs="cal"]'); await page.waitForSelector('.rs-sheet');
    assert(await page.isVisible('.rs-sheet [data-cal="x"][aria-label="إغلاق"]'), '✕ on the sheet');
    await page.click('.rs-sheet [data-cal="x"]'); assert.equal(await page.locator('.rs-ov').count(), 0, '✕ closes');
    await page.click('[data-rs="cal"]'); await page.keyboard.press('Escape'); assert.equal(await page.locator('.rs-ov').count(), 0, 'Esc closes');
    await page.click('[data-rs="cal"]');
    for (const p of ['today', 'yesterday', 'week', 'last_month', 'month']) { await page.click(`[data-pre="${p}"]`); assert.equal(await page.locator(`[data-pre="${p}"].on`).count(), 1, p); }
    await page.click('[data-pre="all"]'); await page.click('[data-cal="ok"]');
    assert.match(await page.locator('.rs-date').innerText(), /منذ البداية/);
    await page.click('[data-rs="cal"]'); await page.click('[data-mode="day"]');
    await page.click('[data-nav="-1"]'); await page.click('[data-nav="1"]');
    const firstDay = await page.locator('.rs-d:not([disabled])').first().getAttribute('data-day');
    await page.click(`.rs-d[data-day="${firstDay}"]`); assert.match(await page.locator('[data-cal="ok"]').innerText(), /\(1 يوم\)/);
    await page.click('[data-mode="range"]'); await page.click('[data-nav="-1"]');
    const pd = await page.locator('.rs-d:not([disabled])').evaluateAll(e => e.map(x => x.getAttribute('data-day')));
    await page.click(`.rs-d[data-day="${pd[9]}"]`); await page.click(`.rs-d[data-day="${pd[2]}"]`);
    assert.match(await page.locator('[data-cal="ok"]').innerText(), /\(8 أيام\)/);
    await noScroll('calendar'); await latin('calendar'); await shot('3-calendar');
    await page.click('[data-cal="ok"]');
    // filters + grouping
    await page.selectOption('[data-sf="branch"]', 'b1');
    await page.waitForSelector('[data-sf="specialty"] option[value="الأسنان"]', { state: 'attached' });
    await page.selectOption('[data-sf="specialty"]', 'الأسنان');
    await page.selectOption('[data-sf="provider"]', '00000000-0000-4000-8000-0000000000d1');
    await page.selectOption('[data-sf="employee"]', '00000000-0000-4000-8000-0000000000e1');
    await page.click('[data-grp="month"]'); assert.equal(await page.locator('[data-grp="month"].on').count(), 1);
    await page.click('[data-grp="day"]'); await page.click('[data-grp="month"]');
    // each NEW report gets the section's filters
    await clear(); await page.click('.rs-item[data-title="بيان الحالات التفصيلي"]');
    await page.waitForSelector('.rc-tw table');
    let c = await lastCall('report_case_statement');
    assert.deepEqual([c[1].p_from, c[1].p_to, c[1].p_branch, c[1].p_filters], [pd[2], pd[9], 'b1', { specialty: 'الأسنان', provider_id: '00000000-0000-4000-8000-0000000000d1', employee_id: '00000000-0000-4000-8000-0000000000e1' }]);
    const heads = await page.locator('.rc-tw thead th').allInnerTexts();
    assert.deepEqual(heads, ['التاريخ والوقت', 'رقم الملف', 'الخدمة', 'القسم', 'الطبيب', 'الموظف', 'الإجمالي', 'الخصم', 'الصافي', 'طريقة الدفع', 'جهة الدفع']);
    assert.match(await page.locator('.rc-tw tbody').innerText(), /F-2431[\s\S]*إنستاباي \+ بطاقة[\s\S]*نقدي/);
    assert.doesNotMatch(await v.innerText(), /اسم المريض|تليفون|هاتف المريض/);
    await page.evaluate(() => { window.dl = []; URL.createObjectURL = b => { window.dl.push(b.size); return 'blob:x'; }; });
    await page.click('[data-act="csv"]'); assert.equal((await page.evaluate(() => window.dl)).length, 1, 'Excel');
    await noScroll('report 1'); await latin('report 1'); await shot('4-report-1');
    await page.selectOption('.rc-filters [data-f="employee"]', ''); c = await lastCall('report_case_statement'); assert(!('employee_id' in c[1].p_filters), 'own filter reloads');
    await page.click('.rc-back[data-act="home"]'); await page.waitForSelector('.rs-bar');
    assert.equal(await page.locator('h1').innerText(), 'بيان الحالات', '«رجوع» back to the section');
    await clear(); await page.click('.rs-item[data-title="حالات وإيرادات كل موظف"]'); await page.waitForSelector('.rc-tw table');
    c = await lastCall('report_cases_by_employee'); assert.equal(c[1].p_filters.group, 'month');
    await page.selectOption('.rc-filters [data-f="group"]', 'day'); c = await lastCall('report_cases_by_employee'); assert.equal(c[1].p_filters.group, 'day');
    await page.click('[data-act="csv"]'); await page.click('.rc-back[data-act="home"]'); await page.waitForSelector('.rs-bar');
    await clear(); await page.click('.rs-item[data-title="مقارنة شهرية / سنوية"]'); await page.waitForSelector('.rc-tw table');
    assert.match(await v.innerText(), /الفترة السابقة للمقارنة: من 1 نوفمبر 2026 إلى 17 نوفمبر 2026/);
    await page.selectOption('.rc-filters [data-f="mode"]', 'year'); c = await lastCall('report_cases_compare'); assert.equal(c[1].p_filters.mode, 'year');
    await page.selectOption('.rc-filters [data-f="dim"]', 'doctor'); c = await lastCall('report_cases_compare'); assert.equal(c[1].p_filters.dim, 'doctor');
    await page.click('[data-act="csv"]'); await page.click('.rc-back[data-act="home"]'); await page.waitForSelector('.rs-bar');
    // phase 2 reports: each opens with the section filters, its own filter reloads, Excel works, «رجوع» comes back
    for (const [title, rpc, own, val, key, check] of [
      ['حالات كل قسم', 'report_cases_by_department', 'group', 'day', 'group', /مرضى جدد[\s\S]*مرضى متابعة/],
      ['حالات كل طبيب', 'report_cases_by_doctor', 'group', 'total', 'group', /متوسط الحالة/],
      ['الخدمات الأكثر طلبًا', 'report_top_services', 'order', 'revenue', 'order', /الخدمة الأولى[\s\S]*كشف جلدية/],
      ['ساعات الذروة', 'report_peak_hours', null, null, null, /ذروة الأسبوع[\s\S]*الثلاثاء 6:00 م[\s\S]*خريطة الأسبوع/],
      ['متوسط قيمة الحالة', 'report_avg_case_value', 'dim', 'doctor', 'dim', /▲ \+70\.8% عن الشهر الماضي/],
      ['الخصومات حسب الموظف', 'report_discounts_by_employee', null, null, null, /تنبيه فقط: نسبة الخصم تتجاوز 8% لدى: مروة \(9\.1%\)/],
      ['عملاء لم يعودوا للمتابعة', 'report_lost_followups', null, null, null, /متابعات فائتة[\s\S]*F-5555/]]) {
      await clear(); await page.click(`.rs-item[data-title="${title}"]`); await page.waitForSelector('.rc-tw table');
      c = await lastCall(rpc); assert.equal(c[1].p_branch, 'b1', title);
      if (rpc !== 'report_lost_followups') assert.equal(c[1].p_filters.employee_id, '00000000-0000-4000-8000-0000000000e1', title + ': section employee');
      else assert(!('employee_id' in c[1].p_filters) && !(await page.locator('.rc-filters [data-f="employee"]').count()), 'follow-ups: no employee filter');
      assert.match(await v.innerText(), check, title);
      if (own) { await page.selectOption(`.rc-filters [data-f="${own}"]`, val); c = await lastCall(rpc); assert.equal(c[1].p_filters[key], val, title + ': own filter'); }
      await page.click('[data-act="csv"]'); await noScroll(title); await latin(title); if (rpc === 'report_peak_hours') await shot('6-peak-hours');
      await page.click('.rc-back[data-act="home"]'); await page.waitForSelector('.rs-bar');
    }
    // EXISTING reports open from the section with its period (clamped to a year for «منذ البداية») and come back
    await page.click('[data-rs="cal"]'); await page.click('[data-pre="all"]'); await page.click('[data-cal="ok"]');
    for (const [title, rpc] of [['الحالات حسب جهة الدفع', 'report_entity_profitability'],
      ['الحالات حسب مصدر المريض', 'report_patient_sources'], ['الغياب والإلغاء', 'report_no_show_by_doctor'], ['خدمات منفذة غير مفوترة', 'report_unbilled_services']]) {
      await clear(); await page.click(`.rs-item[data-title="${title}"]`); await page.waitForSelector('.rc-filters');
      await page.waitForFunction(n => window.calls.some(x => x[0] === n), rpc);
      c = await lastCall(rpc);
      const span = (new Date(c[1].p_to) - new Date(c[1].p_from)) / 864e5;
      assert(span <= 366 && c[1].p_branch === 'b1', title + ': a year at most, the section branch');
      await page.click('.rc-back[data-act="home"]'); await page.waitForSelector('.rs-bar');
    }
    await page.click('.rs-x[data-rs="home"]'); await page.waitForSelector('.rs-open-sec');

    // ── «توزيع الإيرادات» section: every distribution ──
    await page.click('.rs-open-sec[data-sec="dist"]'); await page.waitForSelector('.rs-item');
    assert.equal(await page.locator('h1').innerText(), 'توزيع الإيرادات');
    const dist = await page.locator('.rs-item').evaluateAll(e => e.map(x => [x.getAttribute('data-title'), x.tagName]));
    assert.deepEqual(dist.map(d => d[0]), ['ملخص توزيع الإيرادات', 'حسب القسم', 'حسب الطبيب', 'حسب الموظف', 'حسب الخدمة', 'حسب جهة الدفع', 'حسب طريقة الدفع', 'حسب مصدر المريض', 'حسب الفرع']);
    assert.deepEqual(await page.locator('.rs-item .rs-tag').allInnerTexts(), ['جديد', 'موجود', 'موجود', 'جديد', 'موجود', 'موجود', 'موجود', 'موجود', 'موجود']);
    assert.equal(dist[4][1], 'DIV', 'service_profit not allowed → locked, no button');
    assert.match(await page.locator('.rs-item[data-title="حسب الخدمة"]').innerText(), /غير متاح لك/);
    await page.click('[data-rs="cal"]'); await page.click('[data-pre="month"]'); await page.click('[data-cal="ok"]');
    for (const [title, rpc, n] of [['ملخص توزيع الإيرادات', 'report_revenue_by_doctor', 6], ['حسب الموظف', 'report_cases_by_employee', 5], ['حسب القسم', 'report_revenue_by_doctor', 5], ['حسب الطبيب', 'report_revenue_by_doctor', 5], ['حسب جهة الدفع', 'report_revenue_by_doctor', 5],
      ['حسب طريقة الدفع', 'report_cash_closing', 5], ['حسب مصدر المريض', 'report_patient_sources', 5], ['حسب الفرع', 'report_revenue_by_doctor', 5]]) {
      await clear(); await page.click(`.rs-item[data-title="${title}"]`);
      await page.waitForSelector('#rs-dist .rc-tw table');
      assert.equal((await callsOf(rpc)).length, n, title + ': the period + 4 months of trend');
      assert.equal(await page.locator('.rs-trend > div').count(), 4, title + ': monthly trend');
      assert(await page.locator('.rs-donut, .rc-hb').count() >= 1, title + ': chart');
      assert.equal((await page.locator('#rs-dist tfoot td').last().innerText()).trim(), '100%');
      await page.click('[data-act="xls"]');
      await noScroll(title); await latin(title); await shot('5-dist-' + rpc + '-' + n + '-' + title.length);
      if (title === 'حسب الطبيب') assert.match(await v.innerText(), /لا يدعم هذا التوزيع التصفية حسب: الموظف/);
      if (title === 'حسب الموظف') assert.doesNotMatch(await v.innerText(), /لا يدعم هذا التوزيع/);
      if (title === 'ملخص توزيع الإيرادات') { assert.match(await v.innerText(), /حسب جهة الدفع[\s\S]*حسب طريقة الدفع[\s\S]*الصافي حسب القسم/); assert.equal(await page.locator('.rs-donut').count(), 2); await shot('7-summary'); }
      await page.click('.rc-back[data-rs="sec"]'); await page.waitForSelector('.rs-item');
    }
    await page.click('.rs-item[data-title="حسب القسم"]'); await page.waitForSelector('#rs-dist table');
    await page.click('.rs-x[data-rs="home"]'); await page.waitForSelector('.rs-open-sec');
    assert.deepEqual(errors, []);
    console.log('PASS case statement sections (390): lazy plugin, home cards, ✕/back, calendar (presets, day, range, arrows, ✕, Esc), filters + grouping, search, 10 new reports with section filters + own filters + Excel, 4 existing reports clamped to a year with back, summary + 7 distributions (chart, table, trend, Excel), locked shows no button, digits 0-9.');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });

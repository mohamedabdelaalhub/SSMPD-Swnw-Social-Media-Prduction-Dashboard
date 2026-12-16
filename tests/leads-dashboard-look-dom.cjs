// «داشبورد الإدارة» new look (owner 2026-12-02 «موافق» on docs/ui-references/mockups/leads-dashboard-look.html; rules 8/9/10/11):
// the REAL render-leads.js + leads-dashboard-look.js + leads-revenue.js + leads-booking-funnel.js + roles.js in Chromium,
// as general_manager and super_admin (and customer_service, who also sees the tab), 1280 and 390:
//   - quick period pills «اليوم / آخر 7 أيام / الشهر ده / كل الوقت» each re-ask getLeadsStats with the right from/to, the pressed pill
//     is marked; «من / إلى» + «تطبيق» and «مسح الفلتر» still work;
//   - 4 tiles (open = hero, closed, booked, manual invoices + count); the overdue alert is one line and «اعرضهم» opens / closes the names;
//   - status distribution: one segmented bar + 3 groups, all 10 statuses with their counts; lead source bar + 3 tiles with %;
//   - manual invoices by employee and by department as rows (name, count, amount); revenue block and funnel step tiles still there;
//   - «تصدير إكسيل» works after load (old sheets kept); the activity report is still there with «تفاصيل»;
//   - English digits, no sideways scroll; an empty period says so.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
(async () => {
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  async function boot(role, width, opts) {
    const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; page.on("pageerror", (e) => errors.push(e.message));
    await page.route("**/*", (r) => { const u = new URL(r.request().url()); if (u.origin === "https://ld.test") { if (u.pathname === "/") return r.fulfill({ contentType: "text/html; charset=utf-8", body: '<html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="c"></main></body></html>' }); const f = path.resolve("." + u.pathname); if (f.startsWith(path.resolve("assets") + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
    await page.goto("https://ld.test/");
    for (const f of ["styles", "dashboard-theme", "leads-dashboard-look", "leads-revenue", "leads-booking-funnel"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
    await page.evaluate(({ role, opts }) => {
      window.calls = []; window.stats = []; window.sheets = []; window.SSMPDToast = { show() {} };
      window.XLSX = { utils: { book_new: () => ({}), aoa_to_sheet: (a) => a, book_append_sheet: (wb, s, n) => sheets.push([n, s]) }, writeFile: () => {} };
      window.SSMPDAuth = { currentAdmin: { id: "u1", name: "مدير", role, roles: [role], active: true } };
      const old = new Date(Date.now() - 3 * 86400000).toISOString();
      const full = { open: 6, closed: 135, booked: 202, total_income: 163345, invoices_count: 193,
        by_status: { new: 3, in_progress: 3, booked: 0, booked_on_system: 0, service_done: 202, interested_undecided: 0, rejected: 22, no_response: 111, invalid_number: 2, missing_data: 0 },
        by_acquisition_type: { organic: 118, ad: 190, unknown: 35 },
        income_by_employee: [{ employee_name: "غير معروف", invoices_count: 189, total: 158495 }, { employee_name: "موظف أ", invoices_count: 4, total: 4850 }],
        income_by_department: [{ department: "غير محدد", invoices_count: 192, total: 163145 }, { department: "الليزر", invoices_count: 1, total: 200 }] };
      const empty = { open: 6, closed: 135, booked: 202, total_income: 0, invoices_count: 0, by_status: {}, by_acquisition_type: {}, income_by_employee: [], income_by_department: [] };
      const q = () => { const o = { select() { return o; }, eq() { return o; }, order() { return o; }, limit() { return o; }, in() { return o; }, gte() { return o; }, lte() { return o; }, single() { return Promise.resolve({ data: null, error: null }); }, then(ok, bad) { return Promise.resolve({ data: [], error: null }).then(ok, bad); } }; return o; };
      window.SSMPDDb = new Proxy({
        listEmployees: async () => ({ employees: [] }), getAppSettings: async () => ({ leads_sla_hours: 24 }),
        listLeads: async (f) => f && f.status === "new" ? { leads: [{ id: "L1", customer_name: "عميل تجريبي أول", created_at: old }, { id: "L2", customer_name: "عميل تجريبي تاني", created_at: old }], total: 2 } : { leads: [], total: 0 },
        getLeadsStats: async (f) => { stats.push([f.from || "", f.to || ""]); return opts.empty ? empty : full; },
        client: { from: q, rpc: async (n, a) => { calls.push([n, a]);
            if (n === "lead_revenue_summary") return { data: { totals: { bookings: 2, collected: 4070, doctor: 600, referral: 0, platform: 204, supplies: 0, ads: 2275.33, net: 990.67 }, rows: [] }, error: null };
            if (n === "lead_booking_funnel_by") return { data: [{ label: "موظفة أ", leads: 180, booked: 117, attended: 116, paid: 115 }, { label: "موظفة ب", leads: 163, booked: 85, attended: 84, paid: 84 }], error: null };
            if (n === "leads_activity_report") return { data: { rows: [{ admin_id: "a1", name: "موظفة أ", status: 64, booking: 31, attempt: 142, total: 237, last_at: new Date().toISOString() }] }, error: null };
            return { data: [], error: null }; },
          functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {} }
      }, { get: (t, k) => (k in t ? t[k] : async () => ({})) });
    }, { role, opts: opts || {} });
    for (const f of ["roles", "finance/accounts-cards", "leads/leads-revenue", "leads/leads-booking-funnel", "leads/leads-dashboard-look", "leads/render-leads"]) await page.addScriptTag({ path: "assets/js/" + f + ".js" });
    await page.evaluate(() => SSMPDRenderLeads.render(document.getElementById("c")));
    await page.waitForTimeout(120);
    return { page, errors };
  }
  const cairo = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(Date.now() - 4 * 3600000)); // business day: ends 04:00 Cairo (owner 2026-12-04, same as the reports)
  try {
    for (const role of ["general_manager", "super_admin"]) for (const width of [1280, 390]) {
      const { page, errors } = await boot(role, width);
      await page.locator('[data-sub="dashboard"]').click();
      await page.waitForSelector("[data-ldl-kpis]");
      // tiles
      const kpis = await page.locator("[data-ldl-kpis]").innerText();
      for (const s of ["ليدز مفتوحة", "6", "ليدز مغلقة", "135", "تم الحجز", "202", "فواتير مسجّلة يدويًا", "163,345", "193 فاتورة"]) assert(kpis.includes(s), "tiles: " + s);
      assert.equal(await page.locator(".ldl-kpi.hero").count(), 1, "one hero tile");
      // alert toggle
      assert(await page.locator("[data-ldl-alert-list]").isHidden(), "names hidden first");
      assert((await page.locator("[data-ldl-alert]").innerText()).includes("2 ليدز جديدة من غير أي رد لأكتر من 24 ساعة"));
      await page.locator("[data-ldl-alert-toggle]").click(); assert(await page.locator("[data-ldl-alert-list]").isVisible(), "«اعرضهم» shows the names");
      assert((await page.locator("[data-ldl-alert-list]").innerText()).includes("عميل تجريبي أول"));
      await page.locator("[data-ldl-alert-toggle]").click(); assert(await page.locator("[data-ldl-alert-list]").isHidden(), "«اخفيهم» hides them");
      // status
      assert.equal(await page.locator("[data-ldl-status-row]").count(), 10, "all 10 statuses");
      const st = await page.locator("[data-ldl-status]").innerText();
      for (const s of ["343 ليد", "شغالة", "اتحجزت", "اتقفلت من غير حجز", "تم إجراء الخدمة", "202", "لا يوجد رد", "111", "مرفوض", "22", "رقم غير صحيح", "ناقص بيانات"]) assert(st.includes(s), "status: " + s);
      // source
      const src = await page.locator("[data-ldl-source]").innerText();
      for (const s of ["حالة المركز", "118", "34%", "إعلان", "190", "55%", "غير مصنّف", "35", "10%"]) assert(src.includes(s), "source: " + s);
      // manual invoices
      const emp = await page.locator("[data-ldl-by-employee]").evaluate((e) => e.textContent);
      for (const s of ["الفواتير المسجّلة يدويًا — حسب الموظف", "غير معروف", "189", "158,495 ج.م", "موظف أ", "4,850 ج.م"]) assert(emp.includes(s), "by employee: " + s);
      const dep = await page.locator("[data-ldl-by-department]").evaluate((e) => e.textContent);
      for (const s of ["حسب القسم", "غير محدد", "163,145 ج.م", "الليزر", "200 ج.م"]) assert(dep.includes(s), "by department: " + s);
      // revenue + funnel steps + activity still there
      await page.waitForSelector("[data-rev-calc]"); assert((await page.locator("[data-rev-calc]").innerText()).includes("4,070"), "revenue block kept");
      await page.waitForSelector("[data-f-steps]"); const steps = await page.locator("[data-f-steps]").innerText();
      for (const s of ["ليدز", "343", "اتحجز", "202", "59%", "حضر", "200", "99%", "دفع", "199", "100%"]) assert(steps.includes(s), "funnel step: " + s);
      await page.waitForSelector("[data-activity-open]"); assert(await page.locator("[data-activity-open]").first().isVisible(), "activity «تفاصيل» kept");
      // export after load
      assert(await page.locator("#ld-export-xlsx").isEnabled()); await page.locator("#ld-export-xlsx").click();
      const names = await page.evaluate(() => sheets.map((s) => s[0]));
      for (const n of ["ملخص", "توزيع الحالة", "الدخل حسب الموظف", "الدخل حسب القسم"]) assert(names.includes(n), "Excel sheet kept: " + n);
      assert(await page.locator("#ld-export-pdf").isEnabled(), "PDF kept");
      // pills
      const today = cairo();
      for (const [k, from] of [["today", today], ["week", null], ["month", today.slice(0, 8) + "01"], ["all", ""]]) {
        await page.locator('[data-ldl-period="' + k + '"]').click(); await page.waitForSelector("[data-ldl-kpis]");
        const last = await page.evaluate(() => stats[stats.length - 1]);
        if (from !== null) assert.equal(last[0], from, k + " from"); else assert(/^\d{4}-\d{2}-\d{2}$/.test(last[0]) && last[0] < today, "week from");
        assert.equal(last[1], k === "all" ? "" : today, k + " to");
        assert.equal(await page.locator('[data-ldl-period="' + k + '"]').getAttribute("aria-pressed"), "true", k + " pressed");
      }
      // manual dates + clear
      await page.fill("#ld-dash-from", "2026-11-01"); await page.fill("#ld-dash-to", "2026-11-29"); await page.locator("#ld-dash-apply").click(); await page.waitForSelector("[data-ldl-kpis]");
      assert.deepEqual(await page.evaluate(() => stats[stats.length - 1]), ["2026-11-01", "2026-11-29"], "manual dates");
      assert.equal(await page.locator("[data-ldl-period][aria-pressed=true]").count(), 0, "no pill pressed for a custom period");
      await page.locator("#ld-dash-clear").click(); await page.waitForSelector("[data-ldl-kpis]");
      assert.deepEqual(await page.evaluate(() => stats[stats.length - 1]), ["", ""], "clear filter");
      const body = await page.locator("#ld-dash-body").innerText();
      assert(!/[٠-٩]/.test(body + kpis), "English digits");
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), "no sideways scroll @" + width);
      assert.deepEqual(errors, [], role + " " + width); await page.close();
    }
    // customer service (sees the tab): same look, no revenue block, no activity report, pills work
    for (const width of [1280, 390]) { const { page, errors } = await boot("customer_service", width);
      await page.locator('[data-sub="dashboard"]').click(); await page.waitForSelector("[data-ldl-kpis]");
      assert.equal(await page.locator("[data-ld-revenue]").count(), 0, "CS: no revenue block"); assert.equal(await page.locator("#ld-activity").count(), 0, "CS: no activity report");
      assert.equal(await page.locator("[data-ldl-status-row]").count(), 10, "CS: statuses");
      await page.locator('[data-ldl-period="month"]').click(); await page.waitForSelector("[data-ldl-kpis]");
      assert.equal(await page.evaluate(() => stats[stats.length - 1][0]), cairo().slice(0, 8) + "01", "CS: month pill");
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), "CS: no sideways scroll @" + width);
      assert.deepEqual(errors, [], "CS " + width); await page.close(); }
    // empty period
    { const { page, errors } = await boot("general_manager", 1280, { empty: true });
      await page.locator('[data-sub="dashboard"]').click(); await page.waitForSelector("[data-ldl-kpis]");
      assert((await page.locator("[data-ldl-by-employee]").innerText()).includes("مفيش فواتير مرفوعة"), "empty list says so");
      assert.equal(await page.locator("[data-ldl-status-row]").count(), 10, "statuses still listed with 0");
      assert.deepEqual(errors, []); await page.close(); }
  } finally { await browser.close(); }
  console.log("PASS leads dashboard new look: period pills (4) + manual dates + clear, 4 tiles, overdue alert toggle, 10 statuses in 3 groups, source %, manual invoices by employee/department, revenue + funnel steps + activity kept, Excel/PDF; GM + super admin x 1280/390; customer service (no revenue/activity) x 1280/390; empty period.");
})().catch((e) => { console.error(e); process.exit(1); });

// Owner 2026-12-04 «عايز الارقام والمؤشرات دي تتحدث حسب اختياري للفترة» — «داشبورد الإدارة» in «إدارة الليدز والتواصل»
// (rule 9): the REAL render-leads.js + leads-dashboard-look.js in Chromium as super_admin and general_manager (money) and
// customer_service with the leads grant (counts only), 1280 / 390. Every chip and «تطبيق» asks leads_dashboard_kpis for the
// same from/to as the edge stats; the 4 tiles (open / closed / booked / manual invoices) CHANGE with the period and say which
// period («اليوم» / «آخر 7 أيام» / «الشهر ده» / «كل الوقت» / «من 01/11 إلى 29/11») instead of «الوضع الحالي»; status, source and
// invoice blocks follow too; Excel «ملخص» starts with «الفترة» and the PDF title line carries it; «اليوم» is the business day
// (04:00 Cairo). If the server function is missing the old figures stay with «الوضع الحالي» (no error for the user).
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
      window.calls = []; window.stats = []; window.kp = []; window.printed = []; window.sheets = []; window.SSMPDToast = { show() {} };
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
        getLeadsDashboardKpis: async (f) => { kp.push([f.from || "", f.to || ""]); if (opts.noKpis) throw new Error("function public.leads_dashboard_kpis does not exist");
          const n = !f.from && !f.to ? 0 : f.from === f.to ? 1 : f.from && f.from.endsWith("-01") && f.to && f.to.endsWith("-29") ? 3 : 2;
          const money = role !== "customer_service";
          return { open: [11, 2, 5, 7][n] , closed: [337, 1, 9, 30][n], booked: [40, 1, 4, 12][n], invoices_count: [5, 1, 3, 4][n], money_hidden: !money,
            total_income: money ? [6750, 500, 2100, 4400][n] : null, by_status: { new: [3, 1, 2, 2][n], service_done: [20, 0, 1, 4][n] }, by_acquisition_type: { organic: [9, 1, 2, 3][n], ad: [7, 1, 3, 4][n], unknown: 0 },
            income_by_employee: [{ employee_name: "موظف أ", uploaded_by_name: "مسؤول الصفحات", invoices_count: [5, 1, 3, 4][n], total: money ? [6750, 500, 2100, 4400][n] : null }], income_by_department: [{ department: "الليزر", invoices_count: [5, 1, 3, 4][n], total: money ? [6750, 500, 2100, 4400][n] : null }] }; },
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
  const bday = () => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date(Date.now() - 4 * 3600000));
  const tiles = async (page) => (await page.locator("[data-ldl-kpis]").innerText()).replace(/\s+/g, " ");
  try {
    for (const role of ["super_admin", "general_manager", "customer_service"]) for (const width of [1280, 390]) {
      const { page, errors } = await boot(role, width);
      await page.evaluate(() => { window.open = () => ({ document: { write: (h) => printed.push(h), close() {} }, focus() {}, print() {} }); });
      await page.locator('[data-sub="dashboard"]').click();
      await page.waitForSelector("[data-ldl-kpis]");
      const money = role !== "customer_service", tag = role + "@" + width;
      const expect = async (label, open, closed, booked, inv, income) => {
        const t = await tiles(page);
        for (const s of ["ليدز مفتوحة " + open, "ليدز مغلقة " + closed, "تم الحجز " + booked]) assert(t.includes(s), tag + " " + label + ": " + s + " in " + t);
        assert.equal((t.match(new RegExp(label, "g")) || []).length >= 3, true, tag + " caption «" + label + "» on the tiles: " + t);
        assert(!t.includes("الوضع الحالي"), tag + " no «الوضع الحالي»");
        if (money) assert(t.includes(income + " ج.م") && t.includes(inv + " فاتورة"), tag + " invoices " + t); else assert(t.includes("عدد الفواتير المسجّلة يدويًا " + inv) && !t.includes("ج.م"), tag + " counts only " + t);
      };
      // first load = whatever the screen opens with; then every chip
      const steps = [["today", "اليوم", 2, 1, 1, 1, "500"], ["week", "آخر 7 أيام", 5, 9, 4, 3, "2,100"], ["all", "كل الوقت", 11, 337, 40, 5, "6,750"]];
      for (const [k, label, o, c, b, i, m] of steps) {
        await page.locator('[data-ldl-period="' + k + '"]').click(); await page.waitForSelector("[data-ldl-kpis]"); await page.waitForTimeout(30);
        const last = await page.evaluate(() => kp[kp.length - 1]), st = await page.evaluate(() => stats[stats.length - 1]);
        assert.deepEqual(last, st, tag + " same period to both calls (" + k + ")");
        if (k === "today") assert.deepEqual(last, [bday(), bday()], tag + " «اليوم» = business day");
        await expect(label, o, c, b, i, m);
      }
      // status + source blocks follow the period (all time: new 3 / service_done 20, organic 9 / ad 7)
      const stTxt = await page.locator("[data-ldl-status]").innerText(); assert(stTxt.includes("23 ليد"), tag + " status total follows: " + stTxt.slice(0, 80));
      assert((await page.locator("[data-ldl-source]").innerText()).includes("يوم الشغل بيقفل 4 الفجر"), tag + " note explains the period");
      // owner 2026-12-04 «عايز الاتنين يبقوا ظاهرين»: the employee AND who uploaded
      assert.equal(await page.locator("[data-ldl-by-employee] [data-ldl-sub]").first().innerText(), "رفعها: مسؤول الصفحات", tag + " «رفعها» under the employee");
      // custom from/to + «تطبيق»
      await page.fill("#ld-dash-from", "2026-11-01"); await page.fill("#ld-dash-to", "2026-11-29"); await page.locator("#ld-dash-apply").click(); await page.waitForSelector("[data-ldl-kpis]"); await page.waitForTimeout(30);
      assert.deepEqual(await page.evaluate(() => kp[kp.length - 1]), ["2026-11-01", "2026-11-29"], tag + " custom period sent");
      await expect("من 01/11 إلى 29/11", 7, 30, 12, 4, "4,400");
      // exports carry the period
      await page.locator("#ld-export-xlsx").click();
      const sum = await page.evaluate(() => sheets.filter((s) => s[0] === "ملخص").pop()[1]);
      assert.deepEqual(sum[1], ["الفترة", "من 01/11 إلى 29/11"], tag + " Excel period row");
      assert.deepEqual(sum.slice(2, 5), [["ليدز مفتوحة", 7], ["ليدز مغلقة", 30], ["تم الحجز", 12]], tag + " Excel = tiles");
      await page.locator("#ld-export-pdf").click();
      const html = await page.evaluate(() => printed.join(""));
      assert(html.includes("الفترة: من 01/11 إلى 29/11"), tag + " PDF period");
      assert.deepEqual(errors, [], tag + " no page errors");
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), true, tag + " no sideways scroll");
      await page.close();
    }
    // server function missing → old figures + «الوضع الحالي», no error
    const { page, errors } = await boot("super_admin", 1280, { noKpis: true });
    await page.locator('[data-sub="dashboard"]').click(); await page.waitForSelector("[data-ldl-kpis]");
    const t = await tiles(page); assert(t.includes("ليدز مفتوحة 6") && t.includes("الوضع الحالي"), "fallback: " + t);
    assert.deepEqual(errors, []);
    console.log("PASS leads dashboard period (super_admin / GM / customer service × 1280/390): chips and custom dates send the same period to leads_dashboard_kpis and the stats, the 4 tiles change with the period and name it, «اليوم» = business day (04:00), status / source / invoices follow, counts only without a money role, Excel «الفترة» row + PDF period, fallback «الوضع الحالي» when the function is missing.");
  } finally { await browser.close(); }
})().catch((e) => { console.error(e); process.exit(1); });

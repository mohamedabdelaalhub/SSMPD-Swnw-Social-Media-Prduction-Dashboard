// «إيرادات العملاء المحتملين» (owner 2026-11-29, rules 9/11): the REAL render-leads.js + roles.js + leads-revenue.js in Chromium.
// general_manager and super_admin: «داشبورد الإدارة» shows the 4 approved tiles (bookings / collected / centre net / manually recorded
// invoices = the existing total_income), the definitions, «توزيع الإيرادات» rows; the date filter reaches lead_revenue_summary;
// each of the 4 «حسب …» buttons re-asks the server with its group and redraws (aria-pressed); an empty group says so; «تصدير إكسيل»
// adds the «إيرادات العملاء المحتملين» sheet; a server refusal shows a plain error. The old tiles / export buttons are still there.
// customer_service / reception: no revenue block and no lead_revenue_summary call. English digits, no sideways scroll @1280 / 390.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
(async () => {
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  async function boot(role, width, opts) {
    const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; page.on("pageerror", (e) => errors.push(e.message));
    await page.route("**/*", (r) => { const u = new URL(r.request().url()); if (u.origin === "https://rv.test") { if (u.pathname === "/") return r.fulfill({ contentType: "text/html; charset=utf-8", body: '<html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="c"></main></body></html>' }); const f = path.resolve("." + u.pathname); if (f.startsWith(path.resolve("assets") + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
    await page.goto("https://rv.test/"); for (const f of ["styles", "dashboard-theme", "leads-revenue"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
    await page.evaluate(({ role, opts }) => {
      window.calls = []; window.sheets = []; window.SSMPDToast = { show() {} };
      window.XLSX = { utils: { book_new: () => ({}), aoa_to_sheet: (a) => a, book_append_sheet: (wb, s, n) => sheets.push([n, s]) }, writeFile: () => {} };
      window.SSMPDAuth = { currentAdmin: { id: "u1", name: "مدير", role, roles: [role], active: true } };
      const data = {
        agent: { totals: { bookings: 42, leads: 40, collected: 38450, doctor: 13050, referral: 300, platform: 3200, supplies: 1800, ads: 5750, net: 14350 },
          rows: [{ key: "a1", label: "منى", bookings: 18, collected: 16200, doctor: 6900, referral: 100, platform: 500, supplies: 700, ads: 2000, net: 6000 },
                 { key: "", label: "دون موظف مسؤول", bookings: 10, collected: 2400, doctor: 1600, referral: 0, platform: 0, supplies: 150, ads: 2250, net: -1600 }] },
        department: { totals: { bookings: 42, collected: 38450, net: 21900 }, rows: [{ key: "جلدية", label: "جلدية", bookings: 20, collected: 20000, doctor: 8000, net: 12000 }] },
        source: { totals: { bookings: 42, collected: 38450, net: 21900 }, rows: [{ key: "whatsapp", label: "whatsapp", bookings: 30, collected: 30000, doctor: 9000, net: 21000 }] },
        campaign: { totals: { bookings: 0, collected: 0, net: 0 }, rows: [] } };
      const q = () => { const o = { select() { return o; }, eq() { return o; }, order() { return o; }, limit() { return o; }, in() { return o; }, gte() { return o; }, lte() { return o; }, single() { return Promise.resolve({ data: null, error: null }); }, then(ok, bad) { return Promise.resolve({ data: [], error: null }).then(ok, bad); } }; return o; };
      window.SSMPDDb = new Proxy({
        listEmployees: async () => ({ employees: [] }), listLeads: async () => ({ leads: [], total: 0 }), getAppSettings: async () => ({}),
        getLeadsStats: async () => ({ open: 142, closed: 87, booked: 58, total_income: 96400, by_status: {}, by_acquisition_type: {}, income_by_employee: [], income_by_department: [] }),
        client: { from: q, rpc: async (n, a) => { calls.push([n, a]); if (n !== "lead_revenue_summary") return { data: [], error: null };
            if (opts.refuse) return { data: null, error: { code: "42501", message: "إيرادات العملاء المحتملين متاحة للمدير العام ومدير النظام فقط" } };
            return { data: data[a.p_group], error: null }; },
          functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {} }
      }, { get: (t, k) => (k in t ? t[k] : async () => ({})) });
    }, { role, opts: opts || {} });
    for (const f of ["roles", "finance/accounts-cards", "leads/leads-revenue", "leads/leads-dashboard-look", "leads/render-leads"]) await page.addScriptTag({ path: "assets/js/" + f + ".js" });
    await page.evaluate(() => SSMPDRenderLeads.render(document.getElementById("c")));
    await page.waitForTimeout(150);
    return { page, errors };
  }
  try {
    for (const role of ["general_manager", "super_admin"]) for (const width of [1280, 390]) {
      const { page, errors } = await boot(role, width);
      await page.locator('[data-sub="dashboard"]').click();
      await page.fill("#ld-dash-from", "2026-11-01"); await page.fill("#ld-dash-to", "2026-11-29"); await page.locator("#ld-dash-apply").click();
      await page.waitForSelector("[data-rev-row]");
      const tiles = await page.locator("[data-rev-tiles]").innerText();
      for (const s of ["حجوزات العملاء المحتملين", "42", "إجمالي الإيرادات المحصّلة", "38,450", "صافي ربح المركز", "14,350", "فواتير مسجّلة يدويًا", "96,400", "مستحقات الأطباء وعمولة المنصات",
        "تكلفة المستلزمات:", "تكلفة الإعلانات:"]) assert(tiles.includes(s), role + " tiles: " + s);
      // calculation strip (2026-12-01): collected − doctor − commissions − supplies − ads = net
      const calc = await page.locator("[data-rev-calc]").innerText();
      for (const s of ["الإيرادات المحصّلة", "38,450", "مستحقات الأطباء", "−13,050", "عمولات المنصات والإحالة", "−3,500", "تكلفة المستلزمات", "−1,800", "تكلفة الإعلانات", "−5,750", "14,350"]) assert(calc.includes(s), "calc: " + s);
      assert(await page.locator("[data-rev-calc] .neg b").first().evaluate((b) => getComputedStyle(b).color) === "rgb(208, 64, 42)", "deductions red");
      assert(await page.locator("text=متاحة للمدير العام ومدير النظام فقط").isVisible());
      const last = await page.evaluate(() => calls.filter((c) => c[0] === "lead_revenue_summary").pop()[1]);
      assert.deepEqual(last, { p_from: "2026-11-01", p_to: "2026-11-29", p_group: "agent" }, "date filter + default group");
      assert.equal(await page.locator("[data-rev-row]").count(), 2);
      const rowsText = await page.locator("[data-rev-rows]").evaluate((e) => e.textContent);
      for (const s of ["دون موظف مسؤول", "مستحقات الأطباء والعمولات", "المستلزمات", "الإعلانات", "7,500", "700", "2,000", "6,000", "−1,600"]) assert(rowsText.includes(s), "rows: " + s);
      assert.equal(await page.locator("[data-rev-row] .bad").count(), 1, "the negative net is marked");
      assert.equal(await page.locator("[data-rev-row] .bad").evaluate((b) => getComputedStyle(b).color), "rgb(208, 64, 42)", "negative net red");
      // each «حسب …» button
      for (const [g, expect] of [["department", "جلدية"], ["source", "واتساب"], ["agent", "منى"]]) {
        await page.locator('[data-rev-group="' + g + '"]').click();
        await page.waitForFunction((g) => document.querySelector('[data-rev-group="' + g + '"]').getAttribute("aria-pressed") === "true", g);
        assert.equal(await page.evaluate(() => calls.filter((c) => c[0] === "lead_revenue_summary").pop()[1].p_group), g);
        assert((await page.locator("[data-rev-rows]").innerText()).includes(expect), g + " rows");
      }
      await page.locator('[data-rev-group="campaign"]').click(); await page.waitForSelector("[data-rev-empty]");
      await page.locator('[data-rev-group="agent"]').click(); await page.waitForSelector("[data-rev-row]");
      // Excel
      await page.locator("#ld-export-xlsx").click();
      const sh = await page.evaluate(() => sheets.map((s) => s[0]));
      assert(sh.includes("إيرادات العملاء المحتملين") && sh.includes("ملخص"), "Excel sheet added, old sheets kept: " + sh.join(","));
      const rev = await page.evaluate(() => sheets.find((s) => s[0] === "إيرادات العملاء المحتملين")[1]);
      assert(JSON.stringify(rev).includes("صافي ربح المركز") && JSON.stringify(rev).includes("14350") && JSON.stringify(rev).includes("تكلفة الإعلانات") && JSON.stringify(rev).includes("5750"), "Excel has supplies / ads / net");
      assert(await page.locator("#ld-export-pdf").isVisible(), "PDF export kept");
      assert(!/[٠-٩]/.test(await page.locator("#ld-dash-body").innerText()), "English digits");
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), "no sideways scroll @" + width);
      assert.deepEqual(errors, [], role + " " + width); await page.close();
    }
    // server refusal → plain error, nothing else breaks
    { const { page, errors } = await boot("general_manager", 1280, { refuse: true });
      await page.locator('[data-sub="dashboard"]').click(); await page.waitForSelector(".ld-rev-note.err");
      assert((await page.locator(".ld-rev-note.err").innerText()).includes("متاحة للمدير العام ومدير النظام فقط"));
      assert(await page.locator("#ld-export-xlsx").isVisible()); assert.deepEqual(errors, []); await page.close(); }
    // customer service / reception: no revenue block, no call
    for (const role of ["customer_service", "reception"]) {
      const { page, errors } = await boot(role, 1280);
      const dash = page.locator('[data-sub="dashboard"]');
      if (await dash.count()) { await dash.click(); await page.waitForTimeout(300); }
      assert.equal(await page.locator("[data-ld-revenue]").count(), 0, role + ": no revenue block");
      assert.equal(await page.evaluate(() => calls.filter((c) => c[0] === "lead_revenue_summary").length), 0, role + ": no summary call");
      assert.deepEqual(errors, [], role); await page.close();
    }
  } finally { await browser.close(); }
  console.log("PASS lead revenue: manager tiles + definitions + calc strip (supplies / ads) + rows (fees, supplies, ads, red negative net), date filter, 4 «حسب» buttons, empty group, Excel sheet, refusal; no block for customer_service / reception; GM + super admin x 2 widths.");
})().catch((e) => { console.error(e); process.exit(1); });

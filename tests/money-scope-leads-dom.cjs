// «فصل الأرقام المالية» PR1 (owner 2026-12-01, rules 9/10/11): the REAL render-leads.js + leads-latest-booking.js + db.js in Chromium,
// fed with what the NEW server sends per role.
//   customer_service, lead file: «آخر حجز» shows «عدد الزيارات» only (no «إجمالي المحصّل», no «تاريخ آخر تحصيل», no «ج.م»);
//     «فاتورة الخدمة» lists the uploaded invoice as «فاتورة مرفوعة» + service + date without an amount; «رفع الفاتورة (وإقفال الخدمة)»
//     still uploads (FormData reaches uploadLeadInvoice with the lead id + amount + file); ✕ closes.
//   reception, lead file: the amounts are still shown (server sends them).
//   db.js listLeadInvoices goes through rpc('lead_invoice_rows', {p_lead}).
//   leads dashboard, archive-grant page manager (money_hidden): «عدد الفواتير المسجّلة يدويًا» tile with the count, «الفواتير حسب
//     الموظف / القسم» with counts and no money column, Excel sheets and PDF without amounts; GM (money): unchanged tiles / columns.
//   English digits, no sideways scroll @1280 / 390. SHOTS=<dir> saves screenshots.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const SHOTS = process.env.SHOTS || "";
(async () => {
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  async function boot(role, width, opts) {
    const page = await browser.newPage({ viewport: { width, height: 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await page.route("**/*", (r) => { const u = new URL(r.request().url()); if (u.origin === "https://ms.test") { if (u.pathname === "/") return r.fulfill({ contentType: "text/html; charset=utf-8", body: '<html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="c"></main></body></html>' }); const f = path.resolve("." + u.pathname); if (f.startsWith(path.resolve("assets") + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
    await page.goto("https://ms.test/"); for (const f of ["styles", "dashboard-theme", "leads-latest-booking"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
    await page.evaluate(({ role, opts }) => {
      window.calls = []; window.sheets = []; window.uploads = []; window.printed = ""; window.SSMPDToast = { show() {} };
      window.XLSX = { utils: { book_new: () => ({}), aoa_to_sheet: (a) => a, book_append_sheet: (wb, s, n) => sheets.push([n, s]) }, writeFile: () => {} };
      window.open = () => ({ document: { write: (h) => { printed += h; }, close() {} }, focus() {}, print() {} });
      window.SSMPDAuth = { currentAdmin: { id: "A1", name: "موظف", role, roles: [role], active: true, has_leads_archive_access: !!opts.grant } };
      const now = new Date().toISOString();
      const lead = { id: "L1", customer_name: "منى", phone_raw: "01012345678", source: "whatsapp", current_status: "service_done", priority: "normal", patient_type: "existing", patient_id: "P1", created_at: now, assigned_to: "A1" };
      const booking = { found: true, appointment_id: "3f2a9c41-1b2c-4d5e-8f90-a1b2c3d4e5f6", workspace_id: "W1", number: "3F2A9C41", service: "كشف جلدية", doctor: "د. سامي", day: "2026-12-03", time: "19:30", status: "completed", status_label: "تمت", auto: false, linked: true };
      const money = opts.money;
      const q = () => { const o = { select() { return o; }, eq() { return o; }, order() { return o; }, limit() { return o; }, in() { return o; }, gte() { return o; }, lte() { return o; }, single() { return Promise.resolve({ data: lead, error: null }); }, then(ok, bad) { return Promise.resolve({ data: [], error: null }).then(ok, bad); } }; return o; };
      const client = { from: q, rpc: async (n, a) => { calls.push([n, a]);
          if (n === "lead_latest_booking") return { data: booking, error: null };
          if (n === "lead_collected") return { data: money ? { collected: 1200, visits: 2, last_collected_at: "2026-12-03" } : { visits: 2, money_hidden: true }, error: null };
          if (n === "lead_invoice_rows") return { data: [money ? { id: "I1", lead_id: "L1", amount: 750, service_name: "كشف جلدية", uploaded_at: now } : { id: "I1", lead_id: "L1", service_name: "كشف جلدية", uploaded_at: now }], error: null };
          if (n === "lead_revenue_summary") return { data: { totals: { bookings: 0, collected: 0, net: 0 }, rows: [] }, error: null };
          return { data: [], error: null }; },
        functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {} };
      window.supabase = { createClient: () => client };
      window.SSMPD_CONFIG = window.SSMPD_CONFIG || { supabase: { url: "https://x.test", anonKey: "k" } };
      window.__stats = money
        ? { open: 142, closed: 87, booked: 58, total_income: 96400, invoices_count: 31, by_status: { booked: 58 }, by_acquisition_type: { ad: 90, organic: 52 },
            income_by_employee: [{ employee_id: "a1", employee_name: "منى", total: 60400, invoices_count: 20 }], income_by_department: [{ department: "جلدية", total: 96400, invoices_count: 31 }] }
        : { open: 142, closed: 87, booked: 58, money_hidden: true, invoices_count: 31, by_status: { booked: 58 }, by_acquisition_type: { ad: 90, organic: 52 },
            income_by_employee: [{ employee_id: "a1", employee_name: "منى", invoices_count: 20 }], income_by_department: [{ department: "جلدية", invoices_count: 31 }] };
      window.__client = client;
    }, { role, opts: opts || {} });
    // the REAL db.js (listLeadInvoices through the RPC), then the screens on top of it
    await page.addScriptTag({ path: "assets/js/db.js" });
    await page.evaluate(() => {
      const real = window.SSMPDDb; real.client = __client;
      window.SSMPDDb = new Proxy(real, { get: (t, k) => {
        if (k === "client") return __client;
        if (k === "listLeadInvoices") return (id) => Promise.resolve(__client.rpc("lead_invoice_rows", { p_lead: id })).then((r) => { if (r.error) throw r.error; return r.data || []; });
        if (k === "getLeadsStats") return async () => __stats;
        if (k === "uploadLeadInvoice") return async (fd) => { uploads.push(Object.fromEntries([...fd.entries()].map(([a, b]) => [a, typeof b === "string" ? b : "FILE:" + b.name]))); return { invoice: { id: "I2" } }; };
        if (k === "listEmployees") return async () => ({ employees: [] });
        if (k === "listLeads") return async () => ({ leads: [], total: 0 });
        if (k === "logUsageActivity" || k === "logExport") return () => Promise.resolve();
        if (k in t && typeof t[k] !== "function") return t[k];
        if (["listLeadAttempts", "listLeadStatusLog", "listAdmins"].includes(k)) return async () => [];
        return async () => ({});
      } });
    });
    for (const f of ["roles", "finance/accounts-cards", "leads/leads-revenue", "leads/leads-latest-booking", "leads/leads-dashboard-look", "leads/render-leads"]) await page.addScriptTag({ path: "assets/js/" + f + ".js" });
    return { page, errors };
  }
  const shot = async (page, name) => { if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await page.screenshot({ path: path.join(SHOTS, name + ".png"), fullPage: false }); } };
  try {
    // db.js wiring
    const dbsrc = fs.readFileSync("assets/js/db.js", "utf8");
    assert.match(dbsrc, /listLeadInvoices: function \(leadId\) \{\s*return handle\(client\.rpc\("lead_invoice_rows", \{ p_lead: leadId \}\)\)/, "db.js reads invoices through lead_invoice_rows");
    assert.doesNotMatch(dbsrc, /from\("lead_invoices"\)/, "no direct lead_invoices read left in db.js");

    // 1) lead file per role
    for (const [role, money] of [["customer_service", false], ["reception", true]]) for (const width of [1280, 390]) {
      const { page, errors } = await boot(role, width, { money });
      await page.evaluate(() => SSMPDRenderLeads.openLeadById("L1"));
      await page.waitForSelector("[data-ld-lb-money]:not([hidden])");
      const card = await page.locator("[data-ld-last-booking]").innerText();
      assert(card.includes("عدد الزيارات") && card.includes("2"), role + ": visits");
      if (money) { assert(card.includes("إجمالي المحصّل من العميل") && card.includes("1,200 ج.م") && card.includes("تاريخ آخر تحصيل"), "reception keeps the amount"); }
      else { assert(!/إجمالي المحصّل|تاريخ آخر تحصيل|ج\.م/.test(card), "CS: no amount in «آخر حجز»"); }
      const modalText = await page.locator(".modal").innerText();
      assert(modalText.includes("فاتورة الخدمة (1)") && modalText.includes("كشف جلدية"), role + ": invoice listed");
      if (money) assert(modalText.includes("750 ج.م"), "reception: invoice amount"); else {
        assert.equal(await page.locator("[data-ld-inv-no-amount]").innerText(), "فاتورة مرفوعة"); assert(!/750|ج\.م/.test(modalText), "CS: no amount in the lead file");
      }
      assert.deepEqual(await page.evaluate(() => calls.filter((c) => c[0] === "lead_invoice_rows").map((c) => c[1])), [{ p_lead: "L1" }], "invoices through the RPC");
      assert(!/[٠-٩]/.test(modalText), "English digits");
      assert(await page.locator(".modal").evaluate((m) => m.scrollWidth <= m.clientWidth + 1), "no sideways scroll @" + width);
      if (width === 1280 && SHOTS) {
        fs.mkdirSync(SHOTS, { recursive: true });
        await page.locator("[data-ld-last-booking]").screenshot({ path: path.join(SHOTS, "after-lead-card-" + role + ".png") });
        await page.locator("#iv-save").evaluate((b) => b.closest("div[style*='border-top']").setAttribute("data-shot-inv", ""));
        await page.locator("[data-shot-inv]").screenshot({ path: path.join(SHOTS, "after-lead-invoices-" + role + ".png") });
      }
      // «رفع الفاتورة» still works (rule 9 / 11)
      await page.fill("#iv-amount", "300"); await page.fill("#iv-service", "متابعة");
      await page.setInputFiles("#iv-file", { name: "inv.png", mimeType: "image/png", buffer: Buffer.from([137, 80, 78, 71]) });
      // owner 2026-12-04 «تمام»: the department is required — no department → refused before upload; a service name pre-picks it
      await page.locator("#iv-save").click();
      assert.equal(await page.locator("#iv-status").innerText(), "اختار القسم", role + " department required");
      assert.equal(await page.evaluate(() => uploads.length), 0, role + " nothing uploaded without a department");
      await page.fill("#iv-service", "ليزر تجميلي"); assert.equal(await page.locator("#iv-dept").inputValue(), "الليزر", role + " guessed from the service name");
      await page.fill("#iv-service", "كشف استشاري مخ واعصاب"); assert.equal(await page.locator("#iv-dept").inputValue(), "مخ وأعصاب", role + " follows the service name");
      await page.selectOption("#iv-dept", "باطنة"); await page.fill("#iv-service", "متابعة"); assert.equal(await page.locator("#iv-dept").inputValue(), "باطنة", role + " a chosen department is kept");
      await page.locator("#iv-save").click();
      await page.waitForFunction(() => uploads.length === 1);
      const up = await page.evaluate(() => uploads[0]);
      assert.equal(up.lead_id, "L1"); assert.equal(up.amount, "300"); assert.equal(up.service_name, "متابعة"); assert.equal(up.file, "FILE:inv.png"); assert.equal(up.department, "باطنة", role + " department sent");
      // ✕ closes (rule 10)
      if (await page.locator(".modal-close").count()) { await page.locator(".modal-close").first().click(); }
      await page.waitForFunction(() => !document.querySelector(".modal"));
      assert.deepEqual(errors, [], role + " " + width); await page.close();
    }

    // 2) leads dashboard
    for (const [label, role, opts] of [["customer_service+grant", "customer_service", { grant: true, money: false }], ["general_manager", "general_manager", { money: true }]]) for (const width of [1280, 390]) {
      const { page, errors } = await boot(role, width, opts);
      await page.evaluate(() => SSMPDRenderLeads.render(document.getElementById("c")));
      await page.locator('[data-sub="dashboard"]').click();
      await page.waitForSelector("#ld-dash-body [data-ldl-kpis]");
      const body = await page.locator("#ld-dash-body").innerText();
      for (const s of ["ليدز مفتوحة", "142", "ليدز مغلقة", "87", "تم الحجز", "58"]) assert(body.includes(s), label + " counts: " + s);
      if (opts.money) {
        for (const s of ["فواتير مسجّلة يدويًا", "96,400 ج.م", "الفواتير المسجّلة يدويًا — حسب الموظف", "60,400 ج.م", "الفواتير المسجّلة يدويًا — حسب القسم", "إجمالي الدخل"]) assert(body.includes(s), "GM: " + s);
      } else {
        for (const s of ["عدد الفواتير المسجّلة يدويًا", "31", "الفواتير المسجّلة يدويًا — حسب الموظف", "الفواتير المسجّلة يدويًا — حسب القسم", "عدد الفواتير", "20"]) assert(body.includes(s), "grant: " + s);
        assert(!/ج\.م|إجمالي الدخل|96,400|60,400|الدخل حسب/.test(body), "grant holder: no money on the dashboard");
        assert.equal(await page.locator("[data-ldl-by-employee] .amt").count(), 0, "employee list: name + count only");
      }
      assert(!/[٠-٩]/.test(body), "English digits");
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), "no sideways scroll @" + width);
      if (width === 1280) await shot(page, "after-dashboard-" + label.replace(/[^a-z_]+/g, "-"));
      // Excel + PDF buttons (rule 9)
      await page.locator("#ld-export-xlsx").click();
      const sh = await page.evaluate(() => sheets);
      const names = sh.map((s) => s[0]);
      if (opts.money) { assert(names.includes("الدخل حسب الموظف") && names.includes("الدخل حسب القسم")); assert(JSON.stringify(sh).includes("96400")); }
      else {
        assert(names.includes("الفواتير حسب الموظف") && names.includes("الفواتير حسب القسم") && names.includes("ملخص"), "grant sheets: " + names.join(","));
        assert(!/96400|60400|إجمالي الدخل|فواتير مسجّلة يدويًا"/.test(JSON.stringify(sh)), "Excel without amounts");
        assert.deepEqual(sh.find((s) => s[0] === "الفواتير حسب الموظف")[1], [["الموظف", "عدد الفواتير"], ["منى", 20]]);
      }
      await page.locator("#ld-export-pdf").click();
      const pdf = await page.evaluate(() => printed);
      if (opts.money) assert(pdf.includes("96400 ج.م") && pdf.includes("الدخل حسب الموظف"), "GM PDF keeps money");
      else { assert(pdf.includes("عدد الفواتير المسجّلة يدويًا") && pdf.includes("الفواتير حسب الموظف") && pdf.includes("الفواتير حسب القسم")); assert(!/ج\.م|96400|60400|الإجمالي/.test(pdf), "PDF without amounts"); }
      assert.deepEqual(errors, [], label + " " + width); await page.close();
    }
  } finally { await browser.close(); }
  console.log("PASS money scope leads DOM: CS lead file without amounts (visits only, «فاتورة مرفوعة»), reception keeps amounts, upload + ✕ work, invoices via lead_invoice_rows; dashboard counts-only for a non-finance archive grant (tiles, tables, Excel, PDF), GM unchanged; 2 widths.");
})().catch((e) => { console.error(e); process.exit(1); });

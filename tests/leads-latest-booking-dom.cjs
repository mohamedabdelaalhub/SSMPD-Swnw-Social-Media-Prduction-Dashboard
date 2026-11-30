// «ربط الليدز بالحجز» (owner 2026-11-29, rules 9/10/11): in the real lead modal (render-leads.js) for customer_service and reception,
// the «آخر حجز» card reads lead_latest_booking for THIS lead and shows number / service / doctor / day / time / status in English digits;
// the «اتسجّلت أوتوماتيك من حجز الاستقبال» badge sits next to the status; the manual status select, «حفظ» and ✕ are still there;
// «عرض الحجز» calls the real SSMPDReception.openAppointment (reception-workspace.js) → reception nav clicked, the modal closes, and
// the reception screen then loads exactly that day; no booking → plain empty text; refused RPC → plain text, no button;
// a role that cannot see «reception_services» gets no «عرض الحجز». 2 roles x 2 widths.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
(async () => {
  const { chromium } = require("playwright"); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  try {
    for (const role of ["customer_service", "reception"]) for (const width of [1280, 390]) {
      const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; page.on("pageerror", (e) => errors.push(e.message));
      await page.route("**/*", (r) => { const u = new URL(r.request().url()); if (u.origin === "https://lb.test") { if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<html lang="ar" dir="rtl"><body><nav><button data-goto="reception_services" type="button">الاستقبال</button></nav><main id="view-container"></main><div id="rx-host"></div></body></html>' }); const f = path.resolve("." + u.pathname); if (f.startsWith(path.resolve("assets") + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
      await page.goto("https://lb.test/"); for (const f of ["styles", "dashboard-theme", "leads-latest-booking"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
      await page.evaluate((role) => {
        window.calls = []; window.navClicks = 0; window.snap = []; window.toasts = []; window.SSMPDToast = { show: (x) => toasts.push(x) };
        document.querySelector('[data-goto="reception_services"]').addEventListener("click", () => { navClicks++; });
        const now = new Date().toISOString();
        const leads = { L1: { id: "L1", customer_name: "منى", phone_raw: "01012345678", source: "whatsapp", current_status: "booked_on_system", priority: "normal", patient_type: "existing", created_at: now, booking_reference: "RX-x" },
          L2: { id: "L2", customer_name: "سارة", phone_raw: "01099998888", source: "messenger", current_status: "new", priority: "normal", patient_type: "new", created_at: now },
          L3: { id: "L3", customer_name: "هبة", phone_raw: "01111111111", source: "whatsapp", current_status: "new", priority: "normal", patient_type: "new", created_at: now } };
        window.linkedL2 = null;
        const sug = { found: true, appointment_id: "9f2a9c41-1b2c-4d5e-8f90-a1b2c3d4e5f6", number: "A1B2C3D4", service: "كشف", doctor: "د. سامي", day: "2026-12-01", time: "17:30", status: "booked", status_label: "محجوز", patient_masked: "س*** ع***", file_no: "P-2026-000123" };
        leads.L4 = { id: "L4", customer_name: "عميل", phone_raw: "01222222222", source: "whatsapp", current_status: "new", priority: "normal", patient_type: "new", created_at: now };
        const booking = { found: true, appointment_id: "3f2a9c41-1b2c-4d5e-8f90-a1b2c3d4e5f6", workspace_id: "W1", number: "3F2A9C41", service: "كشف جلدية", doctor: "د. سامي",
          day: "2026-12-03", time: "19:30", status: "booked", status_label: "محجوز", auto: true, linked: true };
        const q = () => { const st = {}; const o = { select() { return o; }, eq(k, v) { st[k] = v; return o; }, single() { return Promise.resolve({ data: leads[st.id], error: null }); }, order() { return o; }, limit() { return o; }, in() { return o; }, then(ok, bad) { return Promise.resolve({ data: [], error: null }).then(ok, bad); } }; return o; };
        window.SSMPDAuth = { currentAdmin: { id: "A1", name: "موظف", role } };
        window.canReception = true;
        window.SSMPDDb = { client: { from: q, rpc: async (n, a) => { calls.push([n, a]); if (n === "lead_phone_booking_suggestion") return { data: (a.p_lead === "L2" && !linkedL2) || a.p_lead === "L4" ? sug : { found: false }, error: null };
              if (n === "lead_link_booking_by_phone") { linkedL2 = Object.assign({}, booking, { appointment_id: sug.appointment_id, number: "A1B2C3D4", auto: false, link_by: "phone_confirmed", confirmed_by: "موظف" }); return { data: linkedL2, error: null }; }
              if (n === "lead_dismiss_booking_suggestion") return { data: { dismissed: true }, error: null };
              if (n === "lead_phone_booking_suggestions") return { data: a.p_leads.filter((x) => x === "L4"), error: null };
              if (n === "lead_collected") return { data: a.p_lead === "L1" ? { collected: 1200, visits: 2, last_collected_at: "2026-12-03" } : { collected: 0, visits: 0, last_collected_at: null }, error: null };
              if (n !== "lead_latest_booking") return { data: null };
              if (a.p_lead === "L1") return { data: booking, error: null }; if (a.p_lead === "L2") return { data: linkedL2 || { found: false }, error: null }; if (a.p_lead === "L4") return { data: { found: false }, error: null };
              return { data: null, error: { code: "42501", message: "الليد ده مش متاح لحسابك" } }; },
            functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {} },
          listLeadAttempts: async () => [], listLeadStatusLog: async () => [], listLeadInvoices: async () => [], listEmployees: async () => [], listAdmins: async () => [],
          receptionWorkspaces: async () => [{ id: "W0", mode: "trial" }, { id: "W1", mode: "live" }],
          receptionSnapshot: (w, f, t) => { snap.push([w, f, t]); return new Promise(() => {}); } };
        window.SSMPDRoles = { hasRole: (a, r) => a.role === r, hasAnyRole: (a, rs) => rs.indexOf(a.role) !== -1, rolesOf: (a) => [a.role],
          canSeeTab: (a, t) => t === "reception_services" ? canReception : true, isNursingDayOnly: () => false, isControlledFinance: () => false };
      }, role);
      await page.addScriptTag({ path: "assets/js/leads-latest-booking.js" });
      await page.addScriptTag({ path: "assets/js/render-leads.js" });
      await page.addScriptTag({ path: "assets/js/reception-workspace.js" });

      // L1: automatic booking
      await page.evaluate(() => SSMPDRenderLeads.openLeadById("L1")); await page.waitForSelector("[data-ld-last-booking] .ld-lb-grid");
      const card = await page.locator("[data-ld-last-booking]").innerText();
      for (const s of ["آخر حجز", "تم الربط تلقائيًا — نفس ملف المريض", "3F2A9C41", "كشف جلدية", "د. سامي", "7:30 م", "محجوز", "ديسمبر", "2026"]) assert(card.includes(s), "card shows " + s + " @" + role);
      await page.waitForSelector("[data-ld-lb-money]:not([hidden])");
      const money = await page.locator("[data-ld-lb-money]").innerText();
      for (const m of ["إجمالي المحصّل من العميل", "1,200 ج.م", "عدد الزيارات", "2", "تاريخ آخر تحصيل", "2026-12-03"]) assert(money.includes(m), "collected shows " + m);
      assert(!/مستحقات|صافي/.test(await page.locator("[data-ld-last-booking]").innerText()), "no doctor fee / net in the lead file");
      assert.equal(await page.locator("[data-ld-lb-open]").innerText(), "عرض الحجز", "button renamed");
      assert(!/[٠-٩]/.test(card), "English digits");
      assert.deepEqual(await page.evaluate(() => calls.filter((c) => c[0] === "lead_latest_booking").map((c) => c[1])), [{ p_lead: "L1" }], "RPC for this lead only");
      assert.deepEqual(await page.evaluate(() => calls.filter((c) => c[0] === "lead_collected").map((c) => c[1])), [{ p_lead: "L1" }], "collected RPC for this lead only");
      assert.equal(await page.locator("[data-ld-lb-auto]").innerText(), "اتسجّلت أوتوماتيك من حجز الاستقبال");
      assert.equal(await page.locator("#lm-status").inputValue(), "booked_on_system", "manual status select kept");
      assert(await page.locator("#lm-save-status").isVisible(), "«حفظ» kept"); assert(await page.locator(".modal-close").isVisible(), "✕ visible (rule 10)");
      assert(await page.locator(".modal").evaluate((m) => m.scrollWidth <= m.clientWidth + 1), "no sideways scroll in the modal @" + width);
      // «عرض الحجز» → real openAppointment
      await page.locator("[data-ld-lb-open]").click();
      await page.waitForFunction(() => navClicks === 1);
      assert.equal(await page.locator(".modal").count(), 0, "lead modal closed after «عرض الحجز»");
      await page.evaluate(() => SSMPDReception.render(document.getElementById("rx-host")));
      assert.deepEqual(await page.evaluate(() => snap[snap.length - 1]), ["W1", "2026-12-03", "2026-12-03"], "reception loads the live workspace on the booking day");

      // ✕ closes (rule 10) — L2: no booking yet
      await page.evaluate(() => SSMPDRenderLeads.openLeadById("L2")); await page.waitForSelector("[data-ld-last-booking] .ld-lb-empty:not(:empty)");
      await page.waitForFunction(() => /لا يوجد حجز مرتبط بهذا العميل/.test(document.querySelector("[data-ld-last-booking]").innerText));
      // same-phone suggestion → «نعم، اربط الحجز بهذا العميل»
      await page.waitForSelector("[data-ld-lb-suggest]");
      const sugText = await page.locator("[data-ld-lb-suggest]").innerText();
      for (const t of ["يوجد حجز في الاستقبال بنفس رقم التليفون", "A1B2C3D4", "س*** ع***", "P-2026-000123", "5:30 م"]) assert(sugText.includes(t), "suggestion shows " + t);
      await page.locator("[data-ld-lb-link]").click();
      await page.waitForSelector("[data-ld-lb-how]");
      assert.equal(await page.locator("[data-ld-lb-how]").innerText(), "تم الربط بتأكيد موظف — نفس رقم التليفون");
      assert.deepEqual(await page.evaluate(() => calls.filter((c) => c[0] === "lead_link_booking_by_phone").map((c) => c[1])), [{ p_lead: "L2", p_appointment: "9f2a9c41-1b2c-4d5e-8f90-a1b2c3d4e5f6" }]);
      assert.equal(await page.locator("#lm-booking").inputValue(), "A1B2C3D4", "booking number filled for the status form");
      assert.equal(await page.locator("[data-ld-lb-suggest]").count(), 0, "suggestion gone after linking");
      await page.locator(".modal-close").click(); assert.equal(await page.locator(".modal").count(), 0, "✕ closes the lead file");
      // L4: «ليس هو» hides it and is saved
      await page.evaluate(() => SSMPDRenderLeads.openLeadById("L4")); await page.waitForSelector("[data-ld-lb-suggest]");
      await page.locator("[data-ld-lb-dismiss]").click();
      await page.waitForFunction(() => !document.querySelector("[data-ld-lb-suggest]"));
      assert.deepEqual(await page.evaluate(() => calls.filter((c) => c[0] === "lead_dismiss_booking_suggestion").map((c) => c[1])), [{ p_lead: "L4", p_appointment: "9f2a9c41-1b2c-4d5e-8f90-a1b2c3d4e5f6" }]);
      await page.locator(".modal-close").click();
      // CS list badge (markSuggestions) on the real list buttons
      await page.evaluate(() => { const d = document.createElement("div"); d.id = "fake-list"; d.innerHTML = '<div><button data-open="L1">فتح</button></div><div><button data-open="L4">فتح</button></div>'; document.body.appendChild(d); return SSMPDLeadLatestBooking.markSuggestions(d); });
      assert.equal(await page.locator("#fake-list [data-ld-sug-badge]").count(), 1, "badge only on the lead with a suggestion");
      assert.equal(await page.locator('#fake-list [data-ld-sug-badge]').innerText(), "حجز بنفس الرقم — بانتظار التأكيد");
      await page.evaluate(() => document.getElementById("fake-list").remove());

      // L3: refused by the server → plain text, no button
      await page.evaluate(() => SSMPDRenderLeads.openLeadById("L3"));
      await page.waitForFunction(() => { const b = document.querySelector("[data-ld-last-booking]"); return b && /مش متاح دلوقتي/.test(b.innerText); });
      assert.equal(await page.locator("[data-ld-lb-open]").count(), 0); await page.locator(".modal-close").click();

      // no «reception_services» → no «عرض الحجز» (the card still shows)
      await page.evaluate(() => { canReception = false; SSMPDRenderLeads.openLeadById("L1"); }); await page.waitForSelector("[data-ld-last-booking] .ld-lb-grid");
      assert.equal(await page.locator("[data-ld-lb-open]").count(), 0, "no button without the booking screen");
      assert.deepEqual(errors, [], role + " " + width); await page.close();
    }
  } finally { await browser.close(); }
  console.log("PASS lead «آخر حجز»: card per lead (number/service/doctor/day/time/status + collected/visits/last collection, no fee/net, English digits), auto badge, manual status + ✕ kept, «عرض الحجز» opens the booking day in reception, how it was linked, same-phone suggestion → «نعم، اربط…» (links, fills the booking number) and «ليس هو» (saved), CS-list badge, empty/refused states, no button without the booking screen; customer_service + reception x 2 widths.");
})().catch((e) => { console.error(e); process.exit(1); });

// «التارجت والالتزام» (owner 2026-12-01, rules 8/9/10/12, help 423): every button of assets/js/management/staff-targets.js is pressed with the
// role that uses it, against a mocked server that answers like the real RPCs (staff_targets_my / staff_targets_board /
// report_targets_admin / staff_targets_admin / staff_commitment_decide) and refuses what the real server refuses.
//   - reception / nursing / customer service: only «التارجت بتاعي» on the home; the card opens with ✕, «الشهر / 3 شهور / السنة»
//     call staff_targets_my with that period; English digits; ✕ closes;
//   - general manager: only the board button; «تعديل» → targets for role reception + incentives (pending, «ابعت للاعتماد»), the
//     editor ✕; settings under «خيارات متقدمة»; people search (Arabic letters folded); «اتبلّغ»; «اعتمد» → «CAP» → confirmation →
//     confirm_over_cap; «ارفض» needs a reason; a server refusal shows as text; no approve buttons for a proposal (owner only);
//   - owner: approves a pending target, rejects a pending incentive;
//   - HR (has_hr_access): sees the board button; designer: nothing;
//   - 1280 and 390 wide: no sideways scroll of the page or the dialog.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.ST_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-05-staff-targets-board") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
(async () => {
  const src = fs.readFileSync(path.join(ROOT, "assets/js/personal-home.js"), "utf8"), html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
  assert(src.includes("<div data-staff-targets hidden></div>") && src.includes("window.SSMPDStaffTargets.mountHome(root,admin)"), "home slot + mount call");
  assert(html.indexOf("assets/js/management/staff-targets.js?v=") > html.indexOf("assets/js/personal-home.js?v="), "staff-targets.js loads after personal-home.js");
  assert(html.includes("assets/css/staff-targets.css?v="), "css linked");
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const cases = [
    { role: "reception" }, { role: "nursing" }, { role: "customer_service" },
    { role: "general_manager" }, { role: "super_admin", owner: true }, { role: "accountant", hr: true }, { role: "designer" }];
  try {
    for (const width of [1280, 390]) for (const c of cases) {
      const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
      page.on("pageerror", (e) => errors.push(e.message));
      await page.route("**/*", (r) => {
        const u = new URL(r.request().url());
        if (u.origin !== "https://st.test") return r.abort();
        if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="home"><div data-staff-targets hidden></div></main></body></html>' });
        return r.fulfill({ path: path.join(ROOT, u.pathname) });
      });
      await page.goto("https://st.test/");
      for (const f of ["styles", "dashboard-theme", "personal-home", "staff-targets"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
      await page.evaluate((c) => {
        window.calls = []; window.toasts = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
        const staff = ["reception", "nursing", "customer_service"].includes(c.role), manager = ["super_admin", "general_manager"].includes(c.role) || !!c.hr;
        window.SSMPDRoles = { rolesOf: (a) => [a.role] };
        const me = { id: "A-" + c.role, name: "موظف", role: c.role, has_hr_access: !!c.hr };
        let capDone = false, queue = [
          { id: "E1", name: "أحمد", dept: "reception", dept_label: "الاستقبال", from: "2026-12-07", to: "2026-12-09", work_days: 3, occurrence: 1, kind: "streak", action: "verbal_warning", days: 0, status: "pending", month_days: 0 },
          { id: "E2", name: "منى", dept: "nursing", dept_label: "التمريض", from: "2026-12-10", to: "2026-12-12", work_days: 3, occurrence: 3, kind: "streak", action: "deduction", days: 1, status: "proposed", amount_preview: 300, month_days: 2 },
          { id: "E3", name: "سارة", dept: "customer_service", dept_label: "خدمة العملاء", from: "2026-12-10", to: "2026-12-16", work_days: 6, occurrence: 3, kind: "streak", action: "deduction", days: 2, status: "proposed", amount_preview: 600, month_days: 0 },
          { id: "E4", name: "هبة", dept: "reception", dept_label: "الاستقبال", from: "2026-12-10", to: "2026-12-12", work_days: 3, occurrence: 4, kind: "streak", action: "deduction", days: 1, status: "proposed", amount_preview: null, month_days: 0 },
          { id: "E5", name: "كريم", dept: "reception", dept_label: "الاستقبال", from: "2026-12-14", to: "2026-12-16", work_days: 3, occurrence: 3, kind: "streak", action: "deduction", days: 0.5, status: "proposed", amount_preview: 100, month_days: 0 },
          { id: "E6", name: "كريم", dept: "reception", dept_label: "الاستقبال", from: "2026-12-20", to: "2026-12-22", work_days: 3, occurrence: 6, kind: "streak", action: "dismissal", days: 0, status: "pending", month_days: 0 }];
        let due = [{ admin_id: "P1", name: "أحمد إبراهيم", dept_label: "الاستقبال", kind: "month", month: "2026-11-01", achievement: 124.5, tier: 120, pct: 5, amount: 300, status: null, reference: "INCENT-M-x" },
          { admin_id: "P3", name: "سامي", dept_label: "التمريض", kind: "month", month: "2026-11-01", achievement: 101, tier: 100, pct: 2, amount: 90, status: "pending", reference: "INCENT-M-y" }];
        const board = () => ({ month: "2026-12-01", is_approver: !!c.owner, can_settings: c.role !== "accountant", can_propose: c.role !== "accountant",
          settings: { quiet_day_visits: null, deduction_cap_days: 2, week_calendar_days: 7, start_day: "2026-12-06", target_start: window.__targetStart || "2026-12-01", enabled_depts: ["reception", "nursing", "customer_service"], incentive_basis: "both", updated_by: null,
            peer_min_cases: 3, week_extra_steps: 1, incentive_month_pct: [2, 3.5, 5], incentive_year_pct: [5, 6, 7] },
          incentives_due: due.map((x) => ({ ...x })),
          depts: [
            { dept: "reception", label: "الاستقبال", metrics: [{ metric: "reception_arrivals", label: "تسجيل وصول مرضى", unit: "count", month: 260, quarter: 260, year: 260, pending: null },
              { metric: "reception_collected", label: "صافي الربح بعد المصاريف — مبلغ التحصيل", unit: "money", month: 110000, quarter: 110000, year: 110000, pending: [{ id: "T9", target: 120000, by: "المدير العام", mine: false }] }],
              incentives: [{ id: "I1", tier: 100, amount: 500, status: "approved" }, { id: "I2", tier: 110, amount: 800, status: "pending", by: "المدير العام" }] },
            { dept: "nursing", label: "التمريض", metrics: [{ metric: "nursing_services", label: "خدمات منفّذة", unit: "count", month: null }, { metric: "nursing_revenue", label: "إيراد الخدمات المنفّذة", unit: "money", month: null }], incentives: [] },
            { dept: "customer_service", label: "خدمة العملاء", metrics: [{ metric: "cs_lead_attempts", label: "محاولات تواصل مع ليدز", unit: "count", month: null }, { metric: "cs_revenue", label: "تحصيل حجوزات الليدز", unit: "money", month: null }], incentives: [] },
            { dept: "center", label: "إدارة المركز", metrics: [{ metric: "branch_visits", label: "زيارات الفرع", unit: "count", month: 300, quarter: 900, year: 3600, year_explicit: 4000 },
              { metric: "branch_revenue", label: "صافي إيراد الفرع", unit: "money", month: 200000, quarter: 600000, year: 2400000, year_explicit: 2500000 }], incentives: [] }],
          people: [{ admin_id: "P1", name: "أحمد إبراهيم", dept: "reception", dept_label: "الاستقبال", work: 20, scheduled: 22, leave: 2, count: 112, count_target: 236, amount: 38400, amount_target: 100000, achievement: 38.4 },
            { admin_id: "P2", name: "منى", dept: "nursing", dept_label: "التمريض", work: 22, scheduled: 22, leave: 0, count: 80, count_target: null, amount: 0, amount_target: null, achievement: null }],
          queue: queue.slice(), history: [{ id: "H1", name: "علي", dept_label: "الاستقبال", from: "2026-12-01", to: "2026-12-03", action: "deduction", days: 1, status: "approved", amount: 250, decided_by: "المالك", over_cap: false }] });
        const err = (m) => ({ data: null, error: { message: m } });
        window.SSMPDDb = { client: { rpc: async (n, a) => {
          calls.push([n, JSON.parse(JSON.stringify(a || {}))]);
          if (n === "staff_targets_my") {
            if (!staff) return err("كارت التارجت للاستقبال والتمريض وخدمة العملاء بس");
            return { data: { period: a.p_period, month: "2026-12-01", from: a.p_period === "year" ? "2026-01-01" : a.p_period === "quarter" ? "2026-10-01" : "2026-12-01", to: "2026-12-31", dept: c.role,
              days: { work: 24, scheduled: 26, leave: 2, absent: 0, quiet: 0, elapsed: 10 },
              metrics: [{ metric: "m1", label: "تسجيل وصول مرضى", unit: "count", actual: 112, target: 240, expected: 100, state: "on_track", gap: 0 },
                c.role === "reception" ? { metric: "m2", label: "صافي الربح بعد المصاريف — مبلغ التحصيل", unit: "money", actual: 38400, target: 101538, expected: 46200, state: "late", gap: 7800 }
                  : { metric: "m2", label: "صافي الربح بعد المصاريف — إيراد الخدمات", unit: "money", state: "late", achievement: 37.8, percent_only: true, expected_pct: 45 }],
              incentive_kind: a.p_period === "year" ? "year" : a.p_period === "month" ? "month" : null, salary_known: true,
              // «التارجت من أول يناير» (owner 2026-12-05): December 2026 / the 2026 year are a trial — nothing «reached»
              trial: true, target_start: "2027-01-01",
              incentives: a.p_period === "quarter" ? [] : a.p_period === "year" ? [{ tier: 100, pct: 5, amount: 300, reached: false }, { tier: 110, pct: 6, amount: 360, reached: false }, { tier: 120, pct: 7, amount: 420, reached: false }]
                : [{ tier: 100, pct: 2, amount: 120, reached: false, trial: true }, { tier: 110, pct: 3.5, amount: 210, reached: false }, { tier: 120, pct: 5, amount: 300, reached: false }],
              commitment: { enabled: true, quarter_start: "2026-10-01", events: [{ from: "2026-11-12", to: "2026-11-14", occurrence: 1, action: "verbal_warning", days: 0, status: "notified" },
                { from: "2026-11-24", to: "2026-11-26", occurrence: 3, action: "deduction", days: 0.5, status: "proposed" }] } }, error: null };
          }
          if (n === "staff_net_breakdown") {  // 20261205400000: reception = its own amounts, nursing / customer service = no money, managers = all
            if (staff && c.role === "reception") return { data: { scope: "mine", dept: "reception", amounts: true, provisional: true, revenue: 38400, performer_fees: 9600, cuts: 1900, supplies: 3800, overhead_share: 3900, net: 19200 }, error: null };
            if (staff) return { data: { scope: "mine", dept: c.role, amounts: false, provisional: true, net_pct_of_revenue: 50 }, error: null };
            if (manager) return { data: { scope: "all", provisional: true, depts: [] }, error: null };
            return err("التفاصيل دي للاستقبال والتمريض وخدمة العملاء");
          }
          if (!manager) return err("شاشة التارجت والالتزام للمالك والمدير العام والسوبر أدمن والموارد البشرية");
          if (n === "staff_targets_board") return { data: board(), error: null };
          if (n === "staff_commitment_decide") {
            if (a.p_action === "approve" && a.p_event === "E2" && !a.p_payload.confirm_over_cap) return err("CAP: الخصم ده هيعدّي سقف الخصم في الشهر (3.0 يوم من 2.0). لو متأكد أكّد تاني.");
            if (a.p_action === "approve" && a.p_event === "E4") return err("الموظف مالوش قيمة يوم غياب في قاعدة الأجر — حددها من الموارد البشرية الأول");
            queue = queue.filter((e) => e.id !== a.p_event); return { data: { id: a.p_event, status: "ok" }, error: null };
          }
          if (n === "report_targets_admin" && a.p_action === "approve" && !c.owner) return err("الموافقة على التارجت للمالك بس");
          if (n === "staff_targets_admin" && a.p_action === "incentive_pay") { due = due.map((x) => x.admin_id === a.p_payload.admin_id ? { ...x, status: "pending" } : x); return { data: { ok: true }, error: null }; }
          if (n === "staff_targets_admin" && a.p_action === "settings" && (a.p_payload.incentive_month_pct || a.p_payload.incentive_year_pct) && !c.owner) return err("نسب الحافز المالك بس اللي بيعدّلها");
          if (n === "staff_targets_admin" && /incentive_(approve|reject)/.test(a.p_action) && !c.owner) return err("الموافقة على الحافز للمالك بس");
          return { data: { ok: true }, error: null };
        } } };
        window.__me = me;
      }, c);
      await page.addScriptTag({ url: "/assets/js/management/staff-targets.js" });
      await page.evaluate(() => SSMPDStaffTargets.mountHome(document.getElementById("home"), window.__me));
      const staff = ["reception", "nursing", "customer_service"].includes(c.role), manager = ["super_admin", "general_manager"].includes(c.role) || !!c.hr;
      const tag = c.role + " @" + width;
      assert.equal(await page.locator("[data-st-open-mine]").count(), staff ? 1 : 0, "«التارجت بتاعي» only for the 3 departments — " + tag);
      assert.equal(await page.locator("[data-st-open-board]").count(), manager ? 1 : 0, "board button only for managers / HR — " + tag);
      if (!staff && !manager) { assert(await page.locator("[data-staff-targets]").isHidden(), "nothing for " + tag); await page.close(); continue; }

      if (staff) {
        await page.click("[data-st-open-mine]"); await page.waitForSelector(".st-mine [data-st-metric]");
        assert(await page.locator(".st-mine [data-st-close]").isVisible(), "✕ visible on the card (rule 10) " + tag);
        const t = await page.locator(".st-mine").innerText();
        const amountLines = c.role === "reception" ? ["38,400 من 101,538", "المفروض النهارده: 46,200", "متأخر 7,800"]
          : ["حققت 37.8% من تارجت المبلغ", "المفروض النهارده: 45%", "متأخر عن المفروض"];
        for (const s of ["التارجت بتاعي", "ديسمبر 2026", "أيام شغلك الشهر ده 24 يوم (إجازتك 2 يوم مش محسوبة)", "112 من 240", "ماشي في معادك",
          "الحافز الشهري (نسبة من راتبك)", "2% من الراتب", "= 120", "3.5% من الراتب", "5% من الراتب", "= 300",
          "تنبيه لفظي أول — 2026-11-14", "تنبيه لفظي تاني", "خصم نص يوم — 2026-11-26 (مستني قرار)", "خصم يوم", "خصم يومين", "ونفس ورديتك", "العدّاد بيبدأ من الأول كل 3 شهور", ...amountLines])
          assert(t.includes(s), "card shows «" + s + "» " + tag);
        if (c.role !== "reception") {  // «التارجت يبقى بالنسبة بس» (owner 2026-12-01): no money figure of the amount metric on the card
          const amt = await page.locator(".st-mine [data-st-percent-only]").innerText();
          assert(!/\d{1,3},\d{3}|ج\.م|جنيه/.test(amt) && !/ من \d/.test(amt), "amount as percentage only " + tag + ": " + amt);
        } else assert.equal(await page.locator(".st-mine [data-st-percent-only]").count(), 0, "reception keeps the money amount " + tag);
        // «إزاي بيتحسب صافي الربح» (owner 2026-12-04): reception sees its own breakdown, nursing / customer service the formula only (no money)
        await page.waitForSelector(".st-mine [data-st-net] [data-st-how]");
        assert.equal(await page.locator(".st-mine [data-st-provisional]").count(), 1, "provisional month note " + tag);
        if (c.role === "reception") {
          const eq = await page.locator(".st-mine [data-st-net-amounts]").innerText();
          for (const s2 of ["اللي دخل من شغلك", "38,400 ج", "نصيبك من المصاريف العامة", "صافي الربح", "19,200 ج"]) assert(eq.includes(s2), "reception breakdown «" + s2 + "» " + tag);
        } else {
          assert.equal(await page.locator(".st-mine [data-st-net-amounts]").count(), 0, "no money breakdown for " + tag);
          assert(!/\d{1,3},\d{3}|\d+ ج/.test(await page.locator(".st-mine [data-st-net]").innerText()), "no money figure in the net box " + tag);
        }
        assert(!/[٠-٩]/.test(t), "English digits on the card " + tag);
        assert(!/فصل/.test(t), "the card never mentions a dismissal " + tag);
        for (const p of ["quarter", "year", "month"]) {
          await page.click('.st-mine [data-st-period="' + p + '"]'); await page.waitForSelector('.st-mine [data-st-period="' + p + '"].st-on');
          assert.equal(await page.evaluate(() => calls.filter((x) => x[0] === "staff_targets_my").pop()[1].p_period), p, "period " + p + " sent " + tag);
          const inc = await page.locator(".st-mine [data-st-incentive]").innerText();
          if (p === "year") assert(inc.includes("الحافز السنوي (نسبة من راتب آخر شهر في السنة)") && inc.includes("7% من الراتب") && inc.includes("= 420"), "yearly incentive " + tag);
          if (p === "quarter") assert(inc.includes("الحافز شهري وسنوي"), "quarter: no incentive tiers " + tag);
          if (p !== "quarter") assert(inc.includes("فترة تجريبية: التارجت بيبدأ يتحسب من 2027-01-01") && inc.includes("مفيش حافز عن الفترة دي")
            && await page.locator(".st-mine [data-st-incentive] .st-got").count() === 0, "trial note, nothing reached " + p + " " + tag);
        }
        assert(await page.locator(".st-mine").evaluate((d) => d.scrollWidth <= d.clientWidth + 1), "no sideways scroll in the card " + tag);
        await page.click(".st-mine [data-st-close]"); await page.waitForSelector(".st-mine", { state: "detached", timeout: 3000 });
      }
      if (manager) {
        await page.click("[data-st-open-board]"); await page.waitForSelector(".st-board [data-st-tab]");
        assert(await page.locator(".st-board [data-st-close]").isVisible(), "✕ visible on the board " + tag);
        let t = await page.locator(".st-board").innerText();
        if (SHOTS && c.owner) await page.locator(".st-board").screenshot({ path: path.join(SHOTS, "board-owner-" + width + ".png") });
        assert(t.includes("إزاي بيتحسب صافي الربح"), "formula on the board " + tag);
        assert(width > 700 ? t.includes("صافي الربح (شهري)") : (await page.locator('.st-board tr[data-st-dept="reception"] td.st-num').getAttribute("data-l")) === "صافي الربح (شهري)", "net column label " + tag);
        await page.waitForSelector(".st-board [data-st-provisional]");
        for (const s of ["2,500,000 ج", "600,000 ج", "الربع والسنة بالتقويم", "الشهر اللي فات", "الشهر الجاي", "تارجت صريح", "التارجت", "متابعة الموظفين", "التنبيهات والخصومات", "الحوافز المستحقة", "الاستقبال", "260 تسجيل وصول", "110,000", "5% عند 100% · 6% عند 110% · 7% عند 120% من راتب آخر شهر في السنة", "مستني اعتماد المالك: صافي الربح بعد المصاريف — مبلغ التحصيل = 120,000"]) assert(t.includes(s), "targets tab «" + s + "» " + tag);
        assert(!/[٠-٩]/.test(t), "English digits on the board " + tag);
        // owner 2026-12-04 «موافق الاقتراح»: tier strip next to its value, department name + «لكل موظف», amounts with «ج», centred numbers
        assert.equal(await page.locator('.st-board tr[data-st-dept="reception"] [data-st-strip] span').count(), 3, "tier strip " + tag);
        assert.match(await page.locator('.st-board tr[data-st-dept="reception"] [data-st-strip]').innerText(), /100%\s*2%\s*110%\s*3\.5%\s*120%\s*5%/, "each tier next to its value " + tag);
        assert.match(await page.locator('.st-board tr[data-st-dept="reception"] td.st-dn').innerText(), /الاستقبال\s*لكل موظف/, "name + «لكل موظف» " + tag);
        if (await page.locator('.st-board [data-st-edit="reception"]').count()) { const btn = await page.locator('.st-board [data-st-edit="reception"]').boundingBox(), dlg = await page.locator(".st-board").boundingBox(); if (btn) assert(btn.x >= dlg.x - 1 && btn.x + btn.width <= dlg.x + dlg.width + 1, "«تعديل» not clipped " + tag); }
        if (c.role === "general_manager") {
          assert.equal(await page.locator("[data-st-approve]").count(), 0, "no approve button for a proposal unless owner " + tag);
          await page.click('[data-st-edit="reception"]'); await page.waitForSelector("[data-st-edit-form]");
          await page.fill('[data-st-edit-form] input[name="reception_arrivals"]', "300");
          await page.fill('[data-st-edit-form] input[name="reception_arrivals__year"]', "1200");
          assert.equal(await page.locator('[data-st-edit-form] input[name="tier120"]').count(), 0, "no fixed incentive amount any more " + tag);
          assert.equal(await page.locator("[data-st-save-targets]").innerText(), "ابعت للاعتماد");
          await page.click("[data-st-save-targets]"); await page.waitForFunction(() => toasts.length > 0);
          const sent = await page.evaluate(() => calls.filter((x) => x[0] === "report_targets_admin" || x[0] === "staff_targets_admin").map((x) => x[1]));
          assert.deepEqual(sent, [{ p_action: "set", p_payload: { metric: "reception_arrivals", target: 300, month: "2026-12-01", note: "", role: "reception" } },
            { p_action: "set", p_payload: { metric: "reception_arrivals", target: 1200, month: "2026-12-01", period: "year", note: "", role: "reception" } }], "only changed values sent, per-employee role target, explicit year " + tag);
          await page.waitForSelector('[data-st-edit="center"]'); await page.click('[data-st-edit="center"]'); await page.waitForSelector("[data-st-edit-form]");
          await page.click("[data-st-edit-close]"); assert.equal(await page.locator("[data-st-edit-form]").count(), 0, "editor ✕ closes " + tag);
          await page.click("[data-st-settings] summary");
          assert(await page.locator('[data-st-settings-form] input[name="quiet_day_visits"]').isDisabled(), "old center-wide quiet threshold kept but not used " + tag);
          assert(await page.locator('[data-st-settings-form] input[name="mpct0"]').isDisabled(), "incentive % for the owner only " + tag);
          await page.fill('[data-st-settings-form] input[name="peer_min_cases"]', "4");
          await page.fill('[data-st-settings-form] input[name="week_extra_steps"]', "0");
          await page.fill('[data-st-settings-form] input[name="reason"]', "حد اليوم الهادي");
          await page.uncheck('[data-st-settings-form] input[value="nursing"]');
          await page.click("[data-st-save-settings]"); await page.waitForFunction(() => calls.some((x) => x[0] === "staff_targets_admin" && x[1].p_action === "settings"));
          const st = await page.evaluate(() => calls.find((x) => x[1].p_action === "settings")[1].p_payload);
          assert.equal(st.peer_min_cases, "4"); assert.equal(st.week_extra_steps, "0"); assert.equal(st.quiet_day_visits, undefined); assert.equal(st.incentive_month_pct, undefined);
          assert.equal(st.reason, "حد اليوم الهادي"); assert.deepEqual(st.enabled_depts, ["reception", "customer_service"]);
          // people + search
          await page.waitForSelector('[data-st-tab="people"]'); await page.click('[data-st-tab="people"]'); await page.waitForSelector("[data-st-search]");
          await page.fill("[data-st-search]", "احمد ابراهيم");
          t = await page.locator("[data-st-people-body]").innerText();
          assert(t.includes("أحمد إبراهيم") && !t.includes("منى"), "search folds أ/إ and filters " + tag);
          assert(t.includes("112 من 236") && t.includes("38.4%") && t.includes("20 من 22 (إجازة 2)"), "people row " + tag);
          // queue
          await page.click('[data-st-tab="queue"]'); await page.waitForSelector("[data-st-event]");
          t = await page.locator(".st-board [data-st-pane]").innerText();
          for (const s of ["تنبيه لفظي", "خصم يوم", "خصم يومين", "خصم نص يوم", "100 ج.م", "فصل مقترح", "لازم إجراءات قانونية — راجع المستشار", "السادسة", "التالتة", "300 ج.م", "هيعدّي السقف", "اللي اتقرر قبل كده (1)", "مش بيتحسب: أيام الإجازة"]) assert(t.includes(s), "queue «" + s + "» " + tag);
          assert.equal(await page.locator('[data-st-ok="E6"]').count(), 0, "no approve button for a dismissal " + tag);
          await page.click('[data-st-notify="E6"]'); await page.waitForFunction(() => !document.querySelector('[data-st-notify="E6"]'));
          await page.click('[data-st-notify="E1"]'); await page.waitForFunction(() => !document.querySelector('[data-st-notify="E1"]'));
          await page.click('[data-st-ok="E2"]'); await page.waitForSelector("[data-st-confirm-yes]");
          assert((await page.locator("[data-st-confirm]").innerText()).includes("الخصم ده هيعدّي سقف الخصم في الشهر"), "cap warning shown " + tag);
          await page.click("[data-st-confirm-yes]"); await page.waitForFunction(() => !document.querySelector('[data-st-ok="E2"]'));
          await page.click('[data-st-no="E3"]'); await page.waitForSelector("[data-st-reason]");
          const before = await page.evaluate(() => calls.length);
          await page.click("[data-st-confirm-yes]"); assert.equal(await page.evaluate(() => calls.length), before, "reject needs a reason " + tag);
          await page.fill("[data-st-reason]", "كان في تدريب"); await page.click("[data-st-confirm-yes]"); await page.waitForFunction(() => !document.querySelector('[data-st-no="E3"]'));
          await page.click('[data-st-ok="E4"]'); await page.waitForSelector("[data-st-err]:not([hidden])");
          assert((await page.locator("[data-st-err]").innerText()).includes("قاعدة الأجر"), "server refusal shown as text " + tag);
          const dec = await page.evaluate(() => calls.filter((x) => x[0] === "staff_commitment_decide").map((x) => [x[1].p_event, x[1].p_action, x[1].p_payload]));
          assert.deepEqual(dec, [["E6", "notify", {}], ["E1", "notify", {}], ["E2", "approve", {}], ["E2", "approve", { confirm_over_cap: true }], ["E3", "reject", { note: "كان في تدريب" }], ["E4", "approve", {}]], "decisions " + tag);
          // incentives due
          await page.click('[data-st-tab="incent"]'); await page.waitForSelector("[data-st-incent]");
          t = await page.locator(".st-board [data-st-pane]").innerText();
          for (const s of ["أحمد إبراهيم", "124.5% (مستوى 120%)", "5% = 300 ج.م", "اتسجّل في المرتب (مستني مراجعة)"]) assert(t.includes(s), "incentives due «" + s + "» " + tag);
          assert.equal(await page.locator(".st-board [data-st-trial]").count(), 0, "no trial note once targets started " + tag);
          await page.click('[data-st-pay="P1"]'); await page.waitForFunction(() => !document.querySelector('[data-st-pay="P1"]'));
          assert.deepEqual(await page.evaluate(() => calls.filter((x) => x[1].p_action === "incentive_pay").map((x) => x[1].p_payload)), [{ admin_id: "P1", kind: "month", month: "2026-12-01" }], "incentive pay " + tag);
          // before target_start the incentives tab says it is a trial month
          await page.evaluate(() => { window.__targetStart = "2027-01-01"; }); await page.click(".st-board [data-st-month-prev]"); await page.click('[data-st-tab="incent"]');
          await page.waitForSelector(".st-board [data-st-trial]");
          assert((await page.locator(".st-board [data-st-trial]").innerText()).includes("فترة تجريبية: التارجت بيبدأ يتحسب من 2027-01-01، فمفيش حوافز عن الشهر ده"), "trial note on the incentives tab " + tag);
        }
        if (c.owner) {
          await page.click('[data-st-approve="T9"]'); await page.waitForFunction(() => calls.some((x) => x[0] === "report_targets_admin" && x[1].p_action === "approve"));
          await page.waitForSelector('[data-st-reject-proposal="I2"]'); await page.click('[data-st-reject-proposal="I2"]');
          await page.waitForFunction(() => calls.some((x) => x[0] === "staff_targets_admin" && x[1].p_action === "incentive_reject"));
          assert.deepEqual(await page.evaluate(() => calls.filter((x) => /approve|reject/.test(x[1].p_action || "")).map((x) => [x[0], x[1].p_action, x[1].p_payload.id])),
            [["report_targets_admin", "approve", "T9"], ["staff_targets_admin", "incentive_reject", "I2"]], "owner approves / rejects proposals " + tag);
          await page.waitForSelector("[data-st-settings] summary"); await page.click("[data-st-settings] summary");
          await page.fill('[data-st-settings-form] input[name="mpct2"]', "6"); await page.fill('[data-st-settings-form] input[name="ypct0"]', "4.5");
          await page.fill('[data-st-settings-form] input[name="reason"]', "نسب الحافز");
          await page.click("[data-st-save-settings]"); await page.waitForFunction(() => calls.some((x) => x[1].p_action === "settings"));
          const op = await page.evaluate(() => calls.find((x) => x[1].p_action === "settings")[1].p_payload);
          assert.deepEqual([op.incentive_month_pct, op.incentive_year_pct], [[2, 3.5, 6], [4.5, 6, 7]], "owner sets the incentive % " + tag);
          assert.equal(await page.locator("[data-st-month-label]").innerText(), "ديسمبر 2026", "Arabic month name, English digits " + tag);
          await page.click("[data-st-month-prev]"); await page.waitForFunction(() => calls.some((x) => x[0] === "staff_targets_board" && x[1].p_month === "2026-11-01"));
          await page.click("[data-st-month-next]"); await page.waitForFunction(() => calls.some((x) => x[0] === "staff_targets_board" && x[1].p_month === "2027-01-01"));
        }
        if (c.hr) assert.equal(await page.locator("[data-st-edit]").count(), 0, "HR without target rights: no «تعديل» " + tag);
        assert(await page.locator(".st-board").evaluate((d) => d.scrollWidth <= d.clientWidth + 1), "no sideways scroll in the board " + tag);
        await page.click(".st-board [data-st-close]"); await page.waitForSelector(".st-board", { state: "detached", timeout: 3000 });
      }
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1), "no page overflow " + tag);
      assert.deepEqual(errors, [], "no page errors " + tag);
      await page.close();
    }
    console.log("PASS staff targets DOM: 7 roles × 1280/390 — card periods, board tabs, target/incentive proposal, settings, search, notify, cap confirmation, reject reason, server refusal text, owner approval, ✕ everywhere, English digits.");
  } finally { await browser.close(); }
})().catch((e) => { console.error(e); process.exit(1); });

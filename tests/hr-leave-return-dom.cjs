// «رجع بدري من الإجازة» (owner 2026-12-06 «موافق، وحد تاني يعتمد، لكن اعمل استثناء للسوبر أدمن يقدر يعتمد لوحده»; rules 8/9/10/12,
// help hr-leave-early-return): every button of assets/js/hr/hr-leave-return.js pressed with the role that uses it, against a mocked
// server that answers and refuses like public.hr_leave_return (the real RPC is proven on PostgreSQL in tests/hr-leave-return-sql.cjs
// and live by tests/hr-leave-return-live-rollback.sql):
//   - HR 1 (has_hr_access): row button «رجع بدري» → calm window with ✕, default return day, «الأيام اللي ترجع للرصيد» filled and
//     bounded, summary, reason required → request (pending) → panel shows «إلغاء الطلب» (and no «اعتمد») → cancel → gone;
//   - HR 2: entry «رجع بدري من الإجازة» with a count badge → panel «محتاجة مراجعتك», search (Arabic folded), «ارفض» needs a reason,
//     «اعتمد» → «الإجازة اتقصّرت» window → «تمام» closes;
//   - super admin: «اعتمد الرجوع» applies at once → result window;
//   - reception employee: no entry, no row button (the server refuses the list);
//   1280 and 390 wide: no sideways scroll; English digits only; Esc / ✕ close.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.LR_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-06-hr-leave-return") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
(async () => {
  const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8"), nav = fs.readFileSync(path.join(ROOT, "assets/js/hr/hr-navigation.js"), "utf8"),
    wp = fs.readFileSync(path.join(ROOT, "assets/js/hr/workforce-prices.js"), "utf8");
  assert(html.indexOf("assets/js/hr/hr-leave-return.js?v=") > html.indexOf("assets/js/hr/workforce-prices.js?v="), "hr-leave-return.js loads after workforce-prices.js (SSMPDLeaveRules)");
  assert(html.includes("assets/css/hr-leave-return.css?v=") && html.includes("assets/css/swnw-calm.css?v="), "css linked (calm tokens)");
  assert(nav.includes("if(w.SSMPDLeaveReturn)w.SSMPDLeaveReturn.mount(shells.requests);"), "entry mounted in «الإجازات والطلبات»");
  assert(wp.includes("(w.SSMPDLeaveRules.extra||leaveExtra)(x,"), "employee file rows go through SSMPDLeaveRules.extra");
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const cases = [{ role: "hr1", id: "A-HR1", hr: true }, { role: "hr2", id: "A-HR2", hr: true }, { role: "super_admin", id: "A-SUP", hr: true, sup: true }, { role: "reception", id: "A-REC" }];
  try {
    for (const width of [1280, 390]) for (const c of cases) {
      const tag = c.role + "@" + width, page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
      page.on("pageerror", (e) => errors.push(e.message));
      await page.route("**/*", (r) => {
        const u = new URL(r.request().url());
        if (u.origin !== "https://lr.test") return r.abort();
        if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="hr"><div data-requests></div><div class="wp-table"><table><tbody data-rows></tbody></table></div></main></body></html>' });
        return r.fulfill({ path: path.join(ROOT, u.pathname) });
      });
      await page.goto("https://lr.test/");
      for (const f of ["styles", "swnw-calm", "hr-leave-return"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
      await page.evaluate((c) => {
        window.calls = []; window.toasts = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
        window.SSMPDAuth = { currentAdmin: { id: c.id, role: c.role } };
        window.SSMPDLeaveRules = { label: () => "إجازة", extra: () => "" };
        const L = [
          { id: "L1", person_id: "P1", name: "أحمد إبراهيم", code: "EMP-000101", department: "الاستقبال", leave_type: "annual", from_date: "2026-12-01", to_date: "2026-12-10", units: 10, return_status: null },
          { id: "L2", person_id: "P2", name: "منى سامي", code: "EMP-000102", department: "التمريض", leave_type: "casual", from_date: "2026-12-04", to_date: "2026-12-09", units: 6,
            return_status: "pending", return_date: "2026-12-07", return_units_back: 3, return_reason: "رجعت بدري", return_by: "A-HR1", return_by_name: "HR1" },
          // recorded with 1 day of balance for 31 calendar days (the live case of 2026-12-06)
          { id: "L3", person_id: "P3", name: "محمود عبدالباري", code: "EMP-000008", department: "التمريض", leave_type: "annual", from_date: "2026-11-15", to_date: "2026-12-15", units: 1, return_status: null }];
        const err = (m) => ({ data: null, error: { message: m } });
        window.SSMPDDb = { client: { rpc: async (n, a) => {
          calls.push([n, JSON.parse(JSON.stringify(a))]);
          if (n !== "hr_leave_return") return err("unknown");
          if (!c.hr) return err("قطع الإجازة للموارد البشرية");
          const p = a.p_payload || {}, x = L.find((l) => l.id === p.id);
          if (a.p_action === "list") return { data: { can_manage: true, is_super: !!c.sup, me: c.id, today: "2026-12-06",
            leaves: L.map((l) => ({ ...l, can_review: l.return_status === "pending" && (l.return_by !== c.id || !!c.sup), can_cancel: l.return_status === "pending" && (l.return_by === c.id || !!c.sup) })) }, error: null };
          if (a.p_action === "request") {
            if (!p.reason || p.reason.length < 3) return err("اكتب سبب الرجوع");
            const rest = Math.round((Date.parse(x.to_date) - Date.parse(p.return_date)) / 864e5) + 1, ub = p.units_back == null ? Math.min(x.units, rest) : p.units_back;
            Object.assign(x, { return_status: "pending", return_date: p.return_date, return_units_back: ub, return_reason: p.reason, return_by: c.id, return_by_name: c.role });
            if (c.sup) { const nt = new Date(p.return_date + "T12:00:00Z"); nt.setUTCDate(nt.getUTCDate() - 1);
              Object.assign(x, { original_to_date: x.to_date, to_date: nt.toISOString().slice(0, 10), units: x.units - ub, return_status: "approved" });
              return { data: { id: x.id, status: "approved", to_date: x.to_date, units: x.units, units_back: ub, refund: 0 }, error: null }; }
            return { data: { id: x.id, status: "pending" }, error: null };
          }
          if (a.p_action === "review") {
            if (x.return_by === c.id && !c.sup) return err("طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده");
            if (p.decision === "rejected") { if (!p.note || p.note.length < 3) return err("اكتب سبب الرفض"); x.return_status = "rejected"; x.return_review_note = p.note; return { data: { id: x.id, status: "rejected" }, error: null }; }
            const nt = new Date(x.return_date + "T12:00:00Z"); nt.setUTCDate(nt.getUTCDate() - 1);
            Object.assign(x, { original_to_date: x.to_date, to_date: nt.toISOString().slice(0, 10), units: x.units - x.return_units_back, return_status: "approved" });
            return { data: { id: x.id, status: "approved", to_date: x.to_date, units: x.units, units_back: x.return_units_back, refund: 250 }, error: null };
          }
          if (a.p_action === "cancel") { if (x.return_by !== c.id && !c.sup) return err("اللي سجّل طلب الرجوع بس اللي يلغيه"); Object.assign(x, { return_status: null, return_date: null }); return { data: { status: "cancelled" }, error: null }; }
          return err("إجراء غير معروف");
        } } };
      }, c);
      await page.addScriptTag({ url: "/assets/js/latin-digits.js" });
      await page.addScriptTag({ url: "/assets/js/hr/hr-leave-return.js" });
      // the leave rows of «الإجازات والطلبات» render through SSMPDLeaveRules.extra; the entry is mounted on the requests shell
      await page.evaluate(() => {
        const rows = [{ id: "L1", kind: "leave", status: "approved", from_date: "2026-12-01", to_date: "2026-12-10" }, { id: "L2", kind: "leave", status: "approved", from_date: "2026-12-04", to_date: "2026-12-09" },
          { id: "L3", kind: "leave", status: "approved", from_date: "2026-11-15", to_date: "2026-12-15" },
          { id: "L9", kind: "leave", status: "pending", from_date: "2026-12-01", to_date: "2026-12-02" }];
        document.querySelector("[data-rows]").innerHTML = rows.map((r) => '<tr data-r="' + r.id + '"><td>' + r.id + "</td><td>" + window.SSMPDLeaveRules.extra(r, () => "") + "</td></tr>").join("");
        window.SSMPDLeaveReturn.mount(document.querySelector("[data-requests]"));
      });
      if (!c.hr) {
        await page.waitForFunction(() => calls.length > 0 && document.querySelectorAll("[data-lr-slot][data-lr-done]").length === 3);
        assert(await page.locator("[data-lr-entry]").isHidden(), "no entry for " + tag);
        assert.equal(await page.locator("[data-rows] [data-lr-open],[data-rows] [data-lr-panel]").count(), 0, "no row button for " + tag);
        assert.deepEqual(errors, [], "no page errors " + tag); await page.close(); continue;
      }
      await page.waitForSelector('[data-r="L1"] [data-lr-open="L1"]');
      assert.equal(await page.locator('[data-r="L9"] [data-lr-slot]').count(), 0, "no slot on a pending leave " + tag);
      assert.equal(await page.locator('[data-r="L2"] [data-lr-open]').count(), 0, "a leave with a pending return has no second «رجع بدري» " + tag);
      assert((await page.locator('[data-r="L2"]').innerText()).includes("مستني مراجعة"), "pending note on the row " + tag);
      await page.waitForSelector("[data-lr-entry]:not([hidden])");
      const badge = await page.locator("[data-lr-count]").evaluate((n) => (n.hidden ? "" : n.textContent));
      assert.equal(badge, c.role === "hr1" ? "" : "1", "review count badge " + tag);

      if (c.role === "hr1" || c.role === "super_admin") {
        // «رجع بدري» on L1 → the calm window
        await page.click('[data-r="L1"] [data-lr-open="L1"]'); await page.waitForSelector(".lr-form .lr-window");
        assert(await page.locator(".lr-form").evaluate((n) => n.classList.contains("calm")), "calm style " + tag);
        assert(await page.locator(".lr-form [data-lr-close].lr-x").isVisible(), "✕ visible (rule 10) " + tag);
        assert.equal(await page.inputValue('.lr-form [name="return_date"]'), "2026-12-06", "default return day = today " + tag);
        // owner «عايز الايام ترجع اوتوماتيك»: no field to fill — the days come from the dates, «تعديل» for an exception
        assert(await page.locator('.lr-form [name="units_back"]').isHidden(), "units back is text, not a field " + tag);
        assert(await page.locator(".lr-form [data-lr-warn]").isHidden(), "no warning on a normal leave " + tag);
        let sum = await page.locator(".lr-form [data-lr-sum]").innerText();
        assert(sum.includes("من 1 ديسمبر 2026 لـ 5 ديسمبر 2026 · 5 أيام") && sum.includes("اتشال منها 5 أيام") && sum.includes("يرجع للرصيد 5 أيام"), "summary " + tag + ": " + sum);
        await page.fill('.lr-form [name="return_date"]', "2026-12-08");
        sum = await page.locator(".lr-form [data-lr-sum]").innerText();
        assert(sum.includes("· 7 أيام") && sum.includes("اتشال منها 3 أيام") && sum.includes("يرجع للرصيد 3 أيام"), "days follow the date " + tag + ": " + sum);
        if (c.sup) {
          await page.click(".lr-form [data-lr-edit]"); assert(await page.locator('.lr-form [name="units_back"]').isVisible(), "«تعديل» shows the field " + tag);
          assert.equal(await page.inputValue('.lr-form [name="units_back"]'), "3", "field starts at the computed days " + tag);
          await page.fill('.lr-form [name="units_back"]', "9"); await page.click(".lr-form [data-lr-send]");
          { const m = await page.locator(".lr-form .lr-err").innerText(); assert(m.includes("الأيام اللي ترجع للرصيد من 3 لـ 3"), "units bound " + tag + ": " + m); }
          await page.fill('.lr-form [name="units_back"]', "3");
        }
        await page.click(".lr-form [data-lr-send]");
        assert((await page.locator(".lr-form .lr-err").innerText()).includes("اكتب سبب الرجوع"), "reason required " + tag);
        await page.fill('.lr-form [name="reason"]', "رجع بطلب منه");
        assert.equal(await page.locator(".lr-form [data-lr-send]").innerText(), c.sup ? "اعتمد الرجوع" : "ابعت للمراجعة", "send label " + tag);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "form-" + c.role + "-" + width + ".png") });
        await page.click(".lr-form [data-lr-send]"); await page.waitForSelector(".lr-form", { state: "detached" });
        const req = await page.evaluate(() => calls.filter((x) => x[1].p_action === "request").pop()[1].p_payload);
        assert.deepEqual(req, c.sup ? { id: "L1", return_date: "2026-12-08", reason: "رجع بطلب منه", units_back: 3 } : { id: "L1", return_date: "2026-12-08", reason: "رجع بطلب منه" }, "request payload (the server computes the days unless «تعديل») " + tag);
        if (c.sup) {
          await page.waitForSelector(".lr-done");
          assert((await page.locator(".lr-done").innerText()).includes("الإجازة اتقصّرت"), "result window " + tag);
          await page.click(".lr-done .calm-btn.primary"); await page.waitForSelector(".lr-done", { state: "detached" });
          assert((await page.evaluate(() => toasts)).includes("الإجازة اتقصّرت"), "toast " + tag);
        } else {
          assert((await page.evaluate(() => toasts)).some((t) => t.includes("اتبعت للمراجعة")), "pending toast " + tag);
          // the panel: own pending → «إلغاء الطلب», never «اعتمد» on it
          await page.click("[data-lr-entry] [data-lr-panel]"); await page.waitForSelector('.lr-panel [data-lr-row="L1"]');
          assert.equal(await page.locator('.lr-panel [data-lr-row="L1"] [data-lr-act="approve"]').count(), 0, "no self-approve " + tag);
          await page.click('.lr-panel [data-lr-row="L1"] [data-lr-act="cancel"]');
          await page.waitForFunction(() => toasts.includes("اتلغى طلب الرجوع"));
          await page.waitForSelector('.lr-panel [data-lr-row="L1"] [data-lr-act="open"]');
          await page.click(".lr-panel .lr-head [data-lr-close]"); await page.waitForSelector(".lr-panel", { state: "detached" });
        }
      }
      if (c.role === "hr2") {
        // a leave recorded with fewer balance days than its calendar days: the dates still drive the cut, with a clear warning
        await page.click('[data-r="L3"] [data-lr-open="L3"]'); await page.waitForSelector(".lr-form .lr-window");
        const hd = await page.locator(".lr-form .lr-body").innerText(); assert(hd.includes("من 15 نوفمبر 2026 لـ 15 ديسمبر 2026 · 31 يوم"), "header shows calendar days " + tag + ": " + hd);
        const s3 = await page.locator(".lr-form [data-lr-sum]").innerText();
        assert(s3.includes("من 15 نوفمبر 2026 لـ 5 ديسمبر 2026 · 21 يوم") && s3.includes("اتشال منها 10 أيام") && s3.includes("يرجع للرصيد يوم واحد"), "odd leave summary " + tag + ": " + s3);
        const w3 = await page.locator(".lr-form [data-lr-warn]").innerText();
        assert(w3.includes("متسجلة بـيوم واحد بس في الرصيد مع إنها 31 يوم"), "warning " + tag + ": " + w3);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "form-odd-" + width + ".png") });
        await page.click(".lr-form .lr-x"); await page.waitForSelector(".lr-form", { state: "detached" });
        await page.click("[data-lr-entry] [data-lr-panel]"); await page.waitForSelector('.lr-panel [data-lr-row="L2"] [data-lr-act="approve"]');
        assert((await page.locator(".lr-panel [data-lr-list]").innerText()).includes("محتاجة مراجعتك (1)"), "review section " + tag);
        assert(await page.locator(".lr-panel .lr-head [data-lr-close]").isVisible(), "✕ on the panel " + tag);
        // search (rule 12): Arabic-folded
        await page.fill(".lr-panel [data-lr-search]", "احمد");
        assert(await page.locator('.lr-panel [data-lr-row="L2"]').isHidden() && await page.locator('.lr-panel [data-lr-row="L1"]').isVisible(), "search filters " + tag);
        await page.fill(".lr-panel [data-lr-search]", "EMP-000102"); assert(await page.locator('.lr-panel [data-lr-row="L2"]').isVisible(), "search by code " + tag);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "panel-" + c.role + "-" + width + ".png") });
        await page.click('.lr-panel [data-lr-row="L2"] [data-lr-act="reject"]'); await page.waitForSelector(".lr-review");
        await page.click(".lr-review [data-lr-confirm]"); assert((await page.locator(".lr-review .lr-err").innerText()).includes("اكتب سبب الرفض"), "reject needs reason " + tag);
        await page.keyboard.press("Escape"); await page.waitForSelector(".lr-review", { state: "detached" });
        await page.click('.lr-panel [data-lr-row="L2"] [data-lr-act="approve"]'); await page.waitForSelector(".lr-review");
        await page.click(".lr-review [data-lr-confirm]"); await page.waitForSelector(".lr-done");
        const done = await page.locator(".lr-done").innerText();
        assert(done.includes("الإجازة اتقصّرت") && done.includes("6 ديسمبر 2026") && done.includes("250 ج"), "result window " + tag + ": " + done);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "done-" + c.role + "-" + width + ".png") });
        await page.click(".lr-done .lr-x"); await page.waitForSelector(".lr-done", { state: "detached" });
        const rev = await page.evaluate(() => calls.filter((x) => x[1].p_action === "review").map((x) => x[1].p_payload));
        assert.deepEqual(rev, [{ id: "L2", decision: "approved", note: "" }], "review payload " + tag);
        await page.waitForSelector('.lr-panel [data-lr-row="L2"] .calm-status.blue');
        assert((await page.locator('.lr-panel [data-lr-row="L2"]').innerText()).includes("كانت لحد 9 ديسمبر 2026"), "old date kept " + tag);
        await page.click(".lr-panel .lr-head [data-lr-close]");
      }
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "no sideways scroll " + tag);
      assert(!/[٠-٩]/.test(await page.locator("body").innerText()), "English digits " + tag);
      assert.deepEqual(errors, [], "no page errors " + tag);
      await page.close();
    }
  } finally { await browser.close(); }
  console.log("PASS hr leave return DOM: HR request/cancel, second-HR review (reject reason, approve → result), super admin direct, employee hidden, search, ✕/Esc, 1280/390, English digits.");
})().catch((e) => { console.error(e); process.exit(1); });

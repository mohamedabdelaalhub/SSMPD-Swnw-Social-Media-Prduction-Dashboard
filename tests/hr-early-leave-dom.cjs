// «الخروج بدري» (owner 2026-12-04, rules 8/9/10/12, help hr-early-leave): every button of assets/js/hr/hr-early-leave.js pressed with
// the role that uses it, against a mocked server that answers like public.hr_early_leave / hr_command and refuses what it refuses
// (the real RPCs are proven in tests/hr-early-leave-sql.cjs and the live dry-run tests/hr-early-leave-live-rollback.sql).
//   - owner (super admin + target approver): home card «شوف مين» → window ✕, search (Arabic folded), «اطّلعت» → ack, «خيارات متقدمة»
//     → «احفظ الإعدادات» → settings_set; Esc closes;
//   - HR (has_hr_access): same list, «اطّلعت», NO «خيارات متقدمة» (the server refuses settings_set);
//   - nursing: no manager card (list refused); «قدّم طلب إذن» → reason required → hr_command('request', kind 'permission') →
//     «طلب الإذن مستني الموافقة»; ✕ closes;
//   - designer with nothing: no card; bell targets open the windows; 1280 and 390 wide: no sideways scroll; English digits only.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.EL_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-05-hr-early-leave") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
const shot = async (page, name) => { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, name + ".png"), fullPage: true }); };
(async () => {
  const src = fs.readFileSync(path.join(ROOT, "assets/js/personal-home.js"), "utf8"), html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8"), app = fs.readFileSync(path.join(ROOT, "assets/js/app.js"), "utf8");
  assert(src.includes("<div data-early-leave hidden></div>") && src.includes("window.SSMPDEarlyLeave.mountHome(root,admin)"), "home slot + mount call");
  assert(html.indexOf("assets/js/hr/hr-early-leave.js?v=") > html.indexOf("assets/js/personal-home.js?v="), "hr-early-leave.js loads after personal-home.js");
  assert(html.includes("assets/css/hr-early-leave.css?v="), "css linked");
  assert(app.includes("if(type==='hr_early')") && app.includes("if(type==='hr_early_me')"), "bell notices open the windows");
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const cases = [{ role: "super_admin", owner: true, mgr: true }, { role: "accountant", hr: true, mgr: true }, { role: "nursing", staff: true }, { role: "designer" }];
  try {
    for (const width of [1280, 390]) for (const c of cases) {
      const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = [];
      page.on("pageerror", (e) => errors.push(e.message));
      await page.route("**/*", (r) => {
        const u = new URL(r.request().url());
        if (u.origin !== "https://el.test") return r.abort();
        if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="home"><div data-early-leave hidden></div></main></body></html>' });
        return r.fulfill({ path: path.join(ROOT, u.pathname) });
      });
      await page.goto("https://el.test/");
      for (const f of ["styles", "dashboard-theme", "personal-home", "hr-early-leave"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
      await page.evaluate((c) => {
        window.calls = []; window.toasts = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
        const T = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
        const y = new Date(T + "T12:00:00Z"); y.setUTCDate(y.getUTCDate() - 1); const Y = y.toISOString().slice(0, 10);
        window.T = T;
        const S = { grace_min: 15, rate_factor: 1, start_day: "2026-12-06" };
        const rows = [
          { person_id: "P1", day: T, code: "EMP-000007", full_name: "هدى حمدى", department: "التمريض", exp_end: "21:30", last_out: "20:07", early_min: 83, deduct_min: 68, permitted: false, acked: false },
          { person_id: "P2", day: T, code: "EMP-000009", full_name: "إيمان على", department: "خدمة العملاء", exp_end: "22:00", last_out: "21:00", early_min: 60, deduct_min: 0, permitted: true, acked: false },
          { person_id: "P3", day: Y, code: "EMP-000011", full_name: "أحمد سامى", department: "الاستقبال", exp_end: "16:00", last_out: "15:20", early_min: 40, deduct_min: 25, permitted: false, acked: false }];
        let mine = c.staff ? [{ day: T, exp_end: "21:30", last_out: "20:07", early_min: 83, deduct_min: 68, permitted: false, pending: false }] : [];
        const refuse = (m) => Promise.resolve({ data: null, error: { message: m } });
        window.SSMPDDb = { client: { rpc: (fn, args) => {
          calls.push({ fn, args: JSON.parse(JSON.stringify(args || {})) });
          if (fn === "hr_early_leave") {
            const a = args.p_action, p = args.p_payload || {};
            if (["list", "ack", "settings"].includes(a) && !c.mgr) return refuse("للمالك والمدير العام والموارد البشرية بس");
            if (a === "list") return Promise.resolve({ data: { from: p.from, to: p.to, grace: S.grace_min, can_settings: !!c.owner, rows: rows.filter((r) => r.day >= p.from && r.day <= p.to) }, error: null });
            if (a === "ack") { rows.forEach((r) => { if (r.person_id === p.person_id && r.day === p.day) r.acked = true; }); return Promise.resolve({ data: { ok: true }, error: null }); }
            if (a === "settings") return Promise.resolve({ data: { ...S, can_edit: !!c.owner }, error: null });
            if (a === "settings_set") { if (!c.owner) return refuse("إعدادات الخروج بدري للمالك بس"); S.grace_min = p.grace_min; return Promise.resolve({ data: { ...S, can_edit: true }, error: null }); }
            if (a === "mine") return Promise.resolve({ data: c.staff ? { person_id: "ME", grace: 15, rows: mine } : { rows: [], grace: 15 }, error: null });
          }
          if (fn === "hr_command" && args.p_action === "request") {
            const p = args.p_payload; if (p.person_id !== "ME" || p.kind !== "permission" || !(p.note || "").trim()) return refuse("بيانات الطلب");
            mine = mine.map((r) => r.day === p.from_date ? { ...r, pending: true } : r); return Promise.resolve({ data: "REQ1", error: null });
          }
          return refuse("unexpected " + fn);
        } } };
      }, c);
      await page.addScriptTag({ url: "/assets/js/hr/hr-early-leave.js" });
      await page.evaluate(() => window.SSMPDEarlyLeave.mountHome(document.getElementById("home"), { id: "A", role: "x" }));
      const slot = page.locator("[data-early-leave]");
      const noOverflow = async (what) => { const o = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth); assert(o <= 0, what + " overflows " + o + "px at " + width); };
      const latin = async (what) => { const t = await page.evaluate(() => document.body.innerText); assert(!/[٠-٩]/.test(t), what + ": Arabic-Indic digits"); };
      if (c.mgr) {
        await page.waitForSelector("[data-el-home-mgr]");
        assert.match(await slot.innerText(), /1 خرج بدري النهارده من غير إذن/, c.role + ": count of not permitted, not acked (today)");
        await noOverflow("home"); await latin("home"); if (c.owner) await shot(page, "home-owner-" + width);
        await page.click("[data-el-open]");
        await page.waitForSelector(".el-board [data-el-row]");
        assert.equal(await page.locator(".el-board [data-el-row]").count(), 3, "last 7 days");
        assert.match(await page.locator(".el-board").innerText(), /هيتخصم 68/);
        assert.match(await page.locator(".el-board").innerText(), /عنده إذن/);
        if (c.owner) await shot(page, "window-owner-" + width);
        await page.fill("[data-el-search-input]", "ايمان");
        assert.equal(await page.locator(".el-board [data-el-row]:not([hidden])").count(), 1, "search folds إ → ا");
        await page.fill("[data-el-search-input]", "");
        await page.click('[data-el-ack="P1"]');
        await page.waitForFunction(() => calls.some((x) => x.fn === "hr_early_leave" && x.args.p_action === "ack" && x.args.p_payload.person_id === "P1"));
        await page.waitForSelector('[data-el-ack="P1"]', { state: "detached" });
        const adv = await page.locator("[data-el-adv]").count();
        if (c.owner) {
          assert.equal(adv, 1, "owner sees the settings");
          await page.click("[data-el-adv] summary"); await page.waitForSelector("[data-el-grace]");
          await page.fill("[data-el-grace]", "20"); await page.click("[data-el-save]");
          await page.waitForFunction(() => toasts.includes("اتحفظت الإعدادات"));
          assert(await page.evaluate(() => calls.some((x) => x.args.p_action === "settings_set" && x.args.p_payload.grace_min === 20)));
        } else assert.equal(adv, 0, "HR does not see the owner's settings");
        await noOverflow("window"); await latin("window");
        await page.keyboard.press("Escape"); await page.waitForSelector(".el-board", { state: "detached" });
        await page.evaluate(() => window.SSMPDEarlyLeave.open(window.T)); await page.waitForSelector(".el-board [data-el-close]");
        await page.click(".el-board [data-el-close]"); await page.waitForSelector(".el-board", { state: "detached" });
      } else if (c.staff) {
        await page.waitForSelector("[data-el-home-mine]"); await shot(page, "home-nurse-" + width);
        assert.equal(await page.locator("[data-el-home-mgr]").count(), 0, "no manager card for a nurse");
        assert.match(await slot.innerText(), /خرجت بدري 83 دقيقة النهارده — هتتخصم من مرتبك، إلا لو قدّمت طلب إذن واتوافق عليه/);
        await page.click("[data-el-open-mine]");
        await page.waitForSelector(".el-mine [data-el-req]");
        await page.click(".el-mine [data-el-req]");
        await page.click(".el-mine .el-form [type=submit]");
        assert.equal(await page.evaluate(() => calls.filter((x) => x.fn === "hr_command").length), 0, "empty reason is not sent");
        await page.fill(".el-mine [data-el-note]", "مشوار ضروري للدكتور");
        await page.click(".el-mine .el-form [type=submit]");
        await page.waitForSelector(".el-mine .el-chip.el-grey");
        assert.match(await page.locator(".el-mine").innerText(), /طلب الإذن مستني الموافقة/); await shot(page, "mine-nurse-" + width);
        const rq = await page.evaluate(() => calls.find((x) => x.fn === "hr_command").args);
        assert.equal(rq.p_payload.kind, "permission"); assert.equal(rq.p_payload.from_date, await page.evaluate(() => window.T)); assert(rq.p_payload.units > 0);
        await noOverflow("mine"); await latin("mine");
        await page.click(".el-mine [data-el-close]"); await page.waitForSelector(".el-mine", { state: "detached" });
        await page.waitForSelector("[data-el-home-mine]", { state: "detached" }); // the home card refreshes: the request is pending now
      } else {
        await page.waitForTimeout(200);
        assert.equal(await slot.isHidden(), true, "nothing for a role with no early leaves and no rights");
      }
      assert.deepEqual(errors, [], c.role + " page errors");
      await page.close();
    }
  } finally { await browser.close(); }
  console.log("PASS hr-early-leave-dom: owner / HR / nursing / designer at 1280 and 390 — cards, window ✕ + Esc, search, اطّلعت, owner-only settings, permission request.");
})().catch((e) => { console.error(e); process.exit(1); });

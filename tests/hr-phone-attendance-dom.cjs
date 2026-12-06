// «حضور بالموبايل» (owner 2026-12-06 «نفّذ بالموقع وواي فاي المركز» / «موافق، 100 متر كفاية ومن غير سيلفي» / «ايوة ضيف ربط
// الموبايل»; rules 8/9/10/12, help hr-phone-attendance): every button of assets/js/hr/hr-phone-attendance.js pressed with the role
// that uses it, against a mocked public.hr_phone_attendance that answers and refuses like the real one (the RPC itself is proven
// on PostgreSQL by tests/hr-phone-attendance-sql.cjs and live by tests/hr-phone-attendance-live-rollback.sql). The phone's position
// is Playwright's geolocation.
//   - nurse (switched on): home card → location ✓ + Wi-Fi ✓ → «سجّل حضور» → «اتسجل حضورك» (lat / lng / accuracy / device key sent)
//     → «تمام» → «سجّل انصراف»; off the center network: button disabled + «جرّب تاني»; far away: «إنت مش جوه المركز»;
//   - reception (not switched on): no card;
//   - HR: entry «حضور بالموبايل» → panel ✕/Esc, search (Arabic folded), «فعّل» needs a reason → set_person, «فك ربط الموبايل»
//     → unbind, «سجّل شبكة المركز من هنا» → network_add, «مكاني دلوقتي» → settings_set, «شيل» → network_remove;
//   1280 and 390 wide: no sideways scroll; English digits only.
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.PA_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-06-hr-phone-attendance") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
const CENTER = { latitude: 29.9792, longitude: 31.1342 };
(async () => {
  const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8"), home = fs.readFileSync(path.join(ROOT, "assets/js/personal-home.js"), "utf8"),
    nav = fs.readFileSync(path.join(ROOT, "assets/js/hr/hr-navigation.js"), "utf8");
  assert(html.includes("assets/js/hr/hr-phone-attendance.js?v=") && html.includes("assets/css/hr-phone-attendance.css?v="), "files linked");
  assert(home.includes("<div data-phone-att hidden></div>") && home.includes("window.SSMPDPhoneAttendance.mountHome(root,admin)"), "home slot + mount");
  assert(nav.includes("if(manager&&w.SSMPDPhoneAttendance)w.SSMPDPhoneAttendance.mount(shells.settings);"), "HR entry in settings");
  const { chromium } = require("playwright"); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const cases = [{ role: "nursing", id: "A-NUR", on: true, net: true, pos: { ...CENTER, accuracy: 15 } },
    { role: "nursing", id: "A-NUR", on: true, net: false, pos: { ...CENTER, accuracy: 15 }, tag: "offnet" },
    { role: "nursing", id: "A-NUR", on: true, net: true, pos: { latitude: 29.99, longitude: 31.1342, accuracy: 15 }, tag: "far" },
    { role: "reception", id: "A-REC", on: false, net: true, pos: { ...CENTER, accuracy: 15 } },
    { role: "hr", id: "A-HR", hr: true, net: true, pos: { ...CENTER, accuracy: 12 } }];
  try {
    for (const width of [1280, 390]) for (const c of cases) {
      const tag = (c.tag || c.role) + "@" + width;
      const ctx = await browser.newContext({ viewport: { width, height: 900 }, geolocation: c.pos, permissions: ["geolocation"] });
      const page = await ctx.newPage(), errors = []; page.on("pageerror", (e) => errors.push(e.message));
      await page.route("**/*", (r) => {
        const u = new URL(r.request().url());
        if (u.origin !== "https://pa.test") return r.abort();
        if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="home"><div data-phone-att hidden></div></main><div data-settings></div></body></html>' });
        return r.fulfill({ path: path.join(ROOT, u.pathname) });
      });
      await page.goto("https://pa.test/");
      for (const f of ["styles", "swnw-calm", "hr-phone-attendance"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
      await page.evaluate((c) => {
        window.calls = []; window.toasts = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
        const S = { lat: 29.9792, lng: 31.1342, radius_m: 100, max_accuracy_m: 100 };
        const today = []; const people = [
          { person_id: "P1", code: "EMP-000003", name: "شهد مختار", department: "التمريض", enabled: true, reason: "الجهاز مش بيقرا بصمتها", bound: true, mapped: true },
          { person_id: "P2", code: "EMP-000009", name: "منار موسى", department: "الاستقبال", enabled: false, bound: false, mapped: true },
          { person_id: "P3", code: "EMP-000077", name: "موظف جديد", department: "الاستقبال", enabled: false, bound: false, mapped: false }];
        let nets = [{ id: "N1", label: "المركز — الاستقبال", created_at: "2026-12-06T10:00:00Z", by: "HR" }];
        const err = (m) => ({ data: null, error: { message: m } });
        window.SSMPDDb = { client: { rpc: async (n, a) => {
          calls.push([n, JSON.parse(JSON.stringify(a))]);
          const p = a.p_payload || {};
          if (a.p_action === "status") return { data: c.on ? { enabled: true, name: "x", network_ok: c.net, network_label: c.net ? "المركز — الاستقبال" : null, center_set: true,
            center_lat: S.lat, center_lng: S.lng, radius_m: 100, max_accuracy_m: 100, bound: true, mapped: true, today: today.slice() } : { enabled: false }, error: null };
          if (a.p_action === "punch") {
            if (!c.on || !c.net) return { data: { ok: false, reason: "إنت مش على واي فاي المركز — اقفل بيانات الموبايل واتوصل بشبكة المركز", kind: p.kind }, error: null };
            const at = "2026-12-06T07:02:00Z"; today.push({ at, kind: p.kind }); return { data: { ok: true, kind: p.kind, at, distance_m: 10, bound_now: false }, error: null };
          }
          if (!c.hr) return err("إعداد الحضور بالموبايل للموارد البشرية");
          if (a.p_action === "admin") return { data: { can_manage: true, settings: { ...S }, my_ip: "41.33.1.1", my_network_ok: nets.length === 0 ? false : false, networks: nets, people,
            refused: [{ at: "2026-12-06T08:00:00Z", name: "شهد مختار", kind: "in", reason: "إنت مش على واي فاي المركز" }] }, error: null };
          if (a.p_action === "set_person") { if (!p.reason || p.reason.length < 3) return err("اكتب السبب"); const x = people.find((q) => q.person_id === p.person_id); x.enabled = p.enabled; x.reason = p.reason; return { data: { enabled: p.enabled }, error: null }; }
          if (a.p_action === "unbind") { const x = people.find((q) => q.person_id === p.person_id); x.bound = false; return { data: { bound: false }, error: null }; }
          if (a.p_action === "network_add") { nets = nets.concat([{ id: "N2", label: p.label, created_at: "2026-12-06T12:00:00Z", by: "HR" }]); return { data: { id: "N2" }, error: null }; }
          if (a.p_action === "network_remove") { nets = nets.filter((x) => x.id !== p.id); return { data: { removed: true }, error: null }; }
          if (a.p_action === "settings_set") { S.lat = p.lat; S.lng = p.lng; return { data: S, error: null }; }
          return err("إجراء غير معروف");
        } } };
      }, c);
      await page.addScriptTag({ url: "/assets/js/latin-digits.js" });
      await page.addScriptTag({ url: "/assets/js/hr/hr-phone-attendance.js" });
      await page.evaluate(() => { window.SSMPDPhoneAttendance.mountHome(document.getElementById("home")); window.SSMPDPhoneAttendance.mount(document.querySelector("[data-settings]")); });
      if (!c.on) {
        await page.waitForFunction(() => calls.some((x) => x[1].p_action === "status"));
        await page.waitForTimeout(150);
        assert(await page.locator("[data-phone-att]").isHidden(), "no card when not switched on " + tag);
      } else {
        await page.waitForSelector('[data-pa-card] [data-pa-chk="loc"] .calm-halo:not(.grey)');
        const card = await page.locator("[data-pa-card]").innerText();
        if (c.tag === "offnet") {
          assert(card.includes("إنت مش على واي فاي المركز") && await page.locator("[data-pa-punch]").isDisabled(), "off network: disabled " + tag);
          await page.click("[data-pa-retry]"); await page.waitForFunction(() => calls.filter((x) => x[1].p_action === "status").length >= 2);
        } else if (c.tag === "far") {
          assert(card.includes("إنت مش جوه المركز") && await page.locator("[data-pa-punch]").isDisabled(), "far: disabled " + tag + ": " + card);
        } else {
          assert(card.includes("إنت جوه المركز") && card.includes("متوصل بواي فاي المركز") && card.includes("لسه ما سجلتش حضور"), "checks ✓ " + tag + ": " + card);
          if (SHOTS) await page.locator("[data-pa-card]").screenshot({ path: path.join(SHOTS, "card-" + width + ".png") });
          await page.click('[data-pa-punch="in"]'); await page.waitForSelector("[data-pa-card] .pa-res");
          assert((await page.locator("[data-pa-card]").innerText()).includes("اتسجل حضورك"), "in recorded " + tag);
          const pl = await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").pop()[1].p_payload);
          assert(pl.kind === "in" && Math.abs(pl.lat - 29.9792) < 1e-6 && pl.accuracy === 15 && pl.device_key.length >= 16, "punch payload " + tag);
          const key1 = pl.device_key;
          await page.click("[data-pa-again]"); await page.waitForSelector('[data-pa-punch="out"]:not([disabled])');
          assert((await page.locator("[data-pa-card]").innerText()).includes("النهارده: حضور"), "today line " + tag);
          await page.click('[data-pa-punch="out"]'); await page.waitForSelector("[data-pa-card] .pa-res");
          const pl2 = await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").pop()[1].p_payload);
          assert(pl2.kind === "out" && pl2.device_key === key1, "same phone key on every punch " + tag);
        }
      }
      if (c.hr) {
        await page.waitForSelector("[data-pa-entry]:not([hidden])");
        await page.click("[data-pa-open]"); await page.waitForSelector('.pa-panel [data-pa-person="P1"]');
        assert(await page.locator(".pa-panel .pa-head [data-pa-close]").isVisible(), "✕ on the panel " + tag);
        assert(await page.locator('.pa-panel [data-pa-person="P3"] [data-pa-act="on"]').isDisabled(), "not mapped → can't switch on " + tag);
        await page.fill(".pa-panel [data-pa-search]", "منار");
        assert(await page.locator('.pa-panel [data-pa-person="P1"]').isHidden() && await page.locator('.pa-panel [data-pa-person="P2"]').isVisible(), "search " + tag);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "panel-" + width + ".png") });
        await page.click('.pa-panel [data-pa-person="P2"] [data-pa-act="on"]'); await page.waitForSelector(".pa-ask");
        await page.click(".pa-ask [data-pa-ok]"); assert((await page.locator(".pa-ask .pa-err").innerText()).includes("اكتب السبب"), "reason required " + tag);
        await page.fill(".pa-ask [name=v]", "الجهاز مش بيقرا بصمتها"); await page.click(".pa-ask [data-pa-ok]"); await page.waitForSelector(".pa-ask", { state: "detached" });
        await page.waitForSelector('.pa-panel [data-pa-person="P2"] [data-pa-act="off"]');
        await page.fill(".pa-panel [data-pa-search]", "");
        await page.click('.pa-panel [data-pa-person="P1"] [data-pa-act="unbind"]'); await page.waitForSelector(".pa-ask");
        await page.fill(".pa-ask [name=v]", "غيّرت موبايلها"); await page.click(".pa-ask [data-pa-ok]"); await page.waitForSelector(".pa-ask", { state: "detached" });
        await page.waitForFunction(() => !document.querySelector('.pa-panel [data-pa-person="P1"] [data-pa-act="unbind"]'));
        await page.click('.pa-panel [data-pa-act="net-add"]'); await page.waitForSelector(".pa-ask");
        await page.keyboard.press("Escape"); await page.waitForSelector(".pa-ask", { state: "detached" });
        assert(await page.locator(".pa-panel").isVisible(), "Esc closes only the small window " + tag);
        await page.click('.pa-panel [data-pa-act="net-add"]'); await page.waitForSelector(".pa-ask");
        await page.fill(".pa-ask [name=v]", "المركز — الدور التاني"); await page.click(".pa-ask [data-pa-ok]"); await page.waitForSelector(".pa-ask", { state: "detached" });
        await page.waitForFunction(() => document.querySelector(".pa-panel").innerText.includes("المركز — الدور التاني"));
        await page.click('.pa-panel [data-pa-act="center"]'); await page.waitForFunction(() => calls.some((x) => x[1].p_action === "settings_set"));
        await page.click('.pa-panel [data-pa-act="net-remove"][data-id="N1"]'); await page.waitForFunction(() => calls.some((x) => x[1].p_action === "network_remove"));
        const sent = await page.evaluate(() => calls.filter((x) => x[1].p_action !== "admin" && x[1].p_action !== "status").map((x) => [x[1].p_action, x[1].p_payload]));
        assert.deepEqual(sent.map((x) => x[0]), ["set_person", "unbind", "network_add", "settings_set", "network_remove"], "HR actions " + tag);
        assert.deepEqual(sent[0][1], { person_id: "P2", enabled: true, reason: "الجهاز مش بيقرا بصمتها" }, "set_person payload " + tag);
        assert(Math.abs(sent[3][1].lat - 29.9792) < 1e-6, "center = my position " + tag);
        await page.click(".pa-panel .pa-head [data-pa-close]"); await page.waitForSelector(".pa-panel", { state: "detached" });
      } else {
        await page.waitForTimeout(100);
        assert(await page.locator("[data-pa-entry]").isHidden(), "no HR entry for " + tag);
      }
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "no sideways scroll " + tag);
      assert(!/[٠-٩]/.test(await page.locator("body").innerText()), "English digits " + tag);
      assert.deepEqual(errors, [], "no page errors " + tag);
      await ctx.close();
    }
  } finally { await browser.close(); }
  console.log("PASS hr phone attendance DOM: nurse in/out (location + Wi-Fi ✓, same phone key), off-network / far refused, reception no card, HR panel (search, switch on with reason, unbind, network add/remove, center = my position, ✕/Esc), 1280/390, English digits.");
})().catch((e) => { console.error(e); process.exit(1); });

// «الحضور اللحظي» + «أرشيف الحضور بالموبايل (بالصور)» (owner 2026-12-08 «خلي الأرشيف يظهر في الحضور اللحظي», relayed by main chat 7;
// rules 9/10/11, help hr-phone-attendance). The real hub (hr-attendance-hub.js) + «الآن (مباشر)» (hr-presence.js) + hr-phone-attendance.js
// against a mocked hr_presence_snapshot and a mocked public.hr_phone_attendance that answers 'archive' like the server
// (clinic_people.manage(): HR / general manager / super admin) and refuses everyone else:
//   - GM / super admin / HR: the header button shows, opens the same archive('all') (rows + photos load, ✕ closes); the person
//     with a phone punch today gets a small selfie thumb in his row (signed URL), the one without gets none; a tap on the thumb opens
//     the big photo (not the person's popup), ✕ closes it; the thumb survives the page redrawing (search);
//   - a plain employee (server refuses 'archive'): no button, no thumbs.
//   - «الإعدادات» entry (mount) untouched: still exported. 1280 and 390 wide: no sideways scroll.
// PA_SHOTS=1 saves docs/ui-references/shots/2026-12-08-hr-presence-phone-archive/*.png
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.PA_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-08-hr-presence-phone-archive") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
(async () => {
  const hub = fs.readFileSync(path.join(ROOT, "assets/js/hr/hr-attendance-hub.js"), "utf8"), nav = fs.readFileSync(path.join(ROOT, "assets/js/hr/hr-navigation.js"), "utf8");
  assert(hub.includes("w.SSMPDPhoneAttendance.mountPresence(root)"), "hub mounts the presence archive");
  assert(nav.includes("if(manager&&w.SSMPDPhoneAttendance)w.SSMPDPhoneAttendance.mount(shells.settings);"), "settings entry kept (rule 11)");
  const { chromium } = require("playwright"); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const cases = [{ role: "general_manager", ok: true }, { role: "super_admin", ok: true }, { role: "hr", ok: true }, { role: "page_manager", ok: false }];
  for (const width of [1280, 390]) for (const c of cases) {
    const tag = c.role + "@" + width;
    const ctx = await browser.newContext({ viewport: { width, height: 900 }, deviceScaleFactor: 1 });
    const page = await ctx.newPage(), errors = []; page.on("pageerror", (e) => errors.push(e.message));
    await page.route("**/*", (r) => {
      const u = new URL(r.request().url());
      if (u.origin !== "https://pa.test") return r.abort();
      if (u.pathname === "/") return r.fulfill({ contentType: "text/html", body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><section data-hr-section="presence"></section></body></html>' });
      return r.fulfill({ path: path.join(ROOT, u.pathname) });
    });
    await page.goto("https://pa.test/");
    for (const f of ["styles", "swnw-calm", "attendance-hub", "hr-phone-attendance"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
    await page.evaluate((c) => {
      window.calls = []; window.signs = []; window.toasts = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
      window.SSMPDAuth = { currentAdmin: { id: "ME", role: c.role } };
      const now = new Date(), iso = (m) => new Date(now.getTime() - m * 60e3).toISOString();
      const PHOTO = "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="480" height="640"><rect width="480" height="640" fill="#D9E2F6"/><circle cx="240" cy="250" r="110" fill="#8A919C"/><rect x="90" y="400" width="300" height="240" rx="120" fill="#8A919C"/></svg>');
      const esc = (v) => String(v == null ? "" : v).replace(/[&<>"']/g, (ch) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch]));
      const snap = { now: now.toISOString(), can_manage: c.ok, rows: [
        { person_id: "P1", mapped: true, state: "in", full_name: "شهد مختار", code: "EMP-000003", department: "التمريض", job_title: "ممرضة", last_in_at: iso(90), last_punch_at: iso(90), device_user_id: 3, device_id: "D1" },
        { person_id: "P2", mapped: true, state: "in", full_name: "منار موسى", code: "EMP-000009", department: "الاستقبال", job_title: "استقبال", last_in_at: iso(60), last_punch_at: iso(60), device_user_id: 9, device_id: "D1" }],
        last_beat_at: iso(1), last_device_at: iso(1) };
      window.SSMPDWorkforceUtils = { escape: esc, rpc: async (n) => { calls.push(["wf", n]); if (n === "hr_presence_snapshot") return JSON.parse(JSON.stringify(snap)); return null; } };
      const log = [
        { id: 12, at: iso(90), kind: "in", ok: true, person_id: "P1", name: "شهد مختار", code: "EMP-000003", distance_m: 12, selfie_path: "P1/2026-12-08/00000000-0000-4000-8000-000000000012.jpg" },
        { id: 11, at: iso(400), kind: "out", ok: true, person_id: "P1", name: "شهد مختار", code: "EMP-000003", distance_m: 10, selfie_path: "P1/2026-12-08/00000000-0000-4000-8000-000000000011.jpg" },
        { id: 10, at: iso(95), kind: "in", ok: false, reason: "إنت مش على واي فاي المركز", person_id: "P2", name: "منار موسى", code: "EMP-000009", distance_m: 30, selfie_path: "P2/2026-12-08/00000000-0000-4000-8000-000000000010.jpg" }];
      const storage = { from: (b) => ({ createSignedUrl: async (p, s) => { signs.push([b, p, s]); return { data: { signedUrl: PHOTO + "#" + encodeURIComponent(p) }, error: null }; } }) };
      window.SSMPDDb = { client: { storage, rpc: async (n, a) => {
        calls.push([n, JSON.parse(JSON.stringify(a))]);
        const p = a.p_payload || {};
        if (a.p_action !== "archive") return { data: null, error: { message: "إجراء غير معروف" } };
        if (!c.ok) return { data: null, error: { message: "أرشيف الحضور بالموبايل للموارد البشرية والمدير العام" } };
        const rows = log.filter((x) => p.result === "ok" ? x.ok : p.result === "refused" ? !x.ok : true);
        return { data: { rows: rows.slice(p.offset || 0, (p.offset || 0) + (p.limit || 50)), total: rows.length, people: [{ person_id: "P1", name: "شهد مختار", code: "EMP-000003" }, { person_id: "P2", name: "منار موسى", code: "EMP-000009" }] }, error: null };
      } } };
    }, c);
    for (const f of ["latin-digits.js", "hr/hr-attendance-core.js", "hr/hr-presence.js", "hr/hr-attendance-hub.js", "hr/hr-phone-attendance.js"]) await page.addScriptTag({ url: "/assets/js/" + f });
    await page.evaluate(() => window.SSMPDHRAttendance.mount(document.querySelector("[data-hr-section]"), true, { people: [], tab: "now" }));
    await page.waitForSelector('[data-presence-person][data-pp="P1"]');
    await page.waitForFunction(() => calls.some((x) => x[1] && x[1].p_action === "archive"));
    await page.waitForTimeout(150);
    const btn = page.locator("[data-pa-presence]");
    const first = await page.evaluate(() => calls.find((x) => x[1] && x[1].p_action === "archive")[1].p_payload);
    assert.equal(first.result, "ok", "probe asks for today's accepted punches " + tag); assert.equal(first.from, first.to, "today only " + tag);
    if (!c.ok) {
      assert(await btn.isHidden(), "plain employee: no archive button " + tag);
      assert.equal(await page.locator("[data-pa-pthumb]").count(), 0, "plain employee: no thumbs " + tag);
    } else {
      assert(await btn.isVisible(), "archive button in «الحضور اللحظي» " + tag);
      assert.equal((await btn.innerText()).trim(), "أرشيف الحضور بالموبايل (بالصور)", "button label " + tag);
      // thumbs: P1 (accepted punch today) yes — the latest one; P2 (refused only) no
      await page.waitForFunction(() => { const i = document.querySelector('[data-pp="P1"] [data-pa-pthumb] img'); return i && i.src && i.complete; });
      assert.equal(await page.locator('[data-pp="P1"] [data-pa-pthumb]').getAttribute("data-pa-photo"), "P1/2026-12-08/00000000-0000-4000-8000-000000000012.jpg", "latest selfie " + tag);
      assert.equal(await page.locator('[data-pp="P2"] [data-pa-pthumb]').count(), 0, "no accepted phone punch → no thumb " + tag);
      const fit = await page.evaluate(() => { const li = document.querySelector('[data-pp="P1"]'), t = li.querySelector(".nm .t"), th = li.querySelector("[data-pa-pthumb]").getBoundingClientRect(), r = li.getBoundingClientRect();
        return { nameFits: t.scrollWidth <= t.clientWidth + 1, inRow: th.left >= r.left - 1 && th.right <= r.right + 1 && th.top >= r.top - 1 && th.bottom <= r.bottom + 1, size: Math.round(th.width) }; });
      assert(fit.nameFits && fit.inRow && fit.size === 34, "thumb fits in the row without cutting the name " + tag + " " + JSON.stringify(fit));
      const hb = await page.evaluate(() => { const b = document.querySelector("[data-pa-presence]"), h = document.querySelector(".att-hub .hero").getBoundingClientRect(), r = b.getBoundingClientRect(); return r.left >= h.left && r.right <= h.right && b.scrollWidth <= b.clientWidth + 1; });
      assert(hb, "header button inside the header, label not cut " + tag);
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "presence-" + width + ".png") });
      // the thumb opens the big photo, not the person's popup
      await page.click('[data-pp="P1"] [data-pa-pthumb]'); await page.waitForSelector(".pa-photo img[data-pa-big]");
      assert.equal(await page.locator("[data-pop=close]").count(), 0, "thumb tap does not open the person popup " + tag);
      assert(await page.locator(".pa-photo .pa-head [data-pa-close]").isVisible(), "✕ on the photo " + tag);
      await page.click(".pa-photo .pa-head [data-pa-close]"); await page.waitForSelector(".pa-photo", { state: "detached" });
      // the page redraws (search) → the thumb is back
      await page.fill("[data-presence-q]", "شهد"); await page.waitForTimeout(100);
      await page.waitForSelector('[data-pp="P1"] [data-pa-pthumb]');
      await page.fill("[data-presence-q]", ""); await page.waitForSelector('[data-pp="P1"] [data-pa-pthumb]');
      // the archive itself (the same archive('all'))
      await btn.click(); await page.waitForSelector(".pa-archive [data-pa-arow]");
      assert.equal(await page.locator(".pa-archive [data-pa-arow]").count(), 3, "archive rows " + tag);
      const ar = await page.evaluate(() => calls.filter((x) => x[1] && x[1].p_action === "archive").pop()[1].p_payload);
      assert.equal(ar.result, "all", "archive('all') " + tag);
      await page.waitForFunction(() => [...document.querySelectorAll(".pa-archive img[data-pa-img]")].every((i) => i.src && i.complete));
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "archive-" + width + ".png") });
      assert(await page.locator(".pa-archive .pa-head [data-pa-close]").isVisible(), "✕ on the archive " + tag);
      await page.click(".pa-archive .pa-head [data-pa-close]"); await page.waitForSelector(".pa-archive", { state: "detached" });
      const sg = await page.evaluate(() => signs.every((s) => s[0] === "hr-phone-selfies" && s[2] === 120));
      assert(sg, "photos only through 120-second signed URLs " + tag);
    }
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), "no sideways scroll " + tag);
    const txt = await page.evaluate(() => document.body.innerText);
    assert(!/[٠-٩۰-۹]/.test(txt), "English digits only " + tag);
    assert.deepEqual(errors, [], "no page errors " + tag);
    await ctx.close();
  }
  await browser.close();
  console.log("PASS hr presence phone archive DOM: GM / super admin / HR see «أرشيف الحضور بالموبايل (بالصور)» in «الحضور اللحظي» → archive('all') (rows + photos, ✕); today's last accepted selfie thumb per person (none for refused only), thumb → big photo ✕ (not the popup), survives redraw; plain employee (server refuses): no button, no thumbs; 1280/390, English digits.");
})().catch((e) => { console.error(e); process.exit(1); });

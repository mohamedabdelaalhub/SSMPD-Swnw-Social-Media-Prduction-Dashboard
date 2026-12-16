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
// Selfie + archive (owner 2026-12-07, 20261207450000): the punch opens the front camera (Chromium's fake camera), «صوّر وسجّل»
// uploads a ≤640px JPEG to <person_id>/<day>/<uuid>.jpg and sends selfie_path; camera refused → «لازم صورة سيلفي» (the attempt
// still goes to the server, without a photo); ✕ on the camera window sends nothing; nurse «سجلي» → my_archive with the photos
// (signed URLs) + photo ✕; HR «أرشيف الحضور بالموبايل» → archive, search, result filter, «عرض أكتر», photo ✕.
// PA_SHOTS=1 saves the screenshots in docs/ui-references/shots/2026-12-07-hr-phone-selfie (card / camera / archive / photo).
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
const ROOT = path.resolve(__dirname, "..");
const SHOTS = process.env.PA_SHOTS ? path.join(ROOT, "docs/ui-references/shots/2026-12-07-hr-phone-selfie") : null; if (SHOTS) fs.mkdirSync(SHOTS, { recursive: true });
const CENTER = { latitude: 29.9792, longitude: 31.1342 };
(async () => {
  const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8"), home = fs.readFileSync(path.join(ROOT, "assets/js/personal-home.js"), "utf8"),
    nav = fs.readFileSync(path.join(ROOT, "assets/js/hr/hr-navigation.js"), "utf8");
  assert(html.includes("assets/js/hr/hr-phone-attendance.js?v=") && html.includes("assets/css/hr-phone-attendance.css?v="), "files linked");
  assert(home.includes("<div data-phone-att hidden></div>") && home.includes("window.SSMPDPhoneAttendance.mountHome(root,admin)"), "home slot + mount");
  assert(nav.includes("if(manager&&w.SSMPDPhoneAttendance)w.SSMPDPhoneAttendance.mount(shells.settings);"), "HR entry in settings");
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox", "--use-fake-ui-for-media-stream", "--use-fake-device-for-media-stream"] });
  const cases = [{ role: "nursing", id: "A-NUR", on: true, net: true, pos: { ...CENTER, accuracy: 15 } },
    { role: "nursing", id: "A-NUR", on: true, net: false, pos: { ...CENTER, accuracy: 15 }, tag: "offnet" },
    { role: "nursing", id: "A-NUR", on: true, net: true, pos: { latitude: 29.99, longitude: 31.1342, accuracy: 15 }, tag: "far" },
    { role: "nursing", id: "A-NUR", on: true, net: true, pos: { ...CENTER, accuracy: 15 }, tag: "nocam", nocam: true },
    { role: "reception", id: "A-REC", on: false, net: true, pos: { ...CENTER, accuracy: 15 } },
    { role: "hr", id: "A-HR", hr: true, net: true, pos: { ...CENTER, accuracy: 12 } }];
  try {
    for (const width of [1280, 390]) for (const c of cases) {
      const tag = (c.tag || c.role) + "@" + width;
      const ctx = await browser.newContext({ viewport: { width, height: 900 }, deviceScaleFactor: 1, geolocation: c.pos, permissions: c.nocam ? ["geolocation"] : ["geolocation", "camera"] });
      if (c.nocam) await ctx.addInitScript(() => { navigator.mediaDevices.getUserMedia = () => Promise.reject(Object.assign(new Error("denied"), { name: "NotAllowedError" })); });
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
        window.calls = []; window.toasts = []; window.uploads = []; window.signs = []; window.SSMPDToast = { show: (t) => toasts.push(t) };
        const log = []; let logId = 100;
        const PHOTO = "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="480" height="640"><rect width="480" height="640" fill="#D9E2F6"/><circle cx="240" cy="250" r="110" fill="#8A919C"/><rect x="90" y="400" width="300" height="240" rx="120" fill="#8A919C"/></svg>');
        const storage = { from: (b) => ({
          upload: async (p, blob, o) => { const bm = await createImageBitmap(blob); uploads.push({ b, p, type: blob.type, size: blob.size, o, w: bm.width, h: bm.height }); return { data: { path: p }, error: null }; },
          createSignedUrl: async (p, s) => { signs.push([b, p, s]); return { data: { signedUrl: PHOTO + "#" + encodeURIComponent(p) }, error: null }; } }) };
        for (let i = 0; i < 57; i++) log.push({ id: logId++, at: new Date(Date.UTC(2026, 11, 6, 6, 0) - i * 3600e3).toISOString(), kind: i % 2 ? "out" : "in", ok: i % 5 !== 3,
          reason: i % 5 === 3 ? "إنت على بعد 340 متر من المركز — لازم تكون جوه المركز" : null, person_id: i % 3 ? "P1" : "P2", name: i % 3 ? "شهد مختار" : "منار موسى",
          code: i % 3 ? "EMP-000003" : "EMP-000009", distance_m: i % 5 === 3 ? 340 : 12, selfie_path: i % 7 === 6 ? null : (i % 3 ? "P1" : "P2") + "/2026-12-06/0000000" + i + ".jpg" });
        const S = { lat: 29.9792, lng: 31.1342, radius_m: 100, max_accuracy_m: 100 };
        const today = []; const people = [
          { person_id: "P1", code: "EMP-000003", name: "شهد مختار", department: "التمريض", enabled: true, reason: "الجهاز مش بيقرا بصمتها", bound: true, mapped: true },
          { person_id: "P2", code: "EMP-000009", name: "منار موسى", department: "الاستقبال", enabled: false, bound: false, mapped: true },
          { person_id: "P3", code: "EMP-000077", name: "موظف جديد", department: "الاستقبال", enabled: false, bound: false, mapped: false }];
        let nets = [{ id: "N1", label: "المركز — الاستقبال", created_at: "2026-12-06T10:00:00Z", by: "HR" }];
        const err = (m) => ({ data: null, error: { message: m } });
        window.SSMPDDb = { client: { storage, rpc: async (n, a) => {
          calls.push([n, JSON.parse(JSON.stringify(a))]);
          const p = a.p_payload || {};
          if (a.p_action === "my_archive") { const rows = log.filter((x) => x.person_id === "P1"); return { data: { rows: rows.slice(p.offset || 0, (p.offset || 0) + 50), total: rows.length, mine: true, people: [] }, error: null }; }
          if (a.p_action === "status") return { data: c.on ? { enabled: true, person_id: "P1", selfie_required: true, name: "x", network_ok: c.net, network_label: c.net ? "المركز — الاستقبال" : null, center_set: true,
            center_lat: S.lat, center_lng: S.lng, radius_m: 100, max_accuracy_m: 100, bound: true, mapped: true, today: today.slice() } : { enabled: false }, error: null };
          if (a.p_action === "punch") {
            if (!p.selfie_path) return { data: { ok: false, reason: "لازم صورة سيلفي وقت التسجيل — اسمح للمتصفح يستخدم الكاميرا وجرّب تاني", kind: p.kind, selfie_ok: false }, error: null };
            if (!/^P1\/\d{4}-\d{2}-\d{2}\/[0-9a-f-]{36}\.jpg$/.test(p.selfie_path)) return { data: { ok: false, reason: "صورة السيلفي مش في ملفك — صوّر تاني من الصفحة", kind: p.kind }, error: null };
            if (!c.on || !c.net) return { data: { ok: false, reason: "إنت مش على واي فاي المركز — اقفل بيانات الموبايل واتوصل بشبكة المركز", kind: p.kind }, error: null };
            const at = "2026-12-06T07:02:00Z"; today.push({ at, kind: p.kind }); return { data: { ok: true, kind: p.kind, at, distance_m: 10, bound_now: false, selfie_ok: true, selfie_path: p.selfie_path }, error: null };
          }
          if (!c.hr) return err("إعداد الحضور بالموبايل للموارد البشرية");
          if (a.p_action === "admin") return { data: { can_manage: true, settings: { ...S }, my_ip: "41.33.1.1", my_network_ok: nets.length === 0 ? false : false, networks: nets, people,
            refused: [{ at: "2026-12-06T08:00:00Z", name: "شهد مختار", kind: "in", reason: "إنت مش على واي فاي المركز" }] }, error: null };
          if (a.p_action === "archive") {
            const f = (v) => String(v || "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").toLowerCase();
            const rows = log.filter((x) => (!p.q || f(x.name + " " + x.code).includes(f(p.q))) && (!p.person_id || x.person_id === p.person_id) && (p.result === "ok" ? x.ok : p.result === "refused" ? !x.ok : true));
            return { data: { rows: rows.slice(p.offset || 0, (p.offset || 0) + 50), total: rows.length, people: people.map((x) => ({ person_id: x.person_id, name: x.name, code: x.code })) }, error: null };
          }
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
          if (c.nocam) {
            await page.click('[data-pa-punch="in"]'); await page.waitForSelector("[data-pa-card] .pa-res");
            const t = await page.locator("[data-pa-card]").innerText();
            assert(t.includes("ما اتسجلش") && t.includes("لازم صورة سيلفي"), "camera refused → refused " + tag + ": " + t);
            const pl0 = await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").pop()[1].p_payload);
            assert(!pl0.selfie_path && pl0.kind === "in", "refused attempt still sent (logged), no photo " + tag);
            assert.equal(await page.evaluate(() => uploads.length), 0, "nothing uploaded " + tag);
            await page.click("[data-pa-again]"); await page.waitForSelector('[data-pa-punch="in"]:not([disabled])');
            assert.deepEqual(errors, [], "no page errors " + tag); await ctx.close(); continue;
          }
          // ✕ on the camera window: nothing sent
          await page.click('[data-pa-punch="in"]'); await page.waitForSelector(".pa-cam [data-pa-shot]");
          assert(await page.locator(".pa-cam .pa-head [data-pa-close]").isVisible(), "✕ on the camera " + tag);
          await page.click(".pa-cam .pa-head [data-pa-close]"); await page.waitForSelector(".pa-cam", { state: "detached" });
          assert.equal(await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").length), 0, "✕ sends nothing " + tag);
          assert(await page.locator('[data-pa-punch="in"]').isEnabled(), "card back after ✕ " + tag);
          await page.click('[data-pa-punch="in"]'); await page.waitForSelector(".pa-cam [data-pa-shot]");
          await page.waitForFunction(() => { const v = document.querySelector(".pa-cam video"); return v && v.videoWidth > 0; });
          if (SHOTS) { await page.waitForTimeout(300); await page.screenshot({ path: path.join(SHOTS, "camera-" + width + ".png") }); }
          await page.click(".pa-cam [data-pa-shot]"); await page.waitForSelector("[data-pa-card] .pa-res");
          assert((await page.locator("[data-pa-card]").innerText()).includes("اتسجل حضورك"), "in recorded " + tag);
          assert(await page.locator(".pa-cam").count() === 0, "camera window closed " + tag);
          const pl = await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").pop()[1].p_payload);
          assert(pl.kind === "in" && Math.abs(pl.lat - 29.9792) < 1e-6 && pl.accuracy === 15 && pl.device_key.length >= 16, "punch payload " + tag);
          const up = await page.evaluate(() => uploads[uploads.length - 1]);
          assert(up.b === "hr-phone-selfies" && up.p === pl.selfie_path && /^P1\/\d{4}-\d{2}-\d{2}\/[0-9a-f-]{36}\.jpg$/.test(up.p) && up.type === "image/jpeg" && up.size > 500 && up.size < 600000 && up.o.upsert === false, "selfie uploaded to own folder, jpeg, small " + tag + ": " + JSON.stringify(up));
          assert(up.w > 0 && up.w <= 640 && up.h <= 640, "photo shrunk to ≤640px " + tag + ": " + up.w + "x" + up.h);
          const key1 = pl.device_key;
          await page.click("[data-pa-again]"); await page.waitForSelector('[data-pa-punch="out"]:not([disabled])');
          assert((await page.locator("[data-pa-card]").innerText()).includes("النهارده: حضور"), "today line " + tag);
          await page.click('[data-pa-punch="out"]'); await page.waitForSelector(".pa-cam [data-pa-shot]");
          await page.waitForFunction(() => { const v = document.querySelector(".pa-cam video"); return v && v.videoWidth > 0; });
          await page.click(".pa-cam [data-pa-shot]"); await page.waitForSelector("[data-pa-card] .pa-res");
          const pl2 = await page.evaluate(() => calls.filter((x) => x[1].p_action === "punch").pop()[1].p_payload);
          assert(pl2.kind === "out" && pl2.device_key === key1 && pl2.selfie_path && pl2.selfie_path !== pl.selfie_path, "same phone key, new photo on every punch " + tag);
          // «سجلي»: own attempts with the photos
          await page.click("[data-pa-again]"); await page.waitForSelector("[data-pa-mine]");
          await page.click("[data-pa-mine]"); await page.waitForSelector(".pa-archive [data-pa-arow]");
          assert(await page.locator(".pa-archive .pa-head [data-pa-close]").isVisible() && await page.locator(".pa-archive [data-pa-aq]").count() === 0, "سجلي: ✕, no employee search " + tag);
          await page.waitForFunction(() => [...document.querySelectorAll(".pa-archive img[data-pa-img]")].slice(0, 3).every((i) => i.src && i.complete));
          assert(await page.evaluate(() => calls.some((x) => x[1].p_action === "my_archive") && !calls.some((x) => x[1].p_action === "archive") && signs.every((s) => s[0] === "hr-phone-selfies" && s[2] === 120)), "my_archive + 120 s signed URLs " + tag);
          assert.equal(await page.locator(".pa-archive [data-pa-arow]").count(), 38, "own rows only " + tag);
          if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "mine-" + width + ".png") });
          await page.click(".pa-archive [data-pa-photo] >> nth=0"); await page.waitForSelector(".pa-photo img[data-pa-big]");
          await page.click(".pa-photo .pa-head [data-pa-close]"); await page.waitForSelector(".pa-photo", { state: "detached" });
          await page.click(".pa-archive .pa-head [data-pa-close]"); await page.waitForSelector(".pa-archive", { state: "detached" });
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
        // «مكاني دلوقتي» (main chat 7, 2026-12-07: the message was hidden behind the panel): the real SSMPDToast + styles.css —
        // the toast is above the .pa-overlay and is the element on top at its own spot; the result is also written inside the panel;
        // the button reads «بيحدد مكانك…» while it waits and comes back after.
        await page.addScriptTag({ url: "/assets/js/toast.js" });
        await page.evaluate(() => { const real = window.SSMPDToast.show; window.SSMPDToast = { show: (t, k) => { toasts.push(t); real(t, k); } }; });
        const onTop = () => page.evaluate(() => { const t = document.querySelector(".toast"), o = document.querySelector(".pa-overlay"); if (!t || !o) return "missing";
          const pe = getComputedStyle(t).pointerEvents; t.style.pointerEvents = "auto"; // the toast lets taps through; hit-test it as visible paint
          const r = t.getBoundingClientRect(), hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); t.style.pointerEvents = "";
          return { pe, z: +getComputedStyle(t).zIndex, oz: +getComputedStyle(o).zIndex, top: hit === t || t.contains(hit), text: t.innerText }; });
        await ctx.setGeolocation({ ...CENTER, accuracy: 480 });
        await page.click('.pa-panel [data-pa-act="center"]'); await page.waitForSelector(".pa-panel [data-pa-msg].is-bad");
        assert((await page.locator(".pa-panel [data-pa-msg]").innerText()).includes("مش دقيق كفاية (480 متر)"), "error written inside the panel " + tag);
        let t1 = await onTop(); assert(t1.z > t1.oz && t1.top && t1.pe === "none" && t1.text.includes("مش دقيق كفاية"), "error toast above the panel " + tag + " " + JSON.stringify(t1));
        assert(await page.locator('.pa-panel [data-pa-act="center"]').isEnabled() && (await page.locator('.pa-panel [data-pa-act="center"]').innerText()).includes("مكاني دلوقتي"), "button back after the error " + tag);
        assert(!(await page.evaluate(() => calls.some((x) => x[1].p_action === "settings_set"))), "inaccurate → nothing sent " + tag);
        await ctx.setGeolocation({ ...CENTER, accuracy: 12 });
        await page.evaluate(() => { const rpc = SSMPDDb.client.rpc; window.releaseSet = null;
          SSMPDDb.client.rpc = (n, a) => a.p_action === "settings_set" ? new Promise((ok) => { window.releaseSet = () => ok(rpc(n, a)); }) : rpc(n, a); });
        await page.click('.pa-panel [data-pa-act="center"]'); await page.waitForFunction(() => !!window.releaseSet);
        const busyBtn = page.locator('.pa-panel [data-pa-act="center"]');
        assert((await busyBtn.innerText()).includes("بيحدد مكانك…") && await busyBtn.isDisabled(), "«بيحدد مكانك…» while waiting " + tag);
        assert((await page.locator(".pa-panel [data-pa-msg]").innerText()).includes("بيحدد مكانك"), "waiting line in the panel " + tag);
        await page.evaluate(() => window.releaseSet());
        await page.waitForSelector(".pa-panel [data-pa-msg].is-ok");
        assert((await page.locator(".pa-panel [data-pa-msg]").innerText()).includes("اتحدد مكان المركز"), "success written inside the panel " + tag);
        t1 = await onTop(); assert(t1.z > t1.oz && t1.top && t1.text.includes("اتحدد مكان المركز"), "success toast above the panel " + tag + " " + JSON.stringify(t1));
        await page.waitForSelector('.pa-panel [data-pa-act="center"]:not([disabled])');
        await page.click('.pa-panel [data-pa-act="net-remove"][data-id="N1"]'); await page.waitForFunction(() => calls.some((x) => x[1].p_action === "network_remove"));
        const sent = await page.evaluate(() => calls.filter((x) => x[1].p_action !== "admin" && x[1].p_action !== "status").map((x) => [x[1].p_action, x[1].p_payload]));
        assert.deepEqual(sent.map((x) => x[0]), ["set_person", "unbind", "network_add", "settings_set", "network_remove"], "HR actions " + tag);
        assert.deepEqual(sent[0][1], { person_id: "P2", enabled: true, reason: "الجهاز مش بيقرا بصمتها" }, "set_person payload " + tag);
        assert(Math.abs(sent[3][1].lat - 29.9792) < 1e-6, "center = my position " + tag);
        await page.click(".pa-panel .pa-head [data-pa-close]"); await page.waitForSelector(".pa-panel", { state: "detached" });
        // archive with the photos
        await page.click("[data-pa-archive]"); await page.waitForSelector(".pa-archive [data-pa-arow]");
        assert(await page.locator(".pa-archive .pa-head [data-pa-close]").isVisible(), "✕ on the archive " + tag);
        assert.equal(await page.locator(".pa-archive [data-pa-arow]").count(), 50, "first page " + tag);
        assert((await page.locator(".pa-archive [data-pa-acount]").innerText()).includes("50 من 57"), "count " + tag);
        await page.waitForFunction(() => [...document.querySelectorAll(".pa-archive img[data-pa-img]")].slice(0, 4).every((i) => i.src && i.complete));
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "archive-" + width + ".png") });
        await page.click(".pa-archive [data-pa-amore]"); await page.waitForFunction(() => document.querySelectorAll(".pa-archive [data-pa-arow]").length === 57);
        assert(await page.locator(".pa-archive [data-pa-amore]").isHidden(), "no more " + tag);
        assert(await page.locator(".pa-archive .pa-nophoto").count() > 0 && (await page.locator(".pa-archive").innerText()).includes("اترفضت"), "no-photo + refused rows " + tag);
        await page.waitForFunction(() => [...document.querySelectorAll(".pa-archive img[data-pa-img]")].slice(0, 4).every((i) => i.src && i.complete));
        await page.fill(".pa-archive [data-pa-aq]", "منار");
        await page.waitForFunction(() => calls.some((x) => x[1].p_action === "archive" && x[1].p_payload.q === "منار") && document.querySelectorAll(".pa-archive [data-pa-arow]").length === 19);
        await page.selectOption(".pa-archive [data-pa-ares]", "refused");
        await page.waitForFunction(() => calls.some((x) => x[1].p_action === "archive" && x[1].p_payload.result === "refused"));
        await page.waitForFunction(() => document.querySelectorAll(".pa-archive .calm-status.green").length === 0 && document.querySelectorAll(".pa-archive [data-pa-arow]").length > 0);
        await page.fill(".pa-archive [data-pa-aq]", ""); await page.selectOption(".pa-archive [data-pa-ares]", "all");
        await page.selectOption(".pa-archive [data-pa-aperson]", "P1");
        await page.waitForFunction(() => calls.some((x) => x[1].p_action === "archive" && x[1].p_payload.person_id === "P1"));
        await page.waitForFunction(() => document.querySelectorAll(".pa-archive [data-pa-arow]").length === 38);
        await page.click(".pa-archive [data-pa-photo] >> nth=0"); await page.waitForSelector(".pa-photo img[data-pa-big]");
        await page.waitForFunction(() => document.querySelector(".pa-photo img[data-pa-big]").complete);
        assert(await page.locator(".pa-photo .pa-head [data-pa-close]").isVisible(), "✕ on the photo " + tag);
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, "photo-" + width + ".png") });
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "no sideways scroll (photo) " + tag);
        await page.keyboard.press("Escape"); await page.waitForSelector(".pa-photo", { state: "detached" });
        assert(await page.locator(".pa-archive").isVisible(), "Esc closes only the photo " + tag);
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "no sideways scroll (archive) " + tag);
        assert(!/[٠-٩]/.test(await page.locator(".pa-archive").innerText()), "English digits (archive) " + tag);
        await page.click(".pa-archive .pa-head [data-pa-close]"); await page.waitForSelector(".pa-archive", { state: "detached" });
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
  console.log("PASS hr phone attendance DOM: selfie (fake front camera → ≤640px JPEG in own folder → selfie_path; camera refused → refused; ✕ sends nothing), «سجلي» + archive (search, result, person, more, photo ✕), nurse in/out (location + Wi-Fi ✓, same phone key), off-network / far refused, reception no card, HR panel (search, switch on with reason, unbind, network add/remove, center = my position with «بيحدد مكانك…» + message inside the panel + real toast above the overlay, ✕/Esc), 1280/390, English digits.");
})().catch((e) => { console.error(e); process.exit(1); });

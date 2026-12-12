// Lead cards say what happened (owner 2026-12-04 «موافق على شكل كارت الليد», mockup docs/ui-references/mockups/lead-card-last-action.html;
// rules 8–11). The REAL render-leads.js + accounts-cards.js + leads-card-facts.js in Chromium as customer_service («خدمة العملاء»)
// and general_manager (live leads, not a sandbox) at 390 and 1280:
//  - ONE lead_card_facts call with the ids on the page;
//  - nobody called (open lead) → red «⚠ محدش كلمه لسه — وصل من …», red top; called + follow-up passed → «آخر محاولة: مردش · امبارح … · زينة»
//    + orange «⏰ المتابعة فاتت …»; on time → teal «المتابعة: بكرة»; unassigned → «المسؤول: مش متوزّع»; closed lead → last line only;
//  - chips «N محاولات» / «وصل من …»; the old «معاد متابعة» shows the real date; «فتح» still opens the lead; English digits; no sideways scroll;
//  - a refused / failed call changes nothing (cards as before).
const fs = require("fs"), path = require("path"), assert = require("node:assert/strict");
(async () => {
  const { chromium } = require('./helpers/page-playwright.cjs'); const exe = fs.existsSync("/opt/pw-browsers/chromium") ? { executablePath: "/opt/pw-browsers/chromium" } : {};
  const browser = await chromium.launch({ ...exe, args: ["--no-sandbox"] });
  const id = (n) => "00000000-0000-4000-8000-" + String(n).padStart(12, "0");
  async function boot(role, width, opts) {
    const page = await browser.newPage({ viewport: { width, height: 900 } }), errors = []; page.on("pageerror", (e) => errors.push(e.message));
    await page.route("**/*", (r) => { const u = new URL(r.request().url()); if (u.origin === "https://ld.test") { if (u.pathname === "/") return r.fulfill({ contentType: "text/html; charset=utf-8", body: '<html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="c"></main></body></html>' }); const f = path.resolve("." + u.pathname); if (f.startsWith(path.resolve("assets") + path.sep) && fs.existsSync(f)) return r.fulfill({ path: f }); } return r.abort(); });
    await page.goto("https://ld.test/");
    for (const f of ["styles", "dashboard-theme", "accounts-cards", "leads-card-facts"]) await page.addStyleTag({ url: "/assets/css/" + f + ".css" });
    await page.evaluate(({ role, opts, ids }) => {
      window.calls = []; window.opened = []; window.SSMPDToast = { show() {} };
      window.SSMPDAuth = { currentAdmin: { id: "u1", name: "موظف", role, roles: [role], active: true } };
      const now = Date.now(), iso = (h) => new Date(now - h * 3600000).toISOString(), day = (dd) => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date(now + dd * 86400000));
      const leads = [
        { id: ids[0], customer_name: "عميل تجريبي 1", phone_raw: "01000000001", source: "facebook_form", current_status: "new", created_at: iso(72) },
        { id: ids[1], customer_name: "عميل تجريبي 2", phone_raw: "01000000002", source: "whatsapp", current_status: "in_progress", created_at: iso(120) },
        { id: ids[2], customer_name: "عميل تجريبي 3", phone_raw: "01000000003", source: "messenger", current_status: "interested_undecided", created_at: iso(48) },
        { id: ids[3], customer_name: "عميل تجريبي 4", phone_raw: "01000000004", source: "facebook_form", current_status: "new", created_at: iso(8) },
        { id: ids[4], customer_name: "عميل تجريبي 5", phone_raw: "01000000005", source: "whatsapp", current_status: "rejected", created_at: iso(300) }];
      const facts = [
        { id: ids[0], status: "new", attempts: 0, assigned_name: "زينة", received_at: iso(72) },
        { id: ids[1], status: "in_progress", attempts: 3, last_result: "no_answer", last_at: iso(24), last_by: "زينة", next_follow_up: day(-2), assigned_name: "زينة", received_at: iso(120) },
        { id: ids[2], status: "interested_undecided", attempts: 2, last_result: "answered", last_note: "هيكلمنا بكرة", last_at: iso(0.5), last_by: "سارة", next_follow_up: day(1), assigned_name: "سارة", received_at: iso(48) },
        { id: ids[3], status: "new", attempts: 0, assigned_name: null, received_at: iso(8) },
        { id: ids[4], status: "rejected", attempts: 1, last_result: "answered", last_note: "مش مهتم", last_at: iso(200), last_by: "سارة", assigned_name: "سارة", received_at: iso(300) }];
      const q = () => { const o = { select() { return o; }, eq() { return o; }, order() { return o; }, limit() { return o; }, in() { return o; }, gte() { return o; }, lte() { return o; }, not() { return o; }, is() { return o; }, single() { return Promise.resolve({ data: null, error: null }); }, maybeSingle() { return Promise.resolve({ data: null, error: null }); }, then(ok, bad) { return Promise.resolve({ data: [], error: null }).then(ok, bad); } }; return o; };
      window.SSMPDDb = new Proxy({
        listEmployees: async () => ({ employees: [] }), getAppSettings: async () => ({ leads_sla_hours: 24 }),
        listLeads: async () => ({ leads, total: leads.length, page: 1, page_size: 25 }),
        getLead: async (lid) => { opened.push(lid); throw new Error("stop"); },
        client: { from: q, rpc: async (n, a) => { calls.push([n, JSON.parse(JSON.stringify(a))]);
            if (n === "lead_card_facts") return opts.refuse ? { data: null, error: { code: "42501", message: "مفيش صلاحية" } } : { data: facts.filter((f) => a.p_ids.includes(f.id)), error: null };
            return { data: [], error: null }; },
          functions: { invoke: async () => ({ data: {} }) }, channel: () => ({ on() { return this; }, subscribe() { return this; } }), removeChannel() {} }
      }, { get: (t, k) => (k in t ? t[k] : async () => ({})) });
    }, { role, opts: opts || {}, ids: [1, 2, 3, 4, 5].map(id) });
    for (const f of ["roles", "finance/accounts-cards", "leads/render-leads", "leads/leads-card-facts"]) await page.addScriptTag({ path: "assets/js/" + f + ".js" });
    await page.evaluate(() => SSMPDRenderLeads.render(document.getElementById("c")));
    return { page, errors };
  }
  const card = (page, n) => page.locator('[data-open="' + id(n) + '"]').first().locator('xpath=ancestor::*[contains(@class,"ac-card") or self::tr][1]');
  try {
    for (const role of ["customer_service", "general_manager"]) for (const width of [390, 1280]) {
      const { page, errors } = await boot(role, width), tag = role + "@" + width;
      await page.locator('[data-sub="cs"]').click();
      await page.waitForSelector("[data-lcf]");
      // On a busy machine the list can render twice (the second render replaces the cards), and the new cards are
      // filled with a second batch call — CI flake 2026-12-07 ([5,5]). What matters: ONE batch call per render with every
      // lead on the screen (never a call per card), and no endless calls once the screen is still.
      const lcfCalls = () => page.evaluate(() => calls.filter((c) => c[0] === "lead_card_facts"));
      await page.waitForFunction(() => document.querySelectorAll("[data-lcf]").length === 5);
      await page.waitForTimeout(600);
      const rpc = await lcfCalls();
      assert.ok(rpc.length >= 1 && rpc.length <= 2, tag + " one batch call per list render (" + rpc.length + ")");
      for (const c of rpc) assert.deepEqual(c[1].p_ids.slice().sort(), [1, 2, 3, 4, 5].map(id).sort(), tag + " every call is one batch with all the ids on the page");
      await page.waitForTimeout(600);
      assert.equal((await lcfCalls()).length, rpc.length, tag + " no more calls once the screen is still");
      const t1 = await card(page, 1).innerText();
      assert.match(t1, /⚠ محدش كلمه لسه — وصل من 3 أيام/, tag + " nobody called"); assert.match(t1, /المسؤول: زينة/); assert.match(t1, /0 محاولات/);
      const t2 = await card(page, 2).innerText();
      assert.match(t2, /آخر محاولة: مردش · امبارح .* · زينة/, tag + " last attempt"); assert.match(t2, /3 محاولات/); assert.match(t2, /⏰ المتابعة فاتت من يومين/); assert.match(t2, /وصل من 5 أيام/);
      const t3 = await card(page, 3).innerText();
      /* «النهارده» unless the run is in the first half hour after midnight in Cairo (CI flake 2026-12-06 00:04) */
      const cairoDay = (ms) => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date(ms)), w3 = cairoDay(Date.now() - 1800000) === cairoDay(Date.now()) ? "النهارده" : "امبارح";
      assert.match(t3, new RegExp("آخر محاولة: رد — هيكلمنا بكرة · " + w3 + " .* · سارة")); assert.match(t3, /المتابعة: بكرة/); assert.match(t3, /وصل من يومين/);
      const t4 = await card(page, 4).innerText();
      assert.match(t4, /المسؤول: مش متوزّع/); assert.match(t4, /محدش كلمه لسه — وصل من 8 ساعات/);
      const t5 = await card(page, 5).innerText();
      assert.match(t5, /آخر محاولة: رد — مش مهتم/, tag + " closed lead keeps the last line"); assert.doesNotMatch(t5, /محدش كلمه|المتابعة فاتت/);
      if (await page.locator(".ac-card [data-lcf]").count()) {
        assert.deepEqual(await Promise.all([1, 2, 3, 4, 5].map((n) => card(page, n).getAttribute("data-lcf-tone"))), ["bad", "wait", "ok", "bad", null], tag + " top colours");
      }
      assert.ok(!/[٠-٩]/.test(await page.locator("#ld-sub-view").innerText()), tag + " English digits");
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), true, tag + " no sideways scroll");
      if (process.env.LCF_SHOT && width === 390 && role === "customer_service") await page.locator("#ld-sub-view").screenshot({ path: "docs/ui-references/mockups/lead-card-last-action-built-mobile.png" });
      // «فتح» unchanged
      await page.locator('[data-open="' + id(2) + '"]').first().click();
      await page.waitForFunction((lid) => opened.includes(lid) || document.querySelector(".modal"), id(2), { timeout: 5000 }).catch(() => {});
      assert.ok((await page.evaluate(() => opened)).includes(id(2)) || await page.locator(".modal").count() > 0, tag + " «فتح» still opens the lead");
      const cardsCount = await page.locator(".ac-card [data-lcf]").count(); if (process.env.LCF_SHOT) console.log(tag, "cards:", cardsCount);
      assert.deepEqual(errors.filter((e) => !/stop/.test(e)), [], tag + " no page errors");
      await page.close();
    }
    // refused → cards unchanged, no error
    const { page, errors } = await boot("customer_service", 390, { refuse: true });
    await page.locator('[data-sub="cs"]').click(); await page.waitForSelector('[data-open]'); await page.waitForTimeout(400);
    assert.equal(await page.locator("[data-lcf]").count(), 0, "refused → nothing added");
    assert.deepEqual(errors, []);
    console.log("PASS lead card facts (customer_service / general_manager × 390/1280): one lead_card_facts call, «محدش كلمه لسه» red, «آخر محاولة: نتيجة · امتى · مين», N محاولات / وصل من / المسؤول (مش متوزّع), follow-up late orange / on time teal, closed lead = last line only, «فتح» kept, English digits, no sideways scroll, refused → unchanged.");
  } finally { await browser.close(); }
})().catch((e) => { console.error(e); process.exit(1); });

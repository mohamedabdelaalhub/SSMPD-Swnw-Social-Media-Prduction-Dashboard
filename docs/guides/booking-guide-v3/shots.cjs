// «حجز موعد: كل الخيارات» v3 (owner 2026-12-12 via the main chat: «ظبط دليل الحجز بالتفاصيل الجديدة، واتأكد ان مفيش حاجة فيه قديمة») —
// real phone screenshots (docs/guides/README.md: every guide page has the dashboard's phone screen with numbered call-outs).
// The real reception screen (tests/helpers/booking-wizard-harness.cjs): every reception script + stylesheet of index.html, real server
// functions on PGlite, LIVE workspace, signed in as RECEPTION. Test data only («مريض تجربة»), no live database.
// Screens whose server functions this harness does not load (بيع مستلزمات, مخزن الصرف, تعديل الزيارة, طلب تسليم الوردية, قراية العداد,
// بلّغ الحسابات) get the same answers their own tests use (tests/reception-new-booking-dom.cjs, reception-store-stock-dom.cjs,
// visit-edit-dom.cjs, reception-shift-guard-dom.cjs, no-meter-fix-actions-dom.cjs) — the pictures only need the screens; every server
// function behind them is tested on PGlite by its own *-sql.cjs test.
// 390 × 844 at scale 2. Numbered call-outs: docs/guides/_lib/guide-kit.cjs mark(). Writes <name>.png into .guide-out/booking-src/shots/.
// Run from the repo root: node docs/guides/booking-guide-v3/shots.cjs   (ONLY=name1,name2 to redo a few; PW_CHROMIUM=path for the browser)
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { openBooking } = require(path.join(ROOT, 'tests/helpers/booking-wizard-harness.cjs'));
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = path.join(ROOT, '.guide-out', 'booking-src', 'shots'); fs.mkdirSync(OUT, { recursive: true });
const ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const MIG = f => fs.readFileSync(path.join(ROOT, 'supabase/migrations', f), 'utf8');
const M = '.rx-modal';

async function main() {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    let svcId, svc2, prov, P, pats;
    const h = await openBooking(browser, { width: 390, height: 844, dpr: 2, keepChooser: true, capacity: { booked: 6, capacity: 12 },
      capabilities: ['view', 'book', 'execute', 'collect', 'manage'], onDialog: d => d.accept(),
      seed: async ({ db, cmd, snap, at }) => {
        pats = snap.patients; prov = snap.providers[0].id; svcId = snap.services.find(x => x.code === 'CONSULT').id; svc2 = (snap.services.find(x => x.code !== 'CONSULT') || snap.services[0]).id;
        // a 3-visit package of «كشف تجربة» sold to مريض تجربة 2 (green «المريض ده عنده باكج»); it is cheaper per visit, so مريض تجربة 1 sees «في باكج أرخص»
        const t = (await cmd('template', { code: 'G-PT3', name: 'باقة 3 جلسات تجريبي', price: 900, visits: 3, validity_days: 90, terms: 'تجربة', lines: [1, 2, 3].map(visit_no => ({ visit_no, service_id: svcId, quantity: 1 })) })).id;
        P = (await cmd('package_sell', { patient_id: pats[1].id, template_id: t })).id;
        await cmd('book', { patient_id: pats[0].id, provider_id: prov, service_id: svc2, starts_at: at('13:00'), source: 'phone' });
        await cmd('availability', { provider_id: prov, starts_at: new Date(Date.parse(at('10:00')) + 864e5).toISOString(), ends_at: new Date(Date.parse(at('20:00')) + 864e5).toISOString() });
        await db.exec('reset role');
        await db.exec(`do $x$ declare def text := pg_get_functiondef('clinic_reception.workspace_command(uuid,text,jsonb,uuid)'::regprocedure); p text; begin
          p := replace(def, 'e:=t+make_interval(mins=>s.minutes);', 'e:=t+make_interval(mins=>clinic_reception.booking_minutes(p_workspace,p_payload));'); if p <> def then execute p; end if; end $x$;`);
        await db.exec(MIG('20261207720000_package_session_count.sql'));
        // «تنبيه الخدمة المكررة» (20261128180000) — the journey stand-in of tests/duplicate-service-dom.cjs, then the real migration
        if (!(await db.query("select to_regprocedure('public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid)') p")).rows[0].p) {
          await db.exec(`create table if not exists clinic_reception.journey_events(id uuid primary key default gen_random_uuid(),workspace_id uuid,idempotency_key text,metadata jsonb);
   create function public.clinic_reception_journey_request_service(p_workspace uuid,p_appointment uuid,p_service uuid,p_token uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
   declare v clinic_reception.visits%rowtype;s clinic_reception.services%rowtype;o uuid;e uuid;begin
    select id into e from clinic_reception.journey_events where workspace_id=p_workspace and idempotency_key='service-request:'||p_token::text;
    if e is not null then return jsonb_build_object('event_id',e,'duplicate',true);end if;
    select * into v from clinic_reception.visits where appointment_id=p_appointment and status='open';select * into s from clinic_reception.services where id=p_service;
    insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,quantity,price,snapshot,created_by) values(p_workspace,v.id,s.id,(select provider_id from clinic_reception.appointments where id=p_appointment),1,s.price,to_jsonb(s),public.my_admin_id()) returning id into o;
    insert into clinic_reception.journey_events(workspace_id,idempotency_key,metadata) values(p_workspace,'service-request:'||p_token::text,jsonb_build_object('order_id',o)) returning id into e;
    return jsonb_build_object('order_id',o,'event_id',e);end $f$;
   revoke all on function public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid) from public,anon;grant execute on function public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid) to authenticated;`);
        }
        await db.exec(MIG('20261128180000_duplicate_service_warn.sql'));
        // «تحصيل عند الوصول» (the same two migrations as tests/collect-at-arrival-live-ui.cjs)
        for (const f of ['20261204090000_pay_before_after_service.sql', '20261205100000_collect_at_arrival.sql'])
          try { await db.exec(MIG(f)); } catch (e) { console.log('note: ' + f + ': ' + e.message.split('\n')[0]); }
      } });
    const { page } = h;
    page.on('dialog', d => d.accept().catch(() => {}));
    // answers for the server functions this harness does not load (same shapes as their own tests); everything else goes to PGlite
    await page.evaluate(() => { const c = window.SSMPDDb.client, real = c.rpc.bind(c); window.__mock = {};
      c.rpc = (n, a) => window.__mock[n] ? Promise.resolve(window.__mock[n](a || {})) : real(n, a); });
    const mock = (name, fnSrc) => page.evaluate(([n, s]) => { window.__mock[n] = new Function('a', s); }, [name, fnSrc]);

    const next = () => page.locator(`${M} [data-bw-next]`).click();
    const top = () => page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop = 0).catch(() => {});
    const scrollTo = sel => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
    async function shot(name, marks, fn) {
      if (ONLY && !ONLY.includes(name)) { if (fn) { try { await fn(true); } catch (e) { console.log('skip-fail', name, e.message.split('\n')[0]); } } return; }
      try {
        if (fn) await fn(false); await page.waitForTimeout(300); await mark(page, marks || []);
        const miss = await page.evaluate(ms => ms.filter(m => !Array.from(document.querySelectorAll(m.sel)).some(e => e.getClientRects().length)).map(m => m.n + ' ' + m.sel), marks || []);
        if (miss.length) throw new Error('no element for ' + miss.join(' | '));
        await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name);
      } catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {});
        if (process.env.DBG) await page.screenshot({ path: path.join(OUT, 'dbg-' + name + '.png') }).catch(() => {}); }
    }
    async function closeModals() { for (let i = 0; i < 5; i++) { const x = page.locator(`[data-dup-no], ${M} .modal-close, .rx-sp-backdrop [data-sp-close], [data-er-close], .dp-x, [data-nb-close], [data-ve] [data-ve-close]`).first(); if (await x.count() && await x.isVisible()) { await x.click().catch(() => {}); await page.waitForTimeout(250); } else break; }
      await page.evaluate(() => document.querySelectorAll('[data-nb-sale],[data-nb-chooser],[data-ve]').forEach(x => x.remove())); }
    async function pickPatient(q) { const pq = page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`); await pq.click(); await pq.fill(q); await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click(); }
    async function pickTime(k) { const vis = page.locator(`${M} [data-bw-slot]:visible:not([data-bw-slot="__custom__"])`);
      if (await vis.count() > k) { await vis.nth(k).click(); return; }
      await page.locator(`${M} select[name=starts_at]`).evaluate((sel, k) => { const o = [...sel.options].filter(x => x.value && Date.parse(x.value) > Date.now()); if (o[k]) { sel.value = o[k].value; sel.dispatchEvent(new Event('change', { bubbles: true })); } }, k); }
    const section = async s => { const back = page.locator('[data-rx-action=back]'); if (await back.count() && await back.isVisible()) { await back.click(); await page.waitForTimeout(300); } await page.locator(`[data-rx-section="${s}"]`).click(); await page.waitForTimeout(600); };
    const chooser = async () => { await section('appointments'); await page.locator('[data-rx-action="book"]').first().click(); await page.waitForSelector('[data-nb-chooser]'); };
    const openBook = async () => { await chooser(); await page.locator('[data-nb-chooser] [data-nb-pick="book"]').click(); await page.waitForSelector(`${M} [data-bw]`); };
    const pickSvc = async q => { const sq = page.locator(`${M} #rx-svc-q`); await sq.click(); await sq.fill(q); await page.locator(`${M} #rx-svc-list [role=option]`).first().click(); await page.waitForTimeout(500); };

    // ── «حجز جديد» + the day strip ─────────────────────────────────────────────
    await shot('chooser', [{ sel: '[data-nb-chooser] [data-nb-pick="book"]', n: 1 }, { sel: '[data-nb-chooser] [data-nb-pick="sale"]', n: 2 }], async () => { await chooser(); });
    await closeModals();
    await shot('strip', [{ sel: '[data-tl-strip]', n: 1 }, { sel: '[data-rx-action="book"]', n: 2 }], async () => { await section('appointments'); await scrollTo('[data-tl-strip]'); await page.evaluate(() => scrollBy(0, -120)); });

    // ── the 4 steps ───────────────────────────────────────────────────────────
    await openBook();
    await shot('s1-patient', [{ sel: `${M} label:has(select[name=patient_id]) input[role=combobox]`, n: 1 }, { sel: `${M} [data-archive-today-open]`, n: 2 }, { sel: `${M} [data-bw-next]`, n: 3 }],
      async () => { await top(); await scrollTo(`${M} [data-archive-today-open]`); });
    await pickPatient('تجربة 1');
    await shot('s1-source', [{ sel: `${M} [data-rx-src-pick="phone"]`, n: 1 }, { sel: `${M} [data-rx-src-pick="vezeeta"]`, n: 2 }],
      async () => { await page.locator(`${M} [data-rx-src-pick="phone"]`).click(); await scrollTo(`${M} [data-rx-src]`); });
    await shot('s1-referral', [{ sel: `${M} [data-rx-src-pick="doctor_referral"]`, n: 1 }, { sel: `${M} [data-rrf]`, n: 2 }],
      async () => { await page.locator(`${M} [data-rx-src-pick="doctor_referral"]`).click(); await page.waitForTimeout(300); await scrollTo(`${M} [data-rx-src-pick="doctor_referral"]`); });
    await page.locator(`${M} [data-rx-src-pick="phone"]`).click();
    await next(); await page.waitForTimeout(400);
    await shot('s2-visit', [{ sel: `${M} [data-bw-place]`, n: 1 }, { sel: `${M} [data-rpk]`, n: 2 }, { sel: `${M} [data-bw-next]`, n: 3 }],
      async () => { await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click(); await top(); });
    await shot('s2-home', [{ sel: `${M} [data-bw-home="1"]`, n: 1 }, { sel: `${M} [data-rxe-home]`, n: 2 }],
      async () => { await page.locator(`${M} [data-bw-home="1"]`).click(); await page.waitForTimeout(300); await scrollTo(`${M} [data-bw-home="1"]`); });
    await page.locator(`${M} [data-bw-home="0"]`).click();
    await shot('s2-discount', [{ sel: `${M} [data-bw-disc]`, n: 1 }],
      async () => { await page.locator(`${M} [data-bw-disc-v]`).nth(1).click(); await page.waitForTimeout(300); await page.locator(`${M} [data-bw-disc]`).evaluate(e => e.scrollIntoView({ block: 'start' })); await page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop -= 60); });
    await page.locator(`${M} [data-bw-disc-v]`).first().click();
    await shot('s2-union', [{ sel: `${M} label.rpk-opt:has(input[value="union"])`, n: 1 }],
      async () => { await page.locator(`${M} label.rpk-opt:has(input[value="union"])`).click(); await page.waitForTimeout(400); await page.locator(`${M} [data-rpk]`).evaluate(e => e.scrollIntoView({ block: 'start' })); });
    await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();
    await next();
    await shot('s3-service', [{ sel: `${M} #rx-svc-q`, n: 1 }, { sel: `${M} #rp-q, ${M} #rbp-q, ${M} [data-rbp-step]`, n: 2 }],
      async () => { await pickSvc('كشف'); await top(); await scrollTo(`${M} #rx-svc-q`); });
    // مريض تجربة 1 has no package, and «باقة 3 جلسات تجريبي» is cheaper per visit → the orange box
    await shot('pkg-hint', [{ sel: `${M} [data-rph]`, n: 1 }, { sel: `${M} [data-rph-sell]`, n: 2 }, { sel: `${M} [data-rph-skip]`, n: 3 }],
      async () => { await page.waitForSelector(`${M} [data-rph]:not([hidden])`, { timeout: 8000 }); await scrollTo(`${M} [data-rph]`); });
    await page.locator(`${M} [data-rph-skip]`).click().catch(() => {});
    await shot('s3-time', [{ sel: `${M} [data-bw-days]`, n: 1 }, { sel: `${M} [data-mt]`, n: 2 }],
      async () => { const dc = page.locator(`${M} [data-bw-doc]`); if (await dc.count() && (await dc.first().getAttribute('aria-checked')) !== 'true') await dc.first().click(); await page.waitForTimeout(800);
        await pickTime(4); await page.locator(`${M} [data-bw-days]`).first().evaluate(e => e.scrollIntoView({ block: 'start' })); await page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop -= 60); });
    await shot('s3-device', [{ sel: `${M} label:has(select[name=device_id])`, n: 1 }, { sel: `${M} [name=walk_in]`, n: 2 }],
      async () => { await page.locator(`${M} select[name=device_id]`).evaluate(e => { const l = e.closest('label'); if (l) { l.hidden = false; l.style.display = ''; } }); await scrollTo(`${M} select[name=device_id]`); });
    await next();
    await shot('s4-review', [{ sel: `${M} [data-bw-pane="4"]`, n: 1, pad: -2 }, { sel: `${M} [data-bw-edit]`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }], async () => { await top(); });
    await page.locator(`${M} button[type=submit]`).click(); await page.waitForSelector(M, { state: 'detached', timeout: 8000 }).catch(() => {});
    await closeModals();

    // ── package: مريض تجربة 2's own package, sessions, «الرصيد مش كفاية» ──────
    await openBook();
    await shot('package', [{ sel: `${M} [data-bw-pkg]`, n: 1 }, { sel: `${M} select[name=package_id]`, n: 2 }, { sel: `${M} input[name=package_visit_no]`, n: 3 }, { sel: `${M} input[name=package_sessions]`, n: 4 }], async () => {
      await pickPatient('تجربة 2'); await page.locator(`${M} [data-rx-src-pick="phone"]`).click(); await next();
      await page.locator(`${M} [data-bw-pkg]`).click(); await page.selectOption(`${M} select[name=package_id]`, P); await page.fill(`${M} input[name=package_visit_no]`, '1');
      await page.fill(`${M} input[name=package_sessions]`, '4'); await page.locator(`${M} input[name=package_sessions]`).dispatchEvent('input');
      await page.locator(`${M} select[name=package_id]`).evaluate(e => e.scrollIntoView({ block: 'start' })); await page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop -= 90); });
    await closeModals();

    // ── quick booking + later / drafts ────────────────────────────────────────
    await openBook();
    await shot('quick', [{ sel: `${M} [data-bw-quick]`, n: 1 }, { sel: `${M} label:has(select[name=patient_id])`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }],
      async () => { await page.locator(`${M} [data-bw-quick]`).click(); await page.waitForTimeout(300); await top(); });
    await closeModals();
    await openBook();
    await shot('later', [{ sel: `${M} [data-bw-later]`, n: 1 }], async () => { await pickPatient('تجربة 2'); });
    await page.locator(`${M} [data-bw-later]`).click(); await page.waitForSelector(M, { state: 'detached' }).catch(() => {});
    await shot('drafts', [{ sel: '[data-bw-drafts] [data-bw-draft-go]', n: 1 }, { sel: '[data-bw-drafts] [data-bw-draft-x]', n: 2 }],
      async () => { const t = page.locator('.bw-toast [data-bw-toast-x]'); if (await t.count()) await t.click(); await page.waitForSelector('[data-bw-drafts] [data-bw-draft]'); await scrollTo('[data-bw-drafts]'); });

    // ── the booking card: details, reschedule, cancel, arrive ─────────────────
    const C = '[data-tl-card]:not([hidden])';
    const openCard = async () => { await closeModals(); await page.keyboard.press('Escape').catch(() => {}); await section('appointments');
      const n = page.locator('[data-tl-open][data-tl-status=booked]').first(); if ((await n.getAttribute('aria-expanded')) !== 'true') await n.click();
      await page.waitForSelector(C, { timeout: 8000 }); return page.locator(C); };
    let card = await openCard();
    await shot('card', [{ sel: `${C} [data-rx-action=arrive]`, n: 1 }, { sel: `${C} [data-rx-action=confirm]`, n: 2 }, { sel: `${C} [data-rx-action="booking-details"]`, n: 3 }, { sel: `${C} .rx-tl-rest > summary`, n: 4 }],
      async () => { await card.evaluate(e => e.scrollIntoView({ block: 'center' })); });
    await shot('details', [{ sel: `${M} [data-bd-sec]`, n: 1 }, { sel: `${M} [data-bd-edit]`, n: 2 }],
      async () => { await card.locator('[data-rx-action="booking-details"]').click(); await page.waitForSelector(`${M} [data-bd-sec]`); await page.waitForTimeout(400); });
    await closeModals();
    card = await openCard();
    await shot('reschedule', [{ sel: `${M} button[type=submit]`, n: 1 }],
      async () => { await card.locator('[data-rx-action=reschedule]').click(); await page.waitForSelector(M); await page.waitForTimeout(600); const g3 = page.locator(`${M} [data-bw-go="3"]`); if (await g3.count()) await g3.click().catch(() => {}); await page.waitForTimeout(400); await top(); });
    await closeModals();
    card = await openCard();
    await shot('cancel', [{ sel: `${M} textarea, ${M} input[name=reason], ${M} select[name=reason]`, n: 1 }, { sel: `${M} button[type=submit]`, n: 2 }],
      async () => { await card.locator('[data-rx-action=cancel]').evaluate(b => b.click()); await page.waitForSelector(M); await page.waitForTimeout(400); });
    await closeModals();
    card = await openCard();
    await shot('arrive', [{ sel: `${M} select[name=encounter_type]`, n: 1 }, { sel: `${M} [data-rbp-step], ${M} input[name=sessions], ${M} input[name=quantity]`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }],
      async () => { await card.locator('[data-rx-action=arrive]').click(); await page.waitForSelector(`${M} select[name=encounter_type]`); await page.locator(`${M} select[name=encounter_type]`).selectOption('checkup'); });
    await page.locator(`${M} button[type=submit]`).click(); await page.waitForTimeout(1500);
    await shot('arrival-collect', [{ sel: `${M} [data-ac="collect"]`, n: 1 }, { sel: `${M} [data-ac="later"]`, n: 2 }],
      async () => { await page.waitForSelector(`${M} [data-ac="collect"]`, { timeout: 6000 }); });
    await closeModals();

    // ── the visit: execute + «مخزن الصرف», prepay, cancel a service, duplicate ─
    const openVisit = async () => { await closeModals(); await section('visits'); await page.locator('[data-rx-action=visit-detail]').first().click(); await page.waitForSelector('.rv-modal'); };
    await openVisit();
    await shot('visit', [{ sel: '.rv-modal [data-rx-action=prepay]', n: 1 }, { sel: '.rv-modal summary[aria-label="أدوات الخدمة"]', n: 2 }, { sel: '.rv-modal [data-rx-action=order_add]', n: 3 }], async () => {});
    // «مخزن الصرف»: the store answers of tests/reception-store-stock-dom.cjs, for whatever supply the execute window lists
    await mock('clinic_reception_store_stock', "var L=['L1','L2'];return {data:(a.p_items||[]).map(function(i,k){return {item_id:i,location_id:'__first__',quantity:k?2:90};}),error:null};");
    await shot('store-stock', [{ sel: `${M} select[name="location_id"]`, n: 1 }, { sel: `${M} [data-stk-box]`, n: 2 }], async () => {
      const ex = page.locator('.rv-modal [data-rx-action=order_execute], .rv-modal [data-rx-action=execute]').first(); await ex.click(); await page.waitForSelector(`${M} select[name="location_id"]`);
      const first = await page.locator(`${M} select[name="location_id"] option[value]:not([value=""])`).first().getAttribute('value');
      await page.evaluate(f => { const m = window.__mock.clinic_reception_store_stock; window.__mock.clinic_reception_store_stock = a => { const r = m(a); r.data.forEach(x => x.location_id = f); return r; }; }, first);
      await page.selectOption(`${M} select[name="location_id"]`, first); await page.waitForSelector(`${M} [data-stk-box]:not([hidden])`, { timeout: 6000 }); await scrollTo(`${M} select[name="location_id"]`); });
    await closeModals();
    await openVisit();
    await shot('prepay', [{ sel: `${M} [name=amount]`, n: 1 }, { sel: `${M} [name=method], ${M} [data-rx-method]`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }],
      async () => { await page.locator('.rv-modal [data-rx-action=prepay]').click(); await page.waitForTimeout(900);
        await page.evaluate(() => document.querySelectorAll('[data-collect-review]').forEach(x => x.hidden = true)); });
    await closeModals();
    await openVisit();
    await shot('service-cancel', [{ sel: `${M} textarea, ${M} [name=reason]`, n: 1 }, { sel: `${M} button[type=submit]`, n: 2 }],
      async () => { await page.locator('.rv-modal summary[aria-label="أدوات الخدمة"]').first().click(); await page.locator('.rv-modal [data-rx-action=order_cancel]').first().click(); await page.waitForTimeout(600); });
    await closeModals();
    await openVisit();
    await shot('duplicate', [{ sel: '[data-dup-msg]', n: 1 }, { sel: '[data-dup-yes]', n: 2 }, { sel: '[data-dup-no]', n: 3 }], async () => {
      await page.locator('.rv-modal [data-rx-action=order_add]').click(); await page.waitForSelector(`${M} select[name=service_id], ${M} #rx-svc-q`);
      await page.locator(`${M} select[name=service_id]`).evaluate((sel, v) => { sel.value = v; sel.dispatchEvent(new Event('change', { bubbles: true })); }, svc2);
      await page.waitForSelector('[data-dup-yes]', { timeout: 8000 }); });
    await closeModals();

    // ── «في غلطة في الزيارة دي — بلّغ الحسابات» ───────────────────────────────
    await mock('clinic_finance_corrections', "return {data:{rows:[]},error:null};");
    await shot('error-report', [{ sel: '[data-er-kind="price"]', n: 1 }, { sel: '[data-er-desc]', n: 2 }, { sel: '[data-er-send]', n: 3 }], async () => {
      await closeModals();
      const id = await page.evaluate(() => { const c = document.querySelector('[data-tl-card]'); return c && c.getAttribute('data-tl-card'); });
      await page.evaluate(i => window.SSMPDErrorReport.open(i, 'مريض تجربة 1 · طبيب تجربة · كشف تجربة'), id);
      await page.locator('[data-er-kind="price"]').click(); await page.fill('[data-er-desc]', 'الحالة نقابة وخصم النقابة ماتحسبش — اتحصّل السعر كامل'); });
    await page.locator('[data-er-close]').click().catch(() => {});

    // ── «تعديل الزيارة» (today-visit-edit.js, the data of tests/visit-edit-dom.cjs, test names only) ──
    await mock('clinic_reception_visit_edit_request', "return {data:{id:'rq',replayed:false},error:null};");
    await shot('visit-edit', [{ sel: '[data-ve] [data-ve-doc="o2"]', n: 1 }, { sel: '[data-ve] [data-ve-reason]', n: 2 }, { sel: '[data-ve] [data-ve-save]', n: 3 }], async () => {
      await closeModals();
      await page.evaluate(() => { const data = { services: [{ id: 's1', code: 'K1', name: 'كشف أسنان', department: 'الاسنان' }, { id: 's5', code: 'X5', name: 'أشعة أسنان', department: 'الاشعة' }],
        providers: [{ id: 'pr', name: 'د. أشعة تجربة', department: 'الاشعة' }, { id: 'pd1', name: 'د. أسنان تجربة 1', department: 'الاسنان' }, { id: 'pd2', name: 'د. أسنان تجربة 2', department: 'الاسنان' }],
        provider_service_scopes: { pd1: ['X5'], pd2: ['X5'] }, provider_departments: {}, basic_service_ids: [],
        orders: [{ id: 'o1', visit_id: 'v1', service_id: 's1', provider_id: 'pd1', status: 'completed', snapshot: { name: 'كشف أسنان' } }, { id: 'o2', visit_id: 'v1', service_id: 's5', provider_id: 'pr', status: 'completed', snapshot: { name: 'أشعة أسنان' } }] };
        window.SSMPDVisitEdit.open({ workspace: 'ws', data }, { id: 'ap1', visit_id: 'v1', patient_name: 'مريض تجربة 1' }, {}); });
      await page.selectOption('[data-ve] [data-ve-doc="o2"]', 'pd2'); await page.fill('[data-ve] [data-ve-reason]', 'الأشعة عملها د. أسنان تجربة 2 مش دكتور الأشعة'); });
    await closeModals();

    // ── «بيع مستلزمات» (the answers of tests/reception-new-booking-dom.cjs) ────
    await mock('clinic_reception_supply_sale', `var p=a.p_payload||{},act=a.p_action;
      var LOCS=[{id:'L1',name:'فرعي مستلزمات تمريض'},{id:'L2',name:'رئيسي أدوية'}];
      var ITEMS=[{id:'g',name:'جوانتي لاتكس (زوج)',unit:'زوج',sale_price:10,stock:{L1:340}},{id:'s',name:'شاش معقم',unit:'قطعة',sale_price:5,stock:{L1:120,L2:4}},{id:'k',name:'كريم مهدئ',unit:'أنبوبة',sale_price:85,stock:{L2:2}}];
      var P1={id:'rp1',file_no:'10234',name:'مريض تجربة 3',phone:'01000000004'};
      if(act==='context')return {data:{patient:null,locations:LOCS,items:ITEMS,stores_admin:false},error:null};
      if(act==='patients')return {data:[P1],error:null};
      if(act==='list')return {data:[],error:null};
      return {data:null,error:{message:'تجربة'}};`);
    const S = '[data-nb-sale]';
    await shot('sale', [{ sel: `${S} [data-nb-buyer]`, n: 1 }, { sel: `${S} [data-nb-iq]`, n: 2 }], async () => {
      await chooser(); await page.locator('[data-nb-chooser] [data-nb-pick="sale"]').click(); await page.waitForSelector(`${S} [data-nb-q]`);
      await page.fill(`${S} [data-nb-q]`, 'تجربة'); await page.waitForSelector(`${S} [data-nb-who="rp1"]`); await page.locator(`${S} [data-nb-who="rp1"]`).click();
      for (const [q, it, loc] of [['جوانتي', 'g', 'L1'], ['كريم', 'k', 'L2']]) { await page.fill(`${S} [data-nb-iq]`, q); await page.locator(`${S} [data-nb-add="${it}"][data-nb-loc="${loc}"]`).click(); await page.waitForTimeout(150); }
      await page.locator(`${S} [data-nb-line="0"] [data-nb-inc]`).click(); await page.fill(`${S} [data-nb-iq]`, 'شاش'); await page.waitForTimeout(250);
      await page.locator(`${S} [data-nb-buyer]`).evaluate(e => e.scrollIntoView({ block: 'start' })); });
    await shot('sale-pay', [{ sel: `${S} [data-nb-method]`, n: 1 }, { sel: `${S} [data-nb-ok]`, n: 2 }, { sel: `${S} [data-nb-sell]`, n: 3 }], async () => {
      await page.fill(`${S} [data-nb-iq]`, ''); await page.locator(`${S} [data-nb-method="cash"]`).click().catch(() => {});
      await page.locator(`${S} [data-nb-ok]`).check().catch(() => page.locator(`${S} [data-nb-ok]`).click()); await scrollTo(`${S} [data-nb-sell]`); });
    await closeModals();

    // ── «مطلوب منك تسلّم ورديتك» (reception-shift-guard.js, the answer shape of tests/reception-shift-guard-dom.cjs) ──
    await shot('shift-ask', [{ sel: '[data-rsg-ask-card] [data-rsg-ask-go]', n: 1 }], async () => {
      await section('appointments');
      await page.evaluate(() => { const c = window.SSMPDDb.client; c.__rsgRpc = () => Promise.resolve({ data: { locked: false, why: 'open',
        ask: { id: 'k1', by: 'مدير مالي تجربة', register: 'خزنة الاستقبال 1', asked_at: new Date(Date.now() - 20 * 60e3).toISOString(), seen_at: new Date().toISOString(), expected: 3250 } }, error: null });
        return window.SSMPDShiftGuard.refresh(); });
      await page.waitForSelector('[data-rsg-ask-card]'); await scrollTo('[data-rsg-ask-card]'); });
    await page.evaluate(() => { const c = window.SSMPDDb.client; c.__rsgRpc = () => Promise.resolve({ data: { locked: false }, error: null }); return window.SSMPDShiftGuard.refresh(); }).catch(() => {});

    // ── «مطلوب منك تكمّل قراية العداد» (reception-no-meter.js, an «asked» row as in tests/no-meter-fix-actions-dom.cjs) ──
    await mock('clinic_reception_no_meter_sessions', `var at=new Date(Date.now()-26*3600e3).toISOString();
      return {data:{allowed:false,asked:[{order_id:'o9',visit_id:'v9',device_id:'d1',device:'جهاز ليزر تجربة',service:'ليزر بيكيني',pulses:300,at:at,by:'نهى (استقبال)',by_id:'me',file_no:'9001',
        ask:{to:'نهى (استقبال)',at:new Date(Date.now()-2*3600e3).toISOString()}}]},error:null};`);
    await shot('no-meter', [{ sel: '[data-no-meter-card] [data-nm-fix]', n: 1 }], async () => {
      await section('appointments');
      await page.evaluate(() => { const host = document.querySelector('.rx-shell') || document.querySelector('#root'), ctx = window.SSMPDReception.ctx(); return window.SSMPDNoMeter.card(host, { workspace: ctx.workspace }); });
      await page.waitForSelector('[data-no-meter-card]'); await scrollTo('[data-no-meter-card]'); });
    await page.close(); await h.db.close();

    // ── «فلوس رجعت لمريض خلاص — سجّلها» — the real reception-refund-settlement.js on tests/refund-settlement-fixture.html (server answers
    //    mocked as after mig 20261207850000, same as tests/refund-settlement-ui.cjs), reception, 390 ──
    if (!ONLY || ONLY.includes('refund') || ONLY.includes('refund-2')) {
      const p2 = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 });
      try {
        await p2.goto('file://' + path.join(ROOT, 'tests/refund-settlement-fixture.html') + '?role=reception&view=form'); await p2.evaluate(() => document.querySelectorAll('p.dp-muted').forEach(x => { if (/محاكاة/.test(x.textContent)) x.remove(); }));
        await p2.locator('[data-rs-q]').fill('303'); await p2.waitForFunction(() => document.querySelectorAll('[data-rs-case]').length === 1);
        await p2.locator('[data-rs-case="i303"]').click(); await p2.waitForSelector('[data-rs-picked]');
        await p2.locator('[data-rs-paid-by]').selectOption('a-sho'); await p2.locator('[data-rs-channel][value="pocket"]').check();
        await p2.locator('[data-rs-date]').fill('2026-12-07'); await p2.locator('[data-rs-time]').fill('20:15');
        await p2.locator('[data-rs-reason="service"]').click(); await p2.locator('[data-rs-reason-text]').fill('المريض اشتكى إن الكشف كان سريع ومفيش شرح');
        await p2.locator('[data-rs-policy][value="doctor"]').check(); await p2.waitForTimeout(400);
        await p2.locator('[data-rs-picked]').evaluate(e => e.scrollIntoView({ block: 'start' }));
        await mark(p2, [{ sel: '[data-rs-picked]', n: 1 }, { sel: '[data-rs-paid-by]', n: 2 }, { sel: '[data-rs-channel][value="pocket"]', n: 3 }, { sel: '[data-rs-reason="service"]', n: 4 }]);
        await p2.screenshot({ path: path.join(OUT, 'refund.png') }); await clear(p2);
        await p2.locator('[data-rs-policy][value="doctor"]').evaluate(e => e.scrollIntoView({ block: 'center' }));
        await mark(p2, [{ sel: '[data-rs-policy][value="doctor"]', n: 5 }, { sel: '[data-rs-send]', n: 6 }]);
        await p2.screenshot({ path: path.join(OUT, 'refund-2.png') }); console.log('ok refund');
      } catch (e) { failed.push('refund: ' + e.message.split('\n')[0]); console.log('FAIL refund', e.message.split('\n')[0]); }
      await p2.close();
    }
  } finally { await browser.close(); }
  if (failed.length) { console.log('FAILED:\n' + failed.join('\n')); process.exitCode = 1; }
}
module.exports = main;
if (require.main === module) main().catch(e => { console.error(e); process.exit(1); });

// «حجز موعد: كل الخيارات» — real screenshots (owner 2026-12-08 via main chat 7). The real reception screen (tests/helpers/booking-wizard-harness.cjs):
// every reception script + stylesheet, real server functions (PGlite), LIVE workspace, signed in as RECEPTION. Test data only («مريض تجربة»).
// 390 × 844 at scale 2. Numbered call-outs: docs/guides/_lib/guide-kit.cjs mark(). Writes <name>.png next to this file.
const path = require('path'), fs = require('fs'), { chromium } = require('playwright');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const { openBooking } = require(path.join(ROOT, 'tests/helpers/booking-wizard-harness.cjs'));
const { mark, clear } = require(path.join(ROOT, 'docs/guides/_lib/guide-kit.cjs'));
const OUT = __dirname, ONLY = process.env.ONLY ? process.env.ONLY.split(',') : null, failed = [];
const MIG_PKG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261207720000_package_session_count.sql'), 'utf8');
const M = '.rx-modal';
async function main() {
  const browser = await chromium.launch();
  try {
    let svcId, svc2, prov, P, pats;
    const h = await openBooking(browser, { width: 390, height: 844, dpr: 2, capacity: { booked: 6, capacity: 12 }, capabilities: ['view', 'book', 'execute', 'collect', 'manage'],
      onDialog: d => d.accept(),
      seed: async ({ db, cmd, snap, at }) => {
        pats = snap.patients; prov = snap.providers[0].id; svcId = snap.services.find(x => x.code === 'CONSULT').id; svc2 = (snap.services.find(x => x.code !== 'CONSULT') || snap.services[0]).id;
        const t = (await cmd('template', { code: 'G-PT3', name: 'باقة 3 جلسات تجريبي', price: 900, visits: 3, validity_days: 90, terms: 'تجربة', lines: [1, 2, 3].map(visit_no => ({ visit_no, service_id: svcId, quantity: 1 })) })).id;
        P = (await cmd('package_sell', { patient_id: pats[1].id, template_id: t })).id;
        await cmd('book', { patient_id: pats[0].id, provider_id: prov, service_id: svc2, starts_at: at('13:00'), source: 'phone' });
        // tomorrow 10:00–20:00 Cairo: free times for the «حجز موعد» pictures
        await cmd('availability', { provider_id: prov, starts_at: new Date(Date.parse(at('10:00')) + 864e5).toISOString(), ends_at: new Date(Date.parse(at('20:00')) + 864e5).toISOString() });
        await db.exec('reset role');
        await db.exec(`do $x$ declare def text := pg_get_functiondef('clinic_reception.workspace_command(uuid,text,jsonb,uuid)'::regprocedure); p text; begin
          p := replace(def, 'e:=t+make_interval(mins=>s.minutes);', 'e:=t+make_interval(mins=>clinic_reception.booking_minutes(p_workspace,p_payload));'); if p <> def then execute p; end if; end $x$;`);
        await db.exec(MIG_PKG);
        // «تنبيه الخدمة المكررة» (20261128180000) — the same journey stand-in as tests/duplicate-service-dom.cjs, then the real migration
 if(!(await db.query("select to_regprocedure('public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid)') p")).rows[0].p){
  await db.exec(`create table if not exists clinic_reception.journey_events(id uuid primary key default gen_random_uuid(),workspace_id uuid,idempotency_key text,metadata jsonb);
   create function public.clinic_reception_journey_request_service(p_workspace uuid,p_appointment uuid,p_service uuid,p_token uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
   declare v clinic_reception.visits%rowtype;s clinic_reception.services%rowtype;o uuid;e uuid;begin
    select id into e from clinic_reception.journey_events where workspace_id=p_workspace and idempotency_key='service-request:'||p_token::text;
    if e is not null then return jsonb_build_object('event_id',e,'duplicate',true);end if;
    select * into v from clinic_reception.visits where appointment_id=p_appointment and status='open';select * into s from clinic_reception.services where id=p_service;
    insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,quantity,price,snapshot,created_by) values(p_workspace,v.id,s.id,(select provider_id from clinic_reception.appointments where id=p_appointment),1,s.price,to_jsonb(s),public.my_admin_id()) returning id into o;
    insert into clinic_reception.journey_events(workspace_id,idempotency_key,metadata) values(p_workspace,'service-request:'||p_token::text,jsonb_build_object('order_id',o)) returning id into e;
    return jsonb_build_object('order_id',o,'event_id',e);end $f$;
   revoke all on function public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid) from public,anon;grant execute on function public.clinic_reception_journey_request_service(uuid,uuid,uuid,uuid) to authenticated;`);}
        await db.exec(fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261128180000_duplicate_service_warn.sql'), 'utf8'));
      } });
    const { page } = h;
    page.on('dialog', d => d.accept().catch(() => {}));
    const next = () => page.locator(`${M} [data-bw-next]`).click();
    const top = () => page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop = 0).catch(() => {});
    const scrollTo = sel => page.locator(sel).first().evaluate(e => e.scrollIntoView({ block: 'center' }));
    async function shot(name, marks, fn) {
      if (ONLY && !ONLY.includes(name)) { if (fn) { try { await fn(true); } catch (e) { console.log('skip-fail', name, e.message.split('\n')[0]); } } return; }
      try { if (fn) await fn(false); await page.waitForTimeout(250); await mark(page, marks || []); await page.screenshot({ path: path.join(OUT, name + '.png') }); await clear(page); console.log('ok', name); }
      catch (e) { failed.push(name + ': ' + e.message.split('\n')[0]); console.log('FAIL', name, e.message.split('\n')[0]); await clear(page).catch(() => {}); if (process.env.DBG) await page.screenshot({ path: path.join(OUT, '..', '..', '..', '..', 'dbg-' + name + '.png') }).catch(() => {}); }
    }
    async function closeModals() { for (let i = 0; i < 4; i++) { const x = page.locator(`[data-dup-no], ${M} .modal-close, .rx-sp-backdrop [data-sp-close], [data-er-close], .dp-x`).first(); if (await x.count() && await x.isVisible()) { await x.click().catch(() => {}); await page.waitForTimeout(250); } else break; } }
    async function pickPatient(q) { const pq = page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`); await pq.click(); await pq.fill(q); await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click(); }
    // a free time: the chip if it is on screen, else the same <select name=starts_at> the chips drive
    async function pickDay() { const tom = page.locator(`${M} [data-bw-day]:not(.today)`).filter({ hasNot: page.locator('.x') });
      const t = await page.evaluate(() => { const d = new Date(Date.now() + 864e5); return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(d); });
      const c = page.locator(`${M} [data-bw-day="${t}"]`); if (await c.count()) { await c.click(); await page.waitForTimeout(800); } }
    async function pickTime(k) { const vis = page.locator(`${M} [data-bw-slot]:visible:not([data-bw-slot="__custom__"])`);
      if (await vis.count() > k) { await vis.nth(k).click(); return; }
      await page.locator(`${M} select[name=starts_at]`).evaluate((sel, k) => { const o = [...sel.options].filter(x => x.value && Date.parse(x.value) > Date.now()); if (o[k]) { sel.value = o[k].value; sel.dispatchEvent(new Event('change', { bubbles: true })); } }, k); }
    const section = async s => { const back = page.locator('[data-rx-action=back]'); if (await back.count() && await back.isVisible()) { await back.click(); await page.waitForTimeout(300); } await page.locator(`[data-rx-section="${s}"]`).click(); await page.waitForTimeout(600); };
    const openBook = async () => { await section('appointments'); await page.locator('[data-rx-action="book"]').first().click(); await page.waitForSelector(`${M} [data-bw]`); };

    // ── the 4 steps ───────────────────────────────────────────────────────────
    await openBook();
    await shot('s1-patient', [{ sel: `${M} label:has(select[name=patient_id]) input[role=combobox]`, n: 1 }, { sel: `${M} [data-archive-today-open]`, n: 2 }, { sel: `${M} [data-bw-next]`, n: 3 }],
      async () => { await top(); await scrollTo(`${M} [data-archive-today-open]`); });
    await pickPatient('تجربة 1');
    await shot('s1-source', [{ sel: `${M} [data-rx-src-pick="phone"]`, n: 1 }, { sel: `${M} [data-rx-src-pick="vezeeta"]`, n: 2 }],
      async () => { await page.locator(`${M} [data-rx-src-pick="phone"]`).click(); await scrollTo(`${M} [data-rx-src]`); });
    await shot('s1-referral', [{ sel: `${M} [data-rx-src-pick="doctor_referral"]`, n: 1 }, { sel: `${M} [data-rxr-kind], ${M} [data-rxr], ${M} [data-ref-box]`, n: 2 }],
      async () => { await page.locator(`${M} [data-rx-src-pick="doctor_referral"]`).click(); await page.waitForTimeout(300); await scrollTo(`${M} [data-rx-src-pick="doctor_referral"]`); });
    await page.locator(`${M} [data-rx-src-pick="phone"]`).click();
    await page.locator(`${M} label:has(> input[name="referrer_kind"][value=""])`).first().click().catch(() => {});
    await next(); await page.waitForTimeout(400);
    console.log('DBG step', await page.locator(`${M} [data-bw-sub]`).textContent(), await page.locator(`${M} [data-bw-err]`).textContent().catch(()=>''), await page.evaluate(()=>[...document.querySelector('.rx-modal form').elements].filter(x=>x.willValidate&&!x.checkValidity()&&x.closest('[data-bw-pane="1"]')).map(x=>x.name+':'+x.validationMessage).join('|')), await page.inputValue(`${M} select[name=patient_id]`), await page.inputValue(`${M} select[name=source]`));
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
    await shot('s3-service', [{ sel: `${M} #rx-svc-q`, n: 1 }],
      async () => { const sq = page.locator(`${M} #rx-svc-q`); await sq.click(); await sq.fill('كشف'); await page.locator(`${M} #rx-svc-list [role=option]`).first().click();
        const dc = page.locator(`${M} [data-bw-doc]`); if (await dc.count() && (await dc.first().getAttribute("aria-checked")) !== "true") await dc.first().click(); await page.waitForTimeout(800); console.log('DBG3', await page.evaluate(()=>{const f=document.querySelector('.rx-modal form');return JSON.stringify({prov:f.elements.provider_id.value,day:f.elements.day&&f.elements.day.value,opts:[...f.elements.starts_at.options].length,slotsBox:(document.querySelector('.rx-modal [data-bw-slots]')||{}).outerHTML?.slice(0,300),walk:f.elements.walk_in&&f.elements.walk_in.checked,dur:f.elements.duration_choice&&f.elements.duration_choice.value});})); await pickTime(4); await top(); await scrollTo(`${M} #rx-svc-q`); });
    await shot('s3-time', [{ sel: `${M} [data-bw-days]`, n: 1 }, { sel: `${M} [data-mt]`, n: 2 }],
      async () => { await page.locator(`${M} [data-bw-days]`).first().evaluate(e => e.scrollIntoView({ block: 'start' })); await page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop -= 60); });
    await shot('s3-device', [{ sel: `${M} label:has(select[name=device_id])`, n: 1 }],
      async () => { await page.locator(`${M} select[name=device_id]`).evaluate(e => { const l = e.closest('label'); if (l) { l.hidden = false; l.style.display = ''; } }); await scrollTo(`${M} select[name=device_id]`); });
    await next();
    await shot('s4-review', [{ sel: `${M} [data-bw-pane="4"]`, n: 1, pad: -2 }, { sel: `${M} [data-bw-edit]`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }], async () => { await top(); });
    await page.locator(`${M} button[type=submit]`).click(); await page.waitForSelector(M, { state: 'detached', timeout: 8000 }).catch(() => {});
    await closeModals();

    // ── package + sessions ────────────────────────────────────────────────────
    await page.locator('[data-rx-action="book"]').first().click(); await page.waitForSelector(`${M} [data-bw]`);
    await shot('package', [{ sel: `${M} [data-bw-pkg]`, n: 1 }, { sel: `${M} select[name=package_id]`, n: 2 }, { sel: `${M} input[name=package_visit_no]`, n: 3 }, { sel: `${M} input[name=package_sessions]`, n: 4 }], async () => {
      await pickPatient('تجربة 2'); await page.locator(`${M} [data-rx-src-pick="phone"]`).click(); await next();
      await page.locator(`${M} [data-bw-pkg]`).click(); await page.selectOption(`${M} select[name=package_id]`, P); await page.fill(`${M} input[name=package_visit_no]`, '1');
      await page.fill(`${M} input[name=package_sessions]`, '2'); await page.locator(`${M} select[name=package_id]`).evaluate(e => e.scrollIntoView({ block: 'start' })); await page.locator(`${M} [data-bw]`).evaluate(b => b.scrollTop -= 90); });
    await closeModals();

    // ── quick booking + later / drafts ────────────────────────────────────────
    await page.locator('[data-rx-action="book"]').first().click(); await page.waitForSelector(`${M} [data-bw]`);
    await shot('quick', [{ sel: `${M} [data-bw-quick]`, n: 1 }, { sel: `${M} label:has(select[name=patient_id])`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }],
      async () => { await page.locator(`${M} [data-bw-quick]`).click(); await page.waitForTimeout(300); await top(); });
    await closeModals();
    await page.locator('[data-rx-action="book"]').first().click(); await page.waitForSelector(`${M} [data-bw]`);
    await shot('later', [{ sel: `${M} [data-bw-later]`, n: 1 }], async () => { await pickPatient('تجربة 2'); });
    await page.locator(`${M} [data-bw-later]`).click(); await page.waitForSelector(M, { state: 'detached' }).catch(() => {});
    await shot('drafts', [{ sel: '[data-bw-drafts] [data-bw-draft-go]', n: 1 }, { sel: '[data-bw-drafts] [data-bw-draft-x]', n: 2 }],
      async () => { const t = page.locator('.bw-toast [data-bw-toast-x]'); if (await t.count()) await t.click(); await page.waitForSelector('[data-bw-drafts] [data-bw-draft]'); await scrollTo('[data-bw-drafts]'); });

    // ── the booking card: arrive, reschedule, cancel ──────────────────────────
    const openCard = async () => { await closeModals(); await page.keyboard.press('Escape').catch(() => {}); await section('appointments');
      const n = page.locator('[data-tl-open][data-tl-status=booked]').first(); if ((await n.getAttribute('aria-expanded')) !== 'true') await n.click();
      await page.waitForSelector('[data-tl-card]:not([hidden])', { timeout: 8000 }); return page.locator('[data-tl-card]:not([hidden])'); };
    let card = await openCard();
    await shot('card', [{ sel: '[data-tl-card]:not([hidden]) [data-rx-action=arrive]', n: 1 }, { sel: '[data-tl-card]:not([hidden]) [data-rx-action=confirm]', n: 2 }, { sel: '[data-tl-card]:not([hidden]) [data-rx-action=reschedule]', n: 3 }, { sel: '[data-tl-card]:not([hidden]) .rx-tl-rest > summary', n: 4 }],
      async () => { await card.evaluate(e => e.scrollIntoView({ block: 'center' })); const more = card.locator('[data-rx-rest], [data-rx-more], .rx-rest-btn'); if (await more.count()) await more.first().click().catch(() => {}); });
    await shot('reschedule', [{ sel: `${M} button[type=submit]`, n: 1 }],
      async () => { await card.locator('[data-rx-action=reschedule]').click(); await page.waitForSelector(M); await page.waitForTimeout(600); const g3 = page.locator(`${M} [data-bw-go="3"]`); if (await g3.count()) await g3.click().catch(() => {}); await page.waitForTimeout(400); await top(); });
    await closeModals();
    card = await openCard();
    await shot('cancel', [{ sel: `${M} textarea, ${M} input[name=reason], ${M} select[name=reason]`, n: 1 }, { sel: `${M} button[type=submit]`, n: 2 }],
      async () => { await card.locator('[data-rx-action=cancel]').evaluate(b => b.click()); await page.waitForSelector(M); await page.waitForTimeout(400); });
    await closeModals();
    card = await openCard();
    await shot('arrive', [{ sel: `${M} select[name=encounter_type]`, n: 1 }, { sel: `${M} button[type=submit]`, n: 2 }],
      async () => { await card.locator('[data-rx-action=arrive]').click(); await page.waitForSelector(`${M} select[name=encounter_type]`); await page.locator(`${M} select[name=encounter_type]`).selectOption('checkup'); });
    await page.locator(`${M} button[type=submit]`).click(); await page.waitForTimeout(1500); await closeModals();

    // ── the visit: prepay, cancel a service, duplicate service ────────────────
    const openVisit = async () => { await section('visits'); await page.locator('[data-rx-action=visit-detail]').first().click(); await page.waitForSelector('.rv-modal'); };
    await openVisit();
    await shot('visit', [{ sel: '.rv-modal [data-rx-action=prepay]', n: 1 }, { sel: '.rv-modal summary[aria-label="أدوات الخدمة"]', n: 2 }, { sel: '.rv-modal [data-rx-action=order_add]', n: 3 }], async () => {});
    await shot('prepay', [{ sel: `${M} [name=amount]`, n: 1 }, { sel: `${M} [name=method], ${M} [data-rx-method]`, n: 2 }, { sel: `${M} button[type=submit]`, n: 3 }],
      async () => { await page.locator('.rv-modal [data-rx-action=prepay]').click(); await page.waitForTimeout(900);
        // «راجع قبل ما تحصّل» reads public.clinic_reception_collect_review (a finance migration this harness does not load) — hidden in the picture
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

    // ── «في غلطة في الزيارة دي — بلّغ الحسابات» (the sheet; its list call is answered empty here: clinic_finance is not in this harness) ──
    await shot('error-report', [{ sel: '[data-er-kind="price"]', n: 1 }, { sel: '[data-er-desc]', n: 2 }, { sel: '[data-er-send]', n: 3 }], async () => {
      for (let i = 0; i < 3; i++) { await page.waitForTimeout(600); const no = page.locator('[data-dup-no]'); if (await no.count() && await no.first().isVisible()) await no.first().click(); await closeModals(); }
      await page.evaluate(() => { const c = window.SSMPDDb.client, o = c.rpc; c.rpc = (n, a) => n === 'clinic_finance_corrections' ? Promise.resolve({ data: { rows: [] }, error: null }) : o(n, a); });
      const id = await page.evaluate(() => (document.querySelector('[data-tl-card]') || {}).getAttribute && document.querySelector('[data-tl-card]').getAttribute('data-tl-card'));
      await page.evaluate(i => window.SSMPDErrorReport.open(i, 'مريض تجربة 1 · طبيب تجربة · كشف تجربة'), id);
      await page.locator('[data-er-kind="price"]').click(); await page.fill('[data-er-desc]', 'الحالة نقابة وخصم النقابة ماتحسبش — اتحصّل السعر كامل'); });
    await page.locator('[data-er-close]').click().catch(() => {});
    await page.close(); await h.db.close();

    // ── «تسوية استرداد اتدفع خلاص» — the real reception-refund-settlement.js on tests/refund-settlement-fixture.html (server answers mocked as after
    //    mig 20261207850000, same as tests/refund-settlement-ui.cjs), reception, 390 ──
    if (!ONLY || ONLY.includes('refund')) {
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
  if (failed.length) console.log('FAILED:\n' + failed.join('\n'));
}
module.exports = main;
if (require.main === module) main().catch(e => { console.error(e); process.exit(1); });

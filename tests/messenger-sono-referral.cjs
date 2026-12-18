// ci:fast
// Owner 2026-12-18: Dr. Dina's page is for neuro only. When someone asks for another specialty the bot says so once, offers to hand him to Sono customer service, and on consent (أيوة/تمام/ياريت…)
// asks for a phone once (skippable), then sends the Messenger / WhatsApp links with what we know, records a lead + notifies reception & customer service. On the Sono page a customer arriving with our ref
// starts with the specialty and phone already known. Refusal / unrelated text drops the offer; no reminder nudge for a pending offer.
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), ts = require('typescript');
(async () => {
  const f = await import('../supabase/functions/meta-comments/flow.mjs');
  const D = { category: 'general', gapMs: 1000, brand: 'dr_dina', sonoPageId: 'SONOPAGE' };
  // ---- unit: offer
  let r = f.advance(null, 'عايز اكشف جلدية', D);
  assert.equal(r.reply, f.MESSAGES.referral); assert.equal(r.state.expect, 'referral'); assert.equal(r.state.service, 'derm'); assert.equal(r.referral, null);
  assert.equal(f.MESSAGES.referral, 'الصفحة دي لكشف المخ والأعصاب مع د. دينا حسني، لو محتاج تخصص تاني ممكن أوصلك خدمة عملاء مركز عيادات سونو التخصصية.');
  // consent variants → phone ask once
  for (const c of ['أيوة', 'تمام', 'ياريت', 'ok', 'اه', 'موافق']) { const x = f.advance(f.advance(null, 'عايز اكشف جلدية', D).state, c, D); assert.equal(x.reply, f.MESSAGES.referral_phone, 'consent «' + c + '» → phone ask'); assert.equal(x.state.expect, 'referral_phone'); }
  // phone → hand over with links
  const s1 = f.advance(f.advance(null, 'عايز اكشف جلدية', D).state, 'أيوة', D).state;
  r = f.advance(s1, '01012345678', D);
  assert.ok(r.referral); assert.equal(r.referral.key, 'derm'); assert.match(r.referral.ref, /^dd_derm_\d+$/); assert.ok(r.reply.includes('https://m.me/SONOPAGE?ref=' + r.referral.ref)); assert.ok(r.reply.includes('https://wa.me/201010686264?text=')); assert.equal(r.state.expect, null);
  // skip → hand over without phone
  r = f.advance(s1, 'تخطي', D); assert.ok(r.referral); assert.equal(r.referral.phone, null); assert.match(r.referral.ref, /^dd_derm_0$/);
  // refusal → decline; unrelated text → offer lapses
  const s0 = f.advance(null, 'عايز اكشف جلدية', D).state;
  r = f.advance(s0, 'لا شكرا', D); assert.equal(r.reply, f.MESSAGES.referralDecline); assert.equal(r.referral, null); assert.notEqual(r.state.expect, 'referral');
  r = f.advance(s0, 'عايز احجز كشف مخ واعصاب', D); assert.equal(r.referral, null); assert.notEqual(r.state.expect, 'referral');
  // known phone → no phone question
  const sp = { ...s0, phone: '01012345678' }; r = f.advance(sp, 'تمام', D); assert.ok(r.referral); assert.equal(r.referral.phone, '01012345678');
  // the Sono page never offers a referral
  r = f.advance(null, 'عايز اكشف جلدية', { ...D, brand: 'sono' }); assert.notEqual(r.state.expect, 'referral'); assert.equal(r.referral, null);
  // ---- Sono side: prefill
  const ref = f.parseRef('dd_derm_201012345678'); assert.equal(ref.key, 'derm'); assert.equal(ref.phone, '+201012345678'); assert.equal(f.parseRef('dd_derm_0').phone, null); assert.equal(f.parseRef('garbage'), null); assert.equal(f.parseRef(null), null);
  r = f.advance(null, 'مرحبا', { category: 'general', gapMs: 0, brand: 'sono', referral: ref }); assert.ok(r.reply.includes('تحويلة من د. دينا حسني')); assert.ok(r.reply.includes('الجلدية')); assert.equal(r.state.service, 'derm'); assert.equal(r.state.phone, '+201012345678');
  assert.ok(!/رقم/.test(r.reply) || !/موبايل/.test(r.reply), 'the phone is NOT asked again on the Sono side');
  const tr = file => ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  const PAGE = '111', PSID = '999', OFF = 'x';
  function world(brand = 'dr_dina') {
    const w = { roles: [], sent: [], actions: [], rows: new Map(), flow: new Map(), claims: new Map(), notified: [], leads: [], refs: null, graph: null, decideCalls: 0 };
    const match = (r, fl) => fl.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
    const builder = table => { const st = { filters: [], patch: null, upsertRows: null };
      const run = () => { if (table === 'social_messages') { if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; } if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; } return { data: [...w.rows.values()].filter(r => match(r, st.filters)), error: null }; }
        if (table === 'messenger_flow_state') { if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; } return { data: [...w.flow.values()].filter(r => match(r, st.filters)), error: null }; } if (table === 'meta_brand_config') return { data: [{ facebook_page_id: 'SONOPAGE' }], error: null }; if (table === 'messenger_referrals') return { data: w.refs || [], error: null }; return { data: [], error: null }; };
      const api = { select() { return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; }, update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); },
        maybeSingle: async () => ({ data: (run().data || [])[0] || null, error: null }), then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } }; return api; };
    const db = { from: builder, rpc: async (n, a) => { if (n === 'social_claim_message') { const t = Date.now(), p = w.claims.get(a.p_id); if (p && t - p < a.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(a.p_id, t); return { data: true, error: null }; } if (n === 'messenger_flow_notify') { w.notified.push(a.p_message); w.roles.push(a.p_role || 'reception'); } if (n === 'ingest_lead') w.leads.push(a); return { data: n === 'ingest_lead' ? 'lead-1' : null, error: null }; } };
    const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
      gget: async () => ({ ok: true, data: { data: [w.graph] } }),
      gpostJson: async (path, token, body) => { if (body.sender_action) { w.actions.push(body.sender_action + ':' + w.sent.length); if (w.actionFail) throw new Error('boom'); return { ok: true, data: {} }; } w.sent.push(body.message.text); return { ok: true, data: { message_id: 'o' + w.sent.length } }; },
      decideReply: async () => { w.decideCalls++; w.actions.push('decide'); return { ok: true, category: 'general', reply: 'رد' }; }, clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
    for (const file of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) { vm.runInContext(tr(file), ctx, { filename: file }); const names = [...fs.readFileSync(file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx); }
    const cfg = { facebook_page_id: PAGE, instagram_business_account_id: null }, ago = ms => new Date(Date.now() - ms).toISOString();
    w.conv = (msgs) => ({ id: 'c1', link: '/x', updated_time: ago(0), messages: { data: msgs.map(([id, who, text, ms]) => ({ id, message: text, from: { id: who === 'page' ? PAGE : PSID }, created_time: ago(ms) })) } });
    w.instant = () => { const rep = { errors: [] }; return ctx.syncOneConversation(db, brand, cfg, 'TOK', rep, true, PSID).then(() => rep); };
    w.poll = () => { const rep = { errors: [] }; return ctx.syncMessages(db, brand, cfg, 'TOK', rep, true, false, Infinity).then(() => rep); };
    return w;
  }

  // ---- end to end through messages.ts
  const H = 3600e3;
  let w = world('dr_dina'); w.graph = w.conv([['m1', 'cust', 'عايز اكشف جلدية', 2000], ['p0', 'page', 'x', 3 * H]]); await w.instant();
  assert.equal(w.sent.length, 1); assert.equal(w.sent[0], f.MESSAGES.referral); assert.equal(w.flow.get('c1').expect, 'referral');
  w.graph = w.conv([['m2', 'cust', 'أيوة', 1000], ['o1', 'page', 'r1', 8000], ['m1', 'cust', 'عايز اكشف جلدية', 9000], ['p0', 'page', 'x', 3 * H]]); await w.instant();
  assert.equal(w.sent[1], f.MESSAGES.referral_phone);
  w.graph = w.conv([['m3', 'cust', '01012345678', 500], ['o2', 'page', 'r2', 8000], ['m2', 'cust', 'أيوة', 9000], ['p0', 'page', 'x', 3 * H]]); await w.instant();
  assert.ok(w.sent[2].includes('https://m.me/SONOPAGE?ref=dd_derm_'), 'links with the Sono page id'); assert.ok(w.sent[2].includes('https://wa.me/201010686264'));
  assert.equal(w.leads.length, 1, 'one lead for the referral'); assert.equal(w.leads[0].p_phone, '+201012345678'); assert.ok(w.leads[0].p_message.includes('جلدية') || w.leads[0].p_message.includes('الجلدية'));
  assert.ok(w.roles.includes('reception') && w.roles.includes('customer_service'), 'reception and customer service are notified'); assert.equal(w.flow.get('c1').handoff_reason, 'referral_sent');
  // skip → no lead (no phone) but still notified
  w = world('dr_dina'); w.flow.set('c1', { conversation_id: 'c1', stage: 'collecting', expect: 'referral_phone', service: 'derm', brand: 'dr_dina', platform: 'facebook' });
  w.graph = w.conv([['m3', 'cust', 'تخطي', 500], ['p0', 'page', 'x', 3 * H]]); await w.instant(); assert.equal(w.leads.length, 0); assert.ok(w.roles.includes('customer_service'));
  // Sono page: ref from messenger_referrals → welcome with the specialty, phone not asked again
  w = world('sono'); w.refs = [{ ref: 'dd_derm_201012345678' }]; w.graph = w.conv([['m1', 'cust', 'مرحبا', 500], ['p0', 'page', 'x', 3 * H]]); await w.instant();
  assert.ok(w.sent[0].includes('تحويلة من د. دينا حسني')); assert.equal(w.flow.get('c1').service, 'derm'); assert.equal(w.flow.get('c1').phone, '+201012345678');
  console.log('PASS messenger Sono referral: offer, consent, phone once/skip, decline, lapse, links, lead + notifications, Sono-side prefill');
})().catch(e => { console.error(e); process.exit(1); });

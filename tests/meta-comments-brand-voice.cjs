// ci:fast
// Owner 2026-12-18: on Dr. Dina's page the reply to «مساء الخير» was «مساء النور، أهلاً بحضرتك في مركز سونو … العنوان … التليفون … واتساب … ممكن رقم موبايل …» — the AI wrote it in the centre's voice
// (RULES said «اتكلم بصيغة المركز», BRAND_INFO said «العيادة في مركز سونو») and the flow appended the phone question. Fixed: (1) the model gets a per-page voice rule, (2) brand-voice.mjs drops any
// model text with the other page's identity before it is sent (ai.ts) and again right before the send (messages.ts), (3) a greeting (even several waiting messages, incl. «ايه الاخبار») gets the short welcome.
// HARD GUARD: for dr_dina the model is stubbed to answer in Sono's voice for greeting / booking / price / address / unclear / medical / complaint inputs and the outgoing text must never contain «سونو»;
// for sono the model is stubbed to answer as Dr. Dina's team and the outgoing text must not introduce itself as her page. Real ai.ts + flow.mjs + messages.ts, model / Graph / DB stubbed.
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict'), ts = require('typescript');
function load(files, extra = {}) {
  const context = vm.createContext({ console, Response, Request, URL, AbortSignal, TextEncoder, crypto: globalThis.crypto, Date, JSON, String, Number, Set, Map, Promise, Math, Array, Object, RegExp, Intl, ...extra });
  for (const file of files) {
    const source = fs.readFileSync('supabase/functions/' + file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, '');
    vm.runInContext(ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None, ignoreDeprecations: '6.0' } }).outputText, context, { filename: file });
    const names = [...fs.readFileSync('supabase/functions/' + file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]);
    if (names.length) vm.runInContext('Object.assign(globalThis, {' + names.join(',') + '})', context);
  }
  return context;
}
const SONO_TEXTS = ['مساء النور، أهلاً بحضرتك في مركز سونو. تقدر تسأل عن الحجز أو المواعيد.', 'أهلاً بحضرتك في مركز عيادات سونو التخصصية، الكشف بيتحدد بعد الحجز.', 'إحنا في سونو في خدمتك، الأسعار بتتأكد مع الاستقبال.', 'العيادة في مركز سونو، حدائق الأهرام.'];
const DINA_TEXTS = ['أهلاً بحضرتك، معاك فريق د. دينا حسني، استشاري المخ والأعصاب. تحت أمرك.', 'أهلاً بحضرتك في صفحة د. دينا حسني.'];
(async () => {
  const bv = load(['meta-comments/brand-voice.mjs']);
  // unit: the voice check
  for (const t of SONO_TEXTS.concat(['إحنا مركز سونو في خدمتك', 'عندنا في المركز كل التخصصات', 'أهلاً وسهلاً بكم في سونو', 'معاك مركز سونو'])) assert.equal(bv.wrongBrandVoice('dr_dina', t), true, 'dr_dina must not say (identity): ' + t);
  // LOCATION is allowed (owner 2026-12-18), exactly in that form; a REFERRAL to the centre's customer service too
  for (const t of ['عيادة د. دينا حسني في مركز عيادات سونو التخصصية — للحجز والاستفسار:\nالعنوان: الجيزة، حدائق الأهرام، 45ع شارع الخزان.', 'عيادة د. دينا حسني في مركز عيادات سونو التخصصية', bv.OTHER_SPECIALTY_LINE]) assert.equal(bv.wrongBrandVoice('dr_dina', t), false, 'allowed: ' + t);
  assert.equal(bv.wrongBrandVoice('dr_dina', 'عيادتنا موجودة في مركز عيادات سونو التخصصية'), true, 'only the owner-approved LOCATION form (with Dr. Dina\'s name) is allowed');
  assert.equal(bv.wrongBrandVoice('dr_dina', 'معاك فريق د. دينا حسني. عيادة د. دينا حسني في مركز عيادات سونو التخصصية. وإحنا مركز سونو بنرحب بحضرتك'), true, 'location allowed but the identity part still blocks');
  for (const t of ['أهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. نقدر نساعد حضرتك إزاي؟', 'الكشف بيتحدد بعد الحجز مع الاستقبال.', 'للحجز والاستفسار:\nالعنوان: الجيزة، حدائق الأهرام، 45ع شارع الخزان.']) assert.equal(bv.wrongBrandVoice('dr_dina', t), false, t);
  for (const t of DINA_TEXTS) assert.equal(bv.wrongBrandVoice('sono', t), true, 'sono must not introduce itself as Dr. Dina: ' + t);
  assert.equal(bv.wrongBrandVoice('sono', 'عندنا د. دينا حسني استشاري المخ والأعصاب في المركز'), false, 'the centre may mention Dr. Dina as one of its doctors');
  assert.equal(bv.guardBrandVoice('dr_dina', SONO_TEXTS[0]).text, bv.DINA_FALLBACK); assert.ok(!/سونو/.test(bv.DINA_FALLBACK) && /د\. دينا حسني/.test(bv.DINA_FALLBACK));
  assert.equal(bv.guardBrandVoice('sono', DINA_TEXTS[0]).text, bv.SONO_FALLBACK); assert.equal(bv.guardBrandVoice('dr_dina', 'نص سليم').rewritten, false);
  assert.ok(/سونو/.test(bv.brandRules('dr_dina')) && /ممنوع تمامًا/.test(bv.brandRules('dr_dina')) && bv.brandRules('sono') === '', 'the model is told the page voice (Dr. Dina only; Sono unchanged)');
  // ai.ts: model stubbed to answer in the WRONG voice → the outgoing text is clean, for every kind of input
  let model, lastSystem = '';
  const ai = load(['meta-comments/clinic-facts.ts', 'meta-comments/clinic-catalog.ts', 'whatsapp-webhook/reply-rules.ts', '_shared/llm.ts', 'meta-comments/scope-guard.mjs', 'meta-comments/brand-voice.mjs', 'meta-comments/ai.ts'], {
    Deno: { env: { get: (n) => (/^(ANTHROPIC|AI_)/.test(n) ? undefined : 'test-key-not-a-real-secret') } },
    fetch: async (url, opts) => { if (String(url).includes('published.json')) return Response.json({ content: { doctor: [], specialty: [], service: [] } }); try { lastSystem = JSON.parse(opts.body).instructions || JSON.stringify(JSON.parse(opts.body)).slice(0, 4000); } catch { /* */ } return Response.json({ output_text: JSON.stringify(model) }); },
  });
  const INPUTS = [['greeting', 'مساء الخير'], ['booking', 'عايز أحجز كشف'], ['price', 'الكشف بكام؟'], ['address', 'العنوان فين؟'], ['unclear', 'ممكن اطلب طلب'], ['hours', 'مواعيدكم ايه']];
  for (const [kind, text] of INPUTS) for (const sono of SONO_TEXTS) {
    model = { category: 'general', reply: sono, specialty: '' };
    const r = await ai.decideReply({ brand: 'dr_dina', channel: 'message', text, clinicInfo: 'x' });
    assert.equal(r.ok, true); assert.ok(!bv.wrongBrandVoice('dr_dina', r.reply), `dr_dina ${kind}: «${r.reply.slice(0, 60)}» must not say Sono`); assert.match(r.reply, /د\. دينا حسني/);
    assert.match(r.reply, /للحجز والاستفسار/, 'the contact block still follows');
    assert.ok(!bv.wrongBrandVoice('dr_dina', r.reply), 'the final text (with the footer) passes the guard');
    if (/العنوان/.test(r.reply)) assert.ok(r.reply.includes('عيادة د. دينا حسني في مركز عيادات سونو التخصصية — للحجز والاستفسار:'), 'the contact block reads as LOCATION on her page');
    const c = await ai.decideReply({ brand: 'dr_dina', channel: 'comment', text, clinicInfo: 'x' }); assert.ok(!bv.wrongBrandVoice('dr_dina', c.reply), 'comments replies too');
  }
  for (const dina of DINA_TEXTS) { model = { category: 'general', reply: dina, specialty: '' }; const r = await ai.decideReply({ brand: 'sono', channel: 'message', text: 'عايز أحجز', clinicInfo: 'x' }); assert.ok(!/معاك\s*فريق\s*د\.?\s*دينا|صفحة\s*د\.?\s*دينا/.test(r.reply), 'sono page does not speak as Dr. Dina: ' + r.reply.slice(0, 60)); assert.match(r.reply, /سونو/); }
  // a correct model text is left alone (not rewritten)
  model = { category: 'general', reply: 'الكشف بيتحدد بعد الحجز، وفريقنا بيأكد الميعاد.', specialty: '' }; let r = await ai.decideReply({ brand: 'dr_dina', channel: 'message', text: 'الكشف بكام', clinicInfo: 'x' }); assert.match(r.reply, /الكشف بيتحدد بعد الحجز/);
  // medical / emergency / complaint fixed lines on dr_dina never say Sono
  for (const category of ['medical_sensitive', 'emergency', 'complaint']) { model = { category, reply: '', specialty: 'المخ والأعصاب' }; r = await ai.decideReply({ brand: 'dr_dina', channel: 'message', text: 'عندي صداع شديد', clinicInfo: 'x' }); assert.ok(!bv.wrongBrandVoice('dr_dina', r.reply), category + ' line clean'); }
  // ---- end to end through messages.ts on the Dr. Dina page (poll AND instant), model stubbed Sono-flavoured
  const trf = file => ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  const PAGE = '111', PSID = '999', ago = ms => new Date(Date.now() - ms).toISOString();
  function world(brand, modelText) {
    const w = { sent: [], rows: new Map(), flow: new Map(), claims: new Map(), decideCalls: 0 };
    const match = (r, fl) => fl.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
    const builder = table => { const st = { filters: [], patch: null, upsertRows: null };
      const run = () => { if (table === 'social_messages') { if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; } if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; } return { data: [...w.rows.values()].filter(r => match(r, st.filters)), error: null }; }
        if (table === 'messenger_flow_state') { if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; } return { data: [...w.flow.values()].filter(r => match(r, st.filters)), error: null }; } return { data: [], error: null }; };
      const api = { select() { return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; }, update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); }, maybeSingle: async () => ({ data: (run().data || [])[0] || null, error: null }), then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } }; return api; };
    const db = { from: builder, rpc: async (n, a) => { if (n === 'social_claim_message') { const t = Date.now(), p = w.claims.get(a.p_id); if (p && t - p < a.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(a.p_id, t); return { data: true, error: null }; } return { data: null, error: null }; } };
    const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
      gget: async () => ({ ok: true, data: { data: [w.graph] } }), gpostJson: async (p, t, body) => { if (body.sender_action) return { ok: true, data: {} }; w.sent.push(body.message.text); return { ok: true, data: { message_id: 'o' + w.sent.length } }; },
      decideReply: async (i) => { w.decideCalls++; return { ok: true, category: w.cat || 'general', reply: modelText }; }, clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
    for (const file of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) { vm.runInContext(trf(file), ctx, { filename: file }); const names = [...fs.readFileSync(file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx); }
    const cfg = { facebook_page_id: PAGE, instagram_business_account_id: null };
    w.conv = msgs => ({ id: 'c1', link: '/x', updated_time: ago(0), messages: { data: msgs.map(([id, who, text, ms]) => ({ id, message: text, from: { id: who === 'page' ? PAGE : PSID }, created_time: ago(ms) })) } });
    w.instant = () => ctx.syncOneConversation(db, brand, cfg, 'TOK', { errors: [] }, true, PSID); w.poll = () => ctx.syncMessages(db, brand, cfg, 'TOK', { errors: [] }, true, false, Infinity);
    return w;
  }
  const f = await import('../supabase/functions/meta-comments/flow.mjs');
  // THE OWNER'S CASE: an un-parked thread (collecting, nothing pending) with FOUR waiting greeting / small-talk messages → ONE short owner-approved welcome, no model text, no footer, no phone question
  let w = world('dr_dina', SONO_TEXTS[0]); w.flow.set('c1', { conversation_id: 'c1', stage: 'collecting', expect: null, unclear: 0, brand: 'dr_dina', platform: 'facebook' });
  w.graph = w.conv([['m4', 'cust', 'مساء الخير', 2000], ['m3', 'cust', 'ايه الاخبار', 20000], ['m2', 'cust', 'هلا', 40000], ['m1', 'cust', 'مساء الخير', 60000], ['p0', 'page', 'ردنا القديم', 3 * 3600e3]]);
  await w.instant(); assert.equal(w.sent.length, 1); assert.equal(w.sent[0], f.MESSAGES.welcomeDrDina, 'several greetings in a row → the short welcome only'); assert.ok(!/سونو|التليفون|واتساب|رقم موبايل/.test(w.sent[0]), 'a pure greeting: no contact block, no phone request');
  // a REAL question on the Dr. Dina page answered by the (Sono-flavoured) model: instant + poll → clean text
  for (const path of ['instant', 'poll']) { w = world('dr_dina', SONO_TEXTS[1]); w.graph = w.conv([['m2', 'cust', 'العنوان فين؟', 2000], ['p0', 'page', 'x', 3 * 3600e3]]); await w[path](); assert.equal(w.sent.length, 1, path); assert.ok(!bv.wrongBrandVoice('dr_dina', w.sent[0]), path + ': no Sono voice in «' + w.sent[0].slice(0, 80) + '»'); }
  // the last check in messages.ts alone: a wrong-voice reply from the decision is replaced even if ai.ts let it through
  w = world('dr_dina', 'أهلاً بحضرتك في مركز عيادات سونو التخصصية'); w.cat = 'thanks'; w.graph = w.conv([['m2', 'cust', 'شكرا ليكم', 2000], ['p0', 'page', 'x', 3 * 3600e3]]); await w.instant();
  assert.ok(w.sent.length === 0 || !bv.wrongBrandVoice('dr_dina', w.sent[0]), 'nothing in Sono\'s voice leaves on the Dr. Dina page');
  // the Sono page keeps its own voice
  w = world('sono', 'أهلاً بحضرتك في مركز عيادات سونو التخصصية، الكشف بيتحدد بعد الحجز.'); w.graph = w.conv([['m2', 'cust', 'العنوان فين؟', 2000], ['p0', 'page', 'x', 3 * 3600e3]]); await w.instant(); assert.match(w.sent[0], /سونو/, 'Sono page still speaks as the centre');
  w = world('sono', 'x'); w.flow.set('c1', { conversation_id: 'c1', stage: 'collecting', expect: null, unclear: 0, brand: 'sono', platform: 'facebook' }); w.graph = w.conv([['m2', 'cust', 'مساء الخير', 2000], ['p0', 'page', 'x', 3 * 3600e3]]); await w.instant(); assert.equal(w.sent[0], f.MESSAGES.welcome, 'Sono greeting → Sono welcome');
  console.log('PASS meta-comments brand voice: Dr. Dina page never says «سونو» (model stubbed in Sono voice, all input kinds, message + comment, instant + poll), Sono page never speaks as Dr. Dina, greetings (several, incl. ايه الاخبار) get the short welcome, clean texts untouched');
})().catch(e => { console.error(e); process.exit(1); });

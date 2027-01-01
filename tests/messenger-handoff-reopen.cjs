// ci:fast
// Owner 2026-12-18 (second test, 21:13 Cairo on the Dr. Dina page): «مساء الخير», «هلا», «ايه الاخبار» got NO reply — the thread was parked in stage=handoff (reason unclear, created by the OLD bug)
// and «hand-offs stay silent». Rule now: a hand-off the BOT created (unclear / off_topic) that NO person picked up is reopened by a greeting, by a request for a person, or by a real request after
// >= 30 min of quiet; a person's answer after the hand-off (a page message that is not one of the bot's own replies) keeps the bot out; the customer's «عايز موظف», medical / complaint /
// emergency hand-offs stay silent as before (emergency still breaks through; a finished booking: see the last part). Every bot hand-off also notifies customer service next to reception.
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), ts = require('typescript');
(async () => {
  const f = await import('../supabase/functions/meta-comments/flow.mjs');
  const H = 3600e3, M = 60e3;
  const parked = (reason, extra = {}) => ({ stage: 'handoff', handoff_reason: reason, expect: 'phone', unclear: 2, service: 'checkup', ...extra });
  // ---- unit: the flow
  let r = f.advance(parked('unclear'), 'مساء الخير', { category: 'general', gapMs: 2 * H, brand: 'dr_dina' });
  assert.equal(r.silent, false); assert.equal(r.reopened, true); assert.equal(r.reply, f.MESSAGES.welcomeDrDina, 'a greeting reopens an unattended «unclear» hand-off with the fresh welcome'); assert.equal(r.state.stage, 'collecting'); assert.equal(r.state.expect, null); assert.equal(r.state.unclear, 0); assert.equal(r.state.handoff_reason, null);
  r = f.advance(parked('unclear'), 'هلا', { category: 'general', gapMs: 1 * M }); assert.equal(r.silent, false, 'a greeting reopens at once (no waiting)');
  r = f.advance(parked('unclear'), 'عايز اعرف مواعيدكم', { category: 'general', gapMs: 40 * M }); assert.equal(r.silent, false, 'a real message after >= 30 min of quiet reopens'); assert.ok(r.reply, 'and is answered');
  r = f.advance(parked('unclear'), 'عايز اعرف مواعيدكم', { category: 'general', gapMs: 5 * M }); assert.equal(r.silent, true, 'a non-greeting message 5 min after the hand-off stays silent (staff may be about to answer)');
  r = f.advance(parked('unclear'), 'عايز موظف', { category: 'general', gapMs: 2 * M }); assert.equal(r.handoff, 'human', 'asking for a person after a bot hand-off hands over to a person again (reply + notification)');
  r = f.advance(parked('off_topic'), 'مساء الخير', { category: 'general', gapMs: 2 * H }); assert.equal(r.silent, false, 'an unattended off-topic hand-off reopens on a greeting too');
  // a person answered: the bot stays out whatever the customer writes
  for (const t of ['مساء الخير', 'عايز اعرف مواعيدكم', 'عايز موظف']) assert.equal(f.advance(parked('unclear'), t, { category: 'general', gapMs: 5 * H, staffReplied: true }).silent, true, 'staff replied → silent for «' + t + '»');
  // customer asked for a person / medical / complaint / emergency hand-offs / finished booking stay silent
  for (const reason of ['human', 'medical', 'complaint']) assert.equal(f.advance(parked(reason), 'مساء الخير', { category: 'general', gapMs: 5 * H }).silent, true, reason + ' hand-off stays silent');
  assert.equal(f.advance({ stage: 'ready' }, 'مساء الخير', { category: 'general', gapMs: 5 * H }).silent, true, 'finished booking stays silent');
  assert.equal(f.advance(parked('human'), 'ضيق نفس شديد', { category: 'emergency', gapMs: 1 * M }).handoff, 'emergency', 'emergency still breaks through any hand-off');
  assert.equal(f.advance(parked('unclear'), 'شكرا', { category: 'thanks', gapMs: 5 * H }).silent, true, '«thanks» does not reopen a hand-off');
  // ---- end to end through messages.ts: the greeting is answered with the welcome, no hand-off, typing indicator sent
  const tr = file => ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  const PAGE = '111', PSID = '999', OFF = 'x';
  function world(opts = {}) {
    const w = { roles: [], sent: [], actions: [], rows: new Map(), flow: new Map(), claims: new Map(), notified: [], graph: null, decideCalls: 0 };
    const match = (r, fl) => fl.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
    const builder = table => { const st = { filters: [], patch: null, upsertRows: null };
      const run = () => { if (table === 'social_messages') { if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; } if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; } return { data: [...w.rows.values()].filter(r => match(r, st.filters)), error: null }; }
        if (table === 'messenger_flow_state') { if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; } return { data: [...w.flow.values()].filter(r => match(r, st.filters)), error: null }; } return { data: [], error: null }; };
      const api = { select() { return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; }, update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); },
        maybeSingle: async () => ({ data: (run().data || [])[0] || null, error: null }), then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } }; return api; };
    const db = { from: builder, rpc: async (n, a) => { if (n === 'social_claim_message') { const t = Date.now(), p = w.claims.get(a.p_id); if (p && t - p < a.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(a.p_id, t); return { data: true, error: null }; } if (n === 'messenger_flow_notify') { w.notified.push(1); w.roles.push(a.p_role || 'reception'); } return { data: n === 'ingest_lead' ? 'lead-1' : null, error: null }; } };
    const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
      gget: async () => ({ ok: true, data: { data: [w.graph] } }),
      gpostJson: async (path, token, body) => { if (body.sender_action) { w.actions.push(body.sender_action + ':' + w.sent.length); if (w.actionFail) throw new Error('boom'); return { ok: true, data: {} }; } w.sent.push(body.message.text); return { ok: true, data: { message_id: 'o' + w.sent.length } }; },
      decideReply: async () => { w.decideCalls++; w.actions.push('decide'); return w.decide || { ok: true, category: 'general', reply: 'رد' }; }, clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
    for (const file of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) { vm.runInContext(tr(file), ctx, { filename: file }); const names = [...fs.readFileSync(file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx); }
    const cfg = { facebook_page_id: PAGE, instagram_business_account_id: null }, ago = ms => new Date(Date.now() - ms).toISOString();
    w.conv = (msgs) => ({ id: 'c1', link: '/x', updated_time: ago(0), messages: { data: msgs.map(([id, who, text, ms]) => ({ id, message: text, from: { id: who === 'page' ? PAGE : PSID }, created_time: ago(ms) })) } });
    w.instant = () => { const rep = { errors: [] }; return ctx.syncOneConversation(db, 'dr_dina', cfg, 'TOK', rep, true, PSID).then(() => rep); };
    w.poll = () => { const rep = { errors: [] }; return ctx.syncMessages(db, 'dr_dina', cfg, 'TOK', rep, true, false, Infinity).then(() => rep); };
    return w;
  }
  // ---- end to end through messages.ts (the owner's thread: parked unclear hand-off from 18:56, he writes at 21:13)
  const H2 = 3600e3;
  const seed = (w, over = {}) => w.flow.set('c1', { conversation_id: 'c1', stage: 'handoff', handoff_reason: 'unclear', expect: 'phone', unclear: 2, handoff_at: new Date(Date.now() - 2.3 * H2).toISOString(), service: 'checkup', brand: 'dr_dina', platform: 'facebook', ...over });
  let w = world(); seed(w);
  w.graph = w.conv([['m3', 'cust', 'مساء الخير', 3000], ['m2', 'page', 'هنحوّل حضرتك لزميل من فريقنا يكمل معاك 🙏', 2.3 * H2 - 5000]]); w.rows.set('facebook:prev', { id: 'facebook:prev', conversation_id: 'c1', reply_platform_id: 'm2', is_page: false, status: 'replied' });
  await w.instant();
  assert.equal(w.sent.length, 1, 'the parked thread answers again'); assert.equal(w.sent[0], f.MESSAGES.welcomeDrDina); assert.equal(w.flow.get('c1').stage, 'collecting'); assert.equal(w.flow.get('c1').handoff_reason, null);
  // the SAME situation but a person typed in the thread after the hand-off → silent
  w = world(); seed(w);
  w.graph = w.conv([['m4', 'cust', 'مساء الخير', 3000], ['m3', 'page', 'أهلاً يا فندم، معاك فلانة من الاستقبال', 1 * H2], ['m2', 'page', 'هنحوّل حضرتك لزميل من فريقنا يكمل معاك 🙏', 2.3 * H2 - 5000]]); w.rows.set('facebook:prev', { id: 'facebook:prev', conversation_id: 'c1', reply_platform_id: 'm2', is_page: false, status: 'replied' });
  await w.instant(); assert.equal(w.sent.length, 0, 'staff answered after the hand-off → the bot stays out'); assert.equal(w.flow.get('c1').stage, 'handoff');
  // a bot hand-off notifies reception AND customer service
  w = world(); w.flow.set('c1', { conversation_id: 'c1', stage: 'collecting', expect: 'phone', unclear: 1, brand: 'dr_dina', platform: 'facebook' }); w.graph = w.conv([['m2', 'cust', 'تمام كده', 3000], ['m1', 'page', f.MESSAGES.reminder, 60e3]]); await w.instant();
  assert.equal(w.flow.get('c1').stage, 'handoff'); assert.deepEqual(w.roles.slice().sort(), ['customer_service', 'reception'], 'both roles notified');
  // ---- after a finished booking («ready», check 2026-12-31 M-F01): an emergency and a complaint are answered and told; a new request after > 6 h starts again as a new lead; a thank-you needs nobody
  const done = { stage: 'ready', name: 'عميل تجريبي', phone: '+201000000000', service: 'physiotherapy', preferred_time: 'بكرة', lead_id: 'lead-0' }, A = (t, c, x = {}) => f.advance({ ...done }, t, { category: c, gapMs: 5 * M, defaultService: 'physiotherapy', ...x });
  for (const staffReplied of [false, true]) { r = A('ضيق نفس شديد', 'emergency', { staffReplied }); assert.deepEqual([r.silent, r.handoff, r.alert, r.reopened, r.state.lead_id], [false, 'emergency', true, true, 'lead-0']); }
  r = A('محدش كلمني', 'complaint'); assert.deepEqual([r.handoff, r.alert, r.state.name], ['complaint', true, 'عميل تجريبي']); assert.equal(A('محدش كلمني', 'complaint', { staffReplied: true }).silent, true, 'a person is already writing in the thread');
  assert.equal(A('عايز احجز ليزر', 'general', { gapMs: 5 * H }).silent, true, 'within the same hours: staff'); assert.equal(A('شكرا', 'thanks', { gapMs: 8 * H }).silent, true); assert.equal(A('عايز احجز ليزر', 'general', { gapMs: 8 * H, staffReplied: true }).silent, true);
  r = A('عايز احجز ليزر', 'general', { gapMs: 8 * H }); assert.deepEqual([r.restarted, r.reply, r.state.stage, r.state.service, r.state.name, r.state.lead_id, r.leadNow], [true, f.MESSAGES.time, 'collecting', 'cosmetic_laser', 'عميل تجريبي', null, false]);
  const ready = (w, hours, over = {}) => w.flow.set('c1', { conversation_id: 'c1', brand: 'dr_dina', platform: 'facebook', ...done, handoff_at: new Date(Date.now() - hours * H).toISOString(), ...over });
  const thread = (w, text, hours) => { w.graph = w.conv([['m3', 'cust', text, 3000], ['m2', 'page', 'سجّلنا طلبك', hours * H + 1000]]); w.rows.set('facebook:prev', { id: 'facebook:prev', conversation_id: 'c1', reply_platform_id: 'm2', is_page: false, status: 'replied' }); };
  const row = w => w.rows.get('facebook:m3');
  w = world(); ready(w, 1); thread(w, 'ألم شديد في الصدر', 1); w.decide = { ok: true, category: 'emergency', reply: 'توجّه لأقرب طوارئ' }; await w.instant();
  assert.deepEqual([w.sent, row(w).category, row(w).alert, w.flow.get('c1').handoff_reason, w.roles.slice().sort()], [['توجّه لأقرب طوارئ'], 'emergency', true, 'emergency', ['customer_service', 'reception']]);
  for (const [c, want] of [['general', 'handoff'], ['thanks', 'thanks']]) { w = world(); ready(w, 1); thread(w, 'رسالة', 1); w.decide = { ok: true, category: c, reply: 'رد' }; await w.instant(); assert.deepEqual([w.sent.length, row(w).status, row(w).category], [0, 'skipped', want]); }
  w = world(); ready(w, 8); thread(w, 'عايز احجز ليزر', 8); w.decide = { ok: true, category: 'general', reply: 'رد' }; w.ingested = []; await w.instant(); assert.equal(w.flow.get('c1').stage, 'collecting'); assert.equal(w.flow.get('c1').lead_id, null);
  // the inbox: a message that waits for a person is under «محتاج رد» and is not called spam
  const ui = fs.readFileSync('assets/js/content/render-comments.js', 'utf8'), g = {}; new Function('g', ui.match(/function held\(m\)[\s\S]*?var MSTATUS = \{[^}]*\};/)[0] + 'g.held=held;g.mstat=mstat;')(g);
  assert.deepEqual(['handoff', 'spam', 'thanks'].map(c => g.mstat({ status: 'skipped', category: c })), ['مستنية حد من الفريق', 'سبام', 'مش محتاجة رد']); assert.equal(g.mstat({ status: 'new' }), 'مستنية رد'); assert.match(ui, /indexOf\(m\.status\) !== -1 \|\| held\(m\)\)/);
  console.log('PASS messenger hand-off reopen: unattended bot hand-offs (unclear / off-topic) reopen on a greeting, a request for a person, or a real request after 30 min; a person\'s answer, customer-asked / medical / complaint hand-offs and finished bookings stay silent; emergency breaks through; reception + customer service are notified');
})().catch(e => { console.error(e); process.exit(1); });

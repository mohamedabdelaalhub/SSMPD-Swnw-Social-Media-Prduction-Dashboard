// ci:fast
// Owner 2026-12-18 (his own test): the page had asked for a mobile number at 11:30; at 20:56 he wrote only «مساء الخير» and got «هنحوّل حضرتك لزميل من فريقنا يكمل معاك».
// Cause: the flow still waited for the phone (expect = phone) with one earlier «didn't understand» (unclear = 1); the greeting counted as the second one → hand-off «unclear».
// Fix: a greeting never counts as «didn't understand» and never hands off; after a long silence (> 6 h since the page's last message) a stale pending question is dropped and the
// reply is a fresh welcome; inside a live exchange the pending question is repeated after the welcome. Real hand-offs (human request, real unclear answers inside a live exchange) are unchanged.
// Also: the instant path sends mark_seen + typing_on right after the claim (before the model call); the poll sends typing_on just before the answer; failures never block the reply.
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), ts = require('typescript');
(async () => {
  const f = await import('../supabase/functions/meta-comments/flow.mjs');
  const H = 3600e3;
  // greetings
  for (const t of ['مساء الخير', 'مساء الخير يا فندم', 'السلام عليكم ورحمة الله وبركاته', 'صباح الخير 🌿', 'اهلا', 'أهلاً دكتورة', 'هاي', 'Hello', 'سلام', 'ازيك']) assert.equal(f.isGreeting(t), true, t);
  for (const t of ['عايز احجز', 'مساء الخير عايز اسأل عن كشف', '01012345678', 'شكرا', 'ممكن اطلب طلب', 'بكام الكشف', '']) assert.equal(f.isGreeting(t), false, t);
  // THE OWNER'S CASE: waiting for the phone, one earlier unclear, 9.5 h of silence, then «مساء الخير»
  const waiting = { stage: 'collecting', expect: 'phone', unclear: 1, service: 'checkup' };
  let r = f.advance(waiting, 'مساء الخير', { category: 'general', gapMs: 9.5 * H });
  assert.equal(r.silent, false); assert.equal(r.handoff, null, 'no hand-off'); assert.equal(r.reply, f.MESSAGES.welcome, 'fresh welcome'); assert.equal(r.state.unclear, 0); assert.equal(r.state.expect, null, 'stale question dropped'); assert.equal(r.state.service, 'checkup', 'what we know is kept');
  assert.ok(!/هنحوّل/.test(r.reply));
  // brand-specific welcome: Dr. Dina's page greets as Dr. Dina's page, Sono as the Sono center (default = Sono)
  r = f.advance(waiting, 'مساء الخير', { category: 'general', gapMs: 9.5 * H, brand: 'dr_dina' }); assert.equal(r.reply, f.MESSAGES.welcomeDrDina); assert.equal(r.reply, 'أهلاً وسهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. نقدر نساعد حضرتك إزاي؟', 'the owner-approved wording'); assert.ok(!/سونو/.test(r.reply), 'no Sono wording on the Dr. Dina page');
  r = f.advance(waiting, 'مساء الخير', { category: 'general', gapMs: 9.5 * H, brand: 'sono' }); assert.equal(r.reply, f.MESSAGES.welcome); assert.match(r.reply, /سونو/); assert.ok(!/دينا/.test(r.reply));
  // the same greeting inside a live exchange: welcome + the pending question, no unclear step
  r = f.advance({ ...waiting, unclear: 1 }, 'مساء الخير', { category: 'general', gapMs: 2 * 60e3 });
  assert.equal(r.handoff, null); assert.ok(r.reply.startsWith(f.MESSAGES.welcomeAgain) && r.reply.includes(f.MESSAGES.phone), 'welcome + the pending phone question'); assert.equal(r.state.unclear, 1, 'a greeting is not a «didn\'t understand»');
  // after the long silence a real answer is still processed normally (and the old unclear count does not count against it)
  r = f.advance({ ...waiting, unclear: 1 }, '01012345678', { category: 'general', gapMs: 10 * H }); assert.equal(r.state.phone, '+201012345678'); assert.equal(r.handoff, null);
  r = f.advance({ ...waiting, unclear: 1 }, 'تمام كده', { category: 'general', gapMs: 10 * H }); assert.equal(r.handoff, null, 'after a long silence the first off-answer is NOT the second unclear'); assert.equal(r.state.unclear, 1);
  // inside a live exchange two real non-answers still hand off (unchanged)
  r = f.advance({ ...waiting, unclear: 1 }, 'تمام كده', { category: 'general', gapMs: 60e3 }); assert.equal(r.handoff, 'unclear'); assert.equal(r.reply, f.MESSAGES.unclear2);
  // first contact keeps the old greeting + question; human request still hands off; no gap info = unchanged behaviour
  r = f.advance(null, 'مساء الخير', { category: 'general', firstContact: true }); assert.ok(r.reply.includes(f.MESSAGES.greet), 'first contact (no brand / Sono): the original greeting + question');
  r = f.advance(null, 'مساء الخير', { category: 'general', firstContact: true, brand: 'sono' }); assert.ok(r.reply.includes(f.MESSAGES.greet) && /سونو/.test(r.reply), 'first contact on the Sono page: unchanged');
  r = f.advance(null, 'مساء الخير', { category: 'general', firstContact: true, brand: 'dr_dina' }); assert.ok(r.reply.startsWith('أهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. أنا المساعد الآلي، هساعدك تحجز وزميلنا في الاستقبال هيأكد الميعاد معاك.'), 'first contact on Dr. Dina\'s page: the owner-approved wording'); assert.ok(!/سونو/.test(r.reply)); assert.ok(r.reply.includes(f.MESSAGES.phone), 'and the first question follows');
  r = f.advance(waiting, 'عايز موظف', { category: 'general', gapMs: 9 * H }); assert.equal(r.handoff, 'human');
  r = f.advance({ ...waiting, unclear: 1 }, 'تمام كده', { category: 'general' }); assert.equal(r.handoff, 'unclear', 'no gapMs: as before');
  // ---- end to end through messages.ts: the greeting is answered with the welcome, no hand-off, typing indicator sent
  const tr = file => ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  const PAGE = '111', PSID = '999', OFF = 'x';
  function world(opts = {}) {
    const w = { sent: [], actions: [], rows: new Map(), flow: new Map(), claims: new Map(), notified: [], graph: null, decideCalls: 0 };
    const match = (r, fl) => fl.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
    const builder = table => { const st = { filters: [], patch: null, upsertRows: null };
      const run = () => { if (table === 'social_messages') { if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; } if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; } return { data: [...w.rows.values()].filter(r => match(r, st.filters)), error: null }; }
        if (table === 'messenger_flow_state') { if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; } return { data: [...w.flow.values()].filter(r => match(r, st.filters)), error: null }; } return { data: [], error: null }; };
      const api = { select() { return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; }, update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); },
        maybeSingle: async () => ({ data: (run().data || [])[0] || null, error: null }), then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } }; return api; };
    const db = { from: builder, rpc: async (n, a) => { if (n === 'social_claim_message') { const t = Date.now(), p = w.claims.get(a.p_id); if (p && t - p < a.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(a.p_id, t); return { data: true, error: null }; } if (n === 'messenger_flow_notify') w.notified.push(1); return { data: n === 'ingest_lead' ? 'lead-1' : null, error: null }; } };
    const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
      gget: async () => ({ ok: true, data: { data: [w.graph] } }),
      gpostJson: async (path, token, body) => { if (body.sender_action) { w.actions.push(body.sender_action + ':' + w.sent.length); if (w.actionFail) throw new Error('boom'); return { ok: true, data: {} }; } w.sent.push(body.message.text); return { ok: true, data: { message_id: 'o' + w.sent.length } }; },
      decideReply: async () => { w.decideCalls++; w.actions.push('decide'); return { ok: true, category: 'general', reply: 'رد' }; }, clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
    for (const file of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) { vm.runInContext(tr(file), ctx, { filename: file }); const names = [...fs.readFileSync(file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx); }
    const cfg = { facebook_page_id: PAGE, instagram_business_account_id: null }, ago = ms => new Date(Date.now() - ms).toISOString();
    w.conv = (msgs) => ({ id: 'c1', link: '/x', updated_time: ago(0), messages: { data: msgs.map(([id, who, text, ms]) => ({ id, message: text, from: { id: who === 'page' ? PAGE : PSID }, created_time: ago(ms) })) } });
    w.instant = () => { const rep = { errors: [] }; return ctx.syncOneConversation(db, 'dr_dina', cfg, 'TOK', rep, true, PSID).then(() => rep); };
    w.poll = () => { const rep = { errors: [] }; return ctx.syncMessages(db, 'dr_dina', cfg, 'TOK', rep, true, false, Infinity).then(() => rep); };
    return w;
  }
  // the owner's thread: page asked for the phone 9.5 h ago, state waiting for it with unclear = 1; now «مساء الخير»
  let w = world(); w.flow.set('c1', { conversation_id: 'c1', stage: 'collecting', expect: 'phone', unclear: 1, service: 'checkup', brand: 'dr_dina', platform: 'facebook' });
  w.graph = w.conv([['m2', 'cust', 'مساء الخير', 3000], ['m1', 'page', f.MESSAGES.reminder, 9.5 * H]]);
  await w.instant();
  assert.equal(w.sent.length, 1); assert.equal(w.sent[0], f.MESSAGES.welcomeDrDina, 'instant on the Dr. Dina page: Dr. Dina welcome, not the hand-off'); assert.equal(w.flow.get('c1').stage, 'collecting'); assert.equal(w.flow.get('c1').handoff_reason, null); assert.equal(w.notified.length, 0, 'staff not pinged');
  assert.deepEqual(w.actions.slice(0, 3), ['mark_seen:0', 'typing_on:0', 'decide'], 'instant: mark_seen + typing_on right after the claim, BEFORE the model call'); assert.equal(w.actions.filter(a => a.startsWith('typing_on')).length, 1);
  // a failing typing call never blocks the answer
  w = world(); w.actionFail = true; w.graph = w.conv([['m2', 'cust', 'عايز احجز', 3000]]); await w.instant(); assert.equal(w.sent.length, 1, 'answer sent although the typing indicator failed');
  // poll path: typing_on just before the answer, no mark_seen
  w = world(); w.graph = w.conv([['m2', 'cust', 'عايز احجز', 3000]]); await w.poll(); assert.equal(w.sent.length, 1); assert.deepEqual(w.actions, ['decide', 'typing_on:0'], 'poll: typing_on after the decision, right before the answer');
  // Instagram / silent hand-off: no typing indicator when nothing is sent
  w = world(); w.flow.set('c1', { conversation_id: 'c1', stage: 'handoff', handoff_reason: 'human', brand: 'dr_dina', platform: 'facebook' }); w.graph = w.conv([['m2', 'cust', 'مساء الخير', 3000]]); await w.instant(); assert.equal(w.sent.length, 0, 'staff-owned hand-off stays silent'); assert.ok(!w.actions.some(a => a.startsWith('typing_on')) || w.actions.indexOf('decide') > w.actions.indexOf('typing_on:0'), 'typing only ahead of a reply');
  // source pins
  const ms = fs.readFileSync('supabase/functions/meta-comments/messages.ts', 'utf8');
  assert.match(ms, /sender_action: action/); assert.match(ms, /if \(strictClaim && platform === "messenger"[^\n]*mark_seen[^\n]*typing_on/); assert.match(ms, /gapMs/);
  console.log('PASS messenger fresh start: greeting / long silence no longer hands off, pending question repeated inside a live exchange, real hand-offs unchanged; instant mark_seen + typing_on after the claim, poll typing_on before the answer, failures never block');
})().catch(e => { console.error(e); process.exit(1); });

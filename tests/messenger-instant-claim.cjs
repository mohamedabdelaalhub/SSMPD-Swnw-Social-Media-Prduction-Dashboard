// ci:fast
// Instant Messenger path (messages.ts syncOneConversation) next to the poll (syncMessages): one message is answered ONCE, whatever arrives first, in whatever order, concurrently
// or replayed — and the same rules apply (24h window, scope guard + hand-off, booking flow). Real messages.ts + flow.mjs + scope-guard.mjs, Graph / DB / AI stubbed.
const assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm'), ts = require('typescript');
const tr = (f) => ts.transpileModule(fs.readFileSync(f, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
const PAGE = 'PAGE', PSID = 'U1', OFF = 'أهلاً بحضرتك، الصفحة دي مخصصة للحجز والاستفسارات الطبية فقط.';
function world({ claimRpc = 'ok', decide } = {}) {
  const w = { gets: [], sent: [], rows: new Map(), flow: new Map(), claims: new Map(), notified: [], graph: null, decideCalls: 0, claimRpc };
  const match = (r, f) => f.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
  const builder = (table) => {
    const st = { filters: [], patch: null, upsertRows: null, opts: null, sel: false };
    const run = () => {
      if (table === 'social_messages') {
        if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; }
        if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; }
        return { data: [...w.rows.values()].filter((r) => match(r, st.filters)), error: null };
      }
      if (table === 'messenger_flow_state') {
        if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; }
        return { data: [...w.flow.values()].filter((r) => match(r, st.filters)), error: null };
      }
      return { data: [], error: null }; // messenger_referrals, meta_ads_daily, leads …
    };
    const api = { select() { st.sel = true; return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; },
      update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); },
      maybeSingle: async () => { const r = run(); return { data: (r.data || [])[0] || null, error: null }; }, then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } };
    return api;
  };
  const db = { from: builder, rpc: async (name, args) => {
    if (name === 'social_claim_message') {
      if (w.claimRpc === 'missing') return { data: null, error: { message: 'function public.social_claim_message does not exist' } };
      const t = Date.now(), prev = w.claims.get(args.p_id); if (prev && t - prev < args.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(args.p_id, t); return { data: true, error: null };
    }
    if (name === 'messenger_flow_notify') { w.notified.push(args.p_message.slice(0, 60)); return { data: null, error: null }; }
    if (name === 'ingest_lead') return { data: 'lead-1', error: null };
    return { data: null, error: null };
  } };
  const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
    gget: async (path, params) => { w.gets.push({ path, params }); if (params.folder) { if (w.folderErr === params.folder) return { ok: false, data: {}, error: 'folder boom' }; return { ok: true, data: { data: (w.folders && w.folders[params.folder]) || [] } }; } if (w.thread && path === w.thread.id) return { ok: true, data: w.thread }; if (w.graph === 'error') return { ok: false, data: {}, error: 'Graph boom' }; if (w.graph === 'none') return { ok: true, data: { data: [] } }; return { ok: true, data: { data: [w.graph] } }; },
    gpostJson: async (path, token, body) => { w.sent.push(body.message.text); return { ok: true, data: { message_id: 'out' + w.sent.length } }; },
    decideReply: async (i) => { w.decideCalls++; await new Promise((r) => setTimeout(r, 15)); return decide ? decide(i) : { ok: true, category: 'general', reply: 'أهلاً بحضرتك، الكشف بيتحدد بعد الحجز' }; },
    clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
  for (const f of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) {
    vm.runInContext(tr(f), ctx, { filename: f });
    const names = [...fs.readFileSync(f, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map((m) => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx);
  }
  const cfg = { facebook_page_id: PAGE, instagram_business_account_id: null };
  w.conv = (text, ageMs = 5000, id = 'm1') => ({ id: 'c1', link: '/x', updated_time: new Date().toISOString(), messages: { data: [{ id, message: text, from: { id: PSID }, created_time: new Date(Date.now() - ageMs).toISOString() }] } });
  w.instant = (report = { errors: [] }) => ctx.syncOneConversation(db, 'dr_dina', cfg, 'TOK', report, true, PSID).then(() => report);
  w.poll = (report = { errors: [] }) => ctx.syncMessages(db, 'dr_dina', cfg, 'TOK', report, true, false, Infinity).then(() => report);
  return w;
}
(async () => {
  // 1) instant: one message → one reply, row marked replied, the claim is held
  let w = world(); w.graph = w.conv('عايز احجز');
  let r = await w.instant(); assert.equal(w.sent.length, 1, 'answered once'); assert.equal(w.rows.get('facebook:m1').status, 'replied'); assert.equal(r.instant, 1); assert.equal(w.claims.has('facebook:m1'), true);
  // 2) replay of the SAME event (Meta retries / duplicate delivery), Graph not yet showing our reply → no second answer
  await w.instant(); await w.instant(); assert.equal(w.sent.length, 1, 'replay: still one answer'); assert.equal(w.decideCalls, 1, 'and no second AI call');
  // 3) the cron poll right after the instant path finds nothing to answer
  await w.poll(); assert.equal(w.sent.length, 1, 'poll after instant: nothing new'); assert.equal(w.decideCalls, 1);
  // 4) poll FIRST, then the webhook event for the same message → still once
  w = world(); w.graph = w.conv('الكشف بكام'); await w.poll(); await w.instant(); assert.equal(w.sent.length, 1, 'poll first, instant second: once');
  // 5) CONCURRENT: the webhook and the poll (and a duplicate webhook) see the message at the same moment → exactly one answer
  w = world(); w.graph = w.conv('عايز احجز'); const reps = [{ errors: [] }, { errors: [] }, { errors: [] }];
  await Promise.all([w.instant(reps[0]), w.poll(reps[1]), w.instant(reps[2])]); assert.equal(w.sent.length, 1, 'concurrent paths: exactly ONE answer, got ' + w.sent.length);
  assert.ok(reps.reduce((a, x) => a + (x.claimSkipped || 0), 0) >= 1, 'the losers were stopped by the claim');
  // 6) fail CLOSED / OPEN when the claim function is missing: instant never answers; the poll behaves as before the instant path existed
  w = world({ claimRpc: 'missing' }); w.graph = w.conv('عايز احجز'); r = await w.instant(); assert.equal(w.sent.length, 0, 'instant without a claim function: silent'); assert.match(r.errors.join(' '), /claim unavailable/);
  await w.poll(); assert.equal(w.sent.length, 1, 'poll without a claim function: unchanged behaviour (fail open)');
  // 7) 24h window: an old message is expired, never answered
  w = world(); w.graph = w.conv('عايز احجز', 25 * 3600e3); await w.instant(); assert.equal(w.sent.length, 0); assert.equal(w.rows.get('facebook:m1').status, 'expired');
  // 8) the page's own last message after the customer's → nothing waiting
  w = world(); w.graph = { id: 'c1', link: '/x', messages: { data: [{ id: 'm2', message: 'رد الصفحة', from: { id: PAGE }, created_time: new Date().toISOString() }, { id: 'm1', message: 'سؤال', from: { id: PSID }, created_time: new Date(Date.now() - 60000).toISOString() }] } };
  await w.instant(); assert.equal(w.sent.length, 0, 'already answered by someone (staff / agent): no second reply'); assert.equal(w.rows.get('facebook:m1').status, 'replied');
  // 9) Graph error / no conversation → nothing sent, error recorded for the rate-limit handler
  w = world(); w.graph = 'error'; r = await w.instant(); assert.equal(w.sent.length, 0); assert.equal(r.instantGraphError, 'Graph boom'); w.graph = 'none'; await w.instant(); assert.equal(w.sent.length, 0);
  // 10) scope guard (#1547) on the instant path: personal message → ONE neutral line + hand-off; the next message in the thread is silent; staff notified once
  w = world({ decide: () => ({ ok: true, category: 'off_topic', reply: OFF }) }); w.graph = w.conv('قوليلي انك بتحبيني', 5000, 'm1'); await w.instant();
  assert.equal(w.sent.length, 1); assert.match(w.sent[0], /الصفحة دي مخصصة للحجز/); assert.equal(w.flow.get('c1').stage, 'handoff'); assert.equal(w.flow.get('c1').handoff_reason, 'off_topic'); assert.equal(w.notified.length, 2, 'reception + customer service notified once each');
  w.graph = w.conv('ردي عليا', 4000, 'm2'); await w.instant(); await w.poll(); assert.equal(w.sent.length, 1, 'thread handed over: the bot stays silent on instant AND poll'); assert.equal(w.notified.length, 2);
  // 10b) REOPEN (owner 2026-12-18, the exact test sequence): off-topic line → hand-off; «ممكن اطلب طلب» twice afterwards is STORED and ANSWERED (instant and poll), staff notified once at the hand-off
  w = world({ decide: () => ({ ok: true, category: w.cat || 'off_topic', reply: w.cat === 'general' ? 'أهلاً بحضرتك' : OFF }) }); w.graph = w.conv('قوليلي بحبك', 5000, 'm1'); await w.instant();
  assert.equal(w.flow.get('c1').stage, 'handoff'); const sent0 = w.sent.length; w.cat = 'general';
  w.graph = w.conv('ممكن اطلب طلب', 4000, 'm2'); await w.instant(); assert.equal(w.sent.length, sent0 + 1, 'the booking request after the off-topic hand-off is answered'); assert.ok(w.rows.has('facebook:m2'), 'and stored'); assert.notEqual(w.flow.get('c1').stage, 'handoff', 'conversation reopened');
  w.graph = w.conv('ممكن اطلب طلب', 3000, 'm3'); await w.poll(); assert.equal(w.sent.length, sent0 + 2, 'the second one too (poll path)'); assert.ok(w.rows.has('facebook:m3'));
  w.cat = 'off_topic'; w.graph = w.conv('ردي عليا', 2000, 'm4'); await w.instant(); assert.equal(w.sent.length, sent0 + 3, 'a new off-topic line after the reopen: the ONE neutral line again (new hand-off)'); assert.match(w.sent[w.sent.length - 1], /الصفحة دي مخصصة للحجز/);
  w.graph = w.conv('احكيلي نكتة', 1000, 'm5'); await w.instant(); await w.poll(); assert.equal(w.sent.length, sent0 + 3, 'and then silent again');
  // 10c) FRESH THREADS (owner 2026-12-18): the poll's default list does NOT contain the owner's thread (Meta moved it to another folder after our reply). The cheap per-folder discovery finds it
  //      (updated in the last 25 h, newer than what we stored), reads it by id, stores the message and answers it ONCE; a second run does not read it again; old / already-stored threads are not read.
  w = world(); w.graph = 'none'; const upd = (ms) => new Date(Date.now() - ms).toISOString();
  w.thread = { id: 't_9', link: '/y', updated_time: upd(3000), messages: { data: [{ id: 'f2', message: 'ممكن اطلب طلب', from: { id: PSID }, created_time: upd(3000) }, { id: 'f1', message: 'رد الصفحة', from: { id: PAGE }, created_time: upd(600000) }] } };
  w.folders = { inbox: [], other: [], page_done: [{ id: 't_9', updated_time: w.thread.updated_time }, { id: 't_old', updated_time: upd(30 * 3600e3) }] };
  w.rows.set('facebook:f1', { id: 'facebook:f1', conversation_id: 't_9', sent_at: w.thread.messages.data[1].created_time, is_page: true, status: 'replied' });
  r = await w.poll(); assert.ok(w.rows.has('facebook:f2'), 'the thread from another folder is stored'); assert.equal(w.sent.length, 1, 'and answered once'); assert.equal(r.freshThreads, 1);
  assert.ok(!w.gets.some((g) => g.path === 't_old'), 'a thread older than 25 h is not read'); assert.deepEqual([...new Set(w.gets.filter((g) => g.params.folder).map((g) => g.params.folder))], ['inbox', 'other', 'page_done'], 'every folder asked');
  const before = w.gets.length; r = await w.poll(); assert.equal(w.sent.length, 1, 'second run: no second answer'); assert.ok(!w.gets.slice(before).some((g) => g.path === 't_9'), 'second run: the stored thread is not read again (cheap steady state)');
  w.folderErr = 'other'; r = await w.poll(); assert.match(r.errors.join(' '), /fresh threads \(other\): folder boom/, 'a failing folder is reported, the others still run');
  // the instant path reads up to 5 threads of the customer, not only the newest
  assert.match(fs.readFileSync('supabase/functions/meta-comments/messages.ts', 'utf8'), /user_id: String\(psid\)[^\n]*limit: "5"/, 'instant: all (up to 5) threads of the user');
  // 11) booking flow on the instant path (same flow as the poll): a booking message gets the flow question, once
  w = world(); w.graph = w.conv('عايز احجز علاج طبيعي'); await w.instant(); await w.instant(); assert.equal(w.sent.length, 1); assert.ok(w.sent[0].length > 5);
  // 12) wiring in index.ts: switch, cooldown, agent hand-over, autopilot setting, rate-limit → cooldown, cron-only action, nothing returned from the message
  const idx = fs.readFileSync('supabase/functions/meta-comments/index.ts', 'utf8');
  assert.match(idx, /import \{ instantAllowed \} from "\.\.\/_shared\/instant-messenger\.ts";/);
  assert.match(idx, /async function instantMessage\(db: any, body: any\) \{[\s\S]*?instantAllowed\(Deno\.env\.get\("META_INSTANT_REPLIES"\), Deno\.env\.get\("META_INSTANT_PSIDS"\), psid\)[\s\S]*?cooldownUntil\(db, brand\)[\s\S]*?messagesAutopilot\(auto\.messages, agent, brand\)[\s\S]*?syncOneConversation\(db, brand, cfg, token, report, true, psid, platform\)[\s\S]*?isMetaRateLimit\(report\.instantGraphError\)[\s\S]*?setCooldown/);
  const cronPart = idx.slice(idx.indexOf('if (!isCron) {')); assert.ok(cronPart.indexOf('action === "instant_message"') > cronPart.indexOf('return reply({ ok: true, ...report });'), 'instant_message is reachable only past the staff branch (cron secret)');
  assert.ok(!/message: decision|text: .*message/.test(idx.slice(idx.indexOf('async function instantMessage'), idx.indexOf('async function autopilotSettings'))), 'the instant answer returns counts only');
  console.log('PASS messenger instant claim: one answer for instant / poll / concurrent / replay, claim fail-closed (instant) and fail-open (poll), 24h window, already-answered, Graph error, scope guard + hand-off silence, booking flow, index wiring');
})().catch((e) => { console.error(e); process.exit(1); });

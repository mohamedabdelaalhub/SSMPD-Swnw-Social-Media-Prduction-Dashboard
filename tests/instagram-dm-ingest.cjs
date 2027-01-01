// ci:fast
// Owner 2026-12-18: Instagram DMs on the Sono account were never read (page-id conversations list times out at Meta; webhook ignored object "instagram"). Instant path for Instagram lists threads
// through the Instagram account id, reads messages per thread, stores rows as platform "instagram" and answers through the same flow; the poll asks the Instagram-account list first.
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), ts = require('typescript');
(async () => {
  const tr = file => ts.transpileModule(fs.readFileSync(file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, ''), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  const PAGE = 'PAGE', PSID = '999', OFF = 'x';
  function world(brand = 'sono') {
    const w = { roles: [], sent: [], actions: [], rows: new Map(), flow: new Map(), claims: new Map(), notified: [], gets: [], leads: [], refs: null, graph: null, decideCalls: 0 };
    const match = (r, fl) => fl.every(([k, v, op]) => (op === 'in' ? v.includes(r[k]) : r[k] === v));
    const builder = table => { const st = { filters: [], patch: null, upsertRows: null };
      const run = () => { if (table === 'social_messages') { if (st.upsertRows) { for (const r of st.upsertRows) if (!w.rows.has(r.id)) w.rows.set(r.id, { ...r }); return { error: null }; } if (st.patch) { for (const r of w.rows.values()) if (match(r, st.filters)) Object.assign(r, st.patch); return { error: null }; } return { data: [...w.rows.values()].filter(r => match(r, st.filters)), error: null }; }
        if (table === 'messenger_flow_state') { if (st.upsertRows) { w.flow.set(st.upsertRows.conversation_id, { ...st.upsertRows }); return { error: null }; } return { data: [...w.flow.values()].filter(r => match(r, st.filters)), error: null }; } if (table === 'meta_brand_config') return { data: [{ facebook_page_id: 'SONOPAGE' }], error: null }; if (table === 'messenger_referrals') return { data: w.refs || [], error: null }; return { data: [], error: null }; };
      const api = { select() { return api; }, gt() { return api; }, eq(k, v) { st.filters.push([k, v, 'eq']); return api; }, in(k, v) { st.filters.push([k, v, 'in']); return api; }, limit() { return api; }, order() { return api; }, update(p) { st.patch = p; return api; }, upsert(rows) { st.upsertRows = rows; return Promise.resolve(run()); },
        maybeSingle: async () => ({ data: (run().data || [])[0] || null, error: null }), then(ok, bad) { return Promise.resolve(run()).then(ok, bad); } }; return api; };
    const db = { from: builder, rpc: async (n, a) => { if (n === 'social_claim_message') { const t = Date.now(), p = w.claims.get(a.p_id); if (p && t - p < a.p_ttl_seconds * 1000) return { data: false, error: null }; w.claims.set(a.p_id, t); return { data: true, error: null }; } if (n === 'messenger_flow_notify') { w.notified.push(a.p_message); w.roles.push(a.p_role || 'reception'); } if (n === 'ingest_lead') w.leads.push(a); return { data: n === 'ingest_lead' ? 'lead-1' : null, error: null }; } };
    const ctx = vm.createContext({ console, Date, JSON, String, Number, Set, Map, Promise, Math, URL, Array, Object, RegExp, Intl,
      gget: async (path) => { w.gets.push(path); if (/\/messages$/.test(path)) return { ok: true, data: { data: w.graph.messages.data } }; if (w.listFail && /^PAGE\//.test(path)) return { ok: false, error: 'Graph timeout' }; return { ok: true, data: { data: [{ id: w.graph.id, updated_time: w.graph.updated_time }] } }; },
      gpostJson: async (path, token, body) => { if (body.sender_action) { w.actions.push(body.sender_action + ':' + w.sent.length); if (w.actionFail) throw new Error('boom'); return { ok: true, data: {} }; } w.sent.push(body.message.text); return { ok: true, data: { message_id: 'o' + w.sent.length } }; },
      decideReply: async () => { w.decideCalls++; w.actions.push('decide'); return { ok: true, category: 'general', reply: 'رد' }; }, clinicInfo: async () => '', reviewHandoffs: async () => {}, isCoolingDown: async () => false, startCooldown: async () => {} });
    for (const file of ['supabase/functions/meta-comments/scope-guard.mjs', 'supabase/functions/meta-comments/brand-voice.mjs', 'supabase/functions/meta-comments/flow.mjs', 'supabase/functions/meta-comments/messages.ts']) { vm.runInContext(tr(file), ctx, { filename: file }); const names = [...fs.readFileSync(file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]); if (names.length) vm.runInContext('Object.assign(globalThis,{' + names.join(',') + '})', ctx); }
    const cfg = { facebook_page_id: PAGE, instagram_business_account_id: 'IG1' }, ago = ms => new Date(Date.now() - ms).toISOString();
    w.conv = (msgs) => ({ id: 'c1', link: '/x', updated_time: ago(0), messages: { data: msgs.map(([id, who, text, ms]) => ({ id, message: text, from: { id: who === 'page' ? 'IG1' : PSID }, created_time: ago(ms) })) } });
    w.instant = () => { const rep = { errors: [] }; return ctx.syncOneConversation(db, brand, cfg, 'TOK', rep, true, PSID, 'instagram').then(() => rep); };
    w.poll = () => { const rep = { errors: [] }; return ctx.syncMessages(db, brand, cfg, 'TOK', rep, true, false, Infinity).then(() => rep); };
    return w;
  }

  const H = 3600e3, iso = ms => new Date(Date.now() - ms).toISOString();
  const seed = (w, rows) => { for (const [id, who, text, ms] of rows) w.rows.set('instagram:' + id, { id: 'instagram:' + id, platform: 'instagram', brand: 'sono', conversation_id: 'instagram:IG1:999', sender_id: who === 'page' ? 'IG1' : '999', is_page: who === 'page', message: text, sent_at: iso(ms), status: who === 'page' ? 'replied' : 'new' }); };
  // instant: the thread is rebuilt from the rows the webhook stored — NO Graph read — and answered
  let w = world('sono'); seed(w, [['p0', 'page', 'x', 5 * H], ['m1', 'cust', 'عايز اعرف مواعيدكم', 1500]]); await w.instant();
  assert.equal(w.gets.length, 0, 'no Graph call for Instagram'); assert.equal(w.sent.length, 1, 'answered'); assert.equal(w.rows.get('instagram:m1').status, 'replied');
  // poll: stored 'new' Instagram threads are answered even when Meta's list is dead
  w = world('sono'); w.listFail = true; w.graph = { id: 'x', updated_time: iso(0), messages: { data: [] } }; seed(w, [['p0', 'page', 'x', 5 * H], ['m1', 'cust', 'عايز اعرف مواعيدكم', 1500]]); const rep = await w.poll();
  assert.ok(!w.gets.some(p => /^IG1\//.test(p) || /instagram/.test(p)), 'the poll makes NO Instagram Graph call (switch META_IG_GRAPH_POLL is off)');
  assert.equal(w.sent.length, 1, 'the poll answers the stored Instagram DM'); assert.ok(!(rep.errors || []).some(e => /stored instagram threw/.test(e)), 'no throw');
  // a staff reply typed in Instagram (echo stored as page message) keeps the bot out
  w = world('sono'); seed(w, [['p0', 'page', 'x', 5 * H], ['m1', 'cust', 'عايز اعرف مواعيدكم', 3000], ['s1', 'page', 'اهلا بحضرتك من الاستقبال', 1000]]); await w.instant(); assert.equal(w.sent.length, 0, 'already answered by a person → silent');
  console.log('PASS instagram DM ingest: threads rebuilt from webhook-stored rows (no Graph), answered by instant + poll, staff echo keeps the bot out');
})().catch(e => { console.error(e); process.exit(1); });

// ci:fast
// Scope guard of the automatic replies (owner 2026-12-17: a flirty / «بحبك» style answer went out on Dr. Dina's Messenger):
//  - personal / romantic / off-topic → ONE fixed neutral line, then the thread is a hand-off (bot silent) and staff are notified; comments are ignored;
//  - «thanks» is answered from fixed lines only; any reply with affection words / hearts is replaced by the neutral line; sensitive categories keep their templates;
//  - the model's own «off_topic» category and the local romantic-text check both work; WhatsApp rules are untouched.
const assert = require('node:assert/strict'), fs = require('node:fs'), vm = require('node:vm'), ts = require('typescript');
function load(files, extra = {}) {
  const context = vm.createContext({ console, Response, Request, URL, AbortSignal, TextEncoder, crypto: globalThis.crypto, ...extra });
  for (const file of files) {
    const source = fs.readFileSync('supabase/functions/' + file, 'utf8').replace(/^import .*;\n/gm, '').replace(/^export /gm, '');
    const result = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None, ignoreDeprecations: '6.0' }, reportDiagnostics: true });
    assert.equal(result.diagnostics.filter(d => d.category === ts.DiagnosticCategory.Error).length, 0, file);
    vm.runInContext(result.outputText, context, { filename: file });
    const names = [...fs.readFileSync('supabase/functions/' + file, 'utf8').matchAll(/export (?:async )?(?:function|const) (\w+)/g)].map(m => m[1]);
    if (names.length) vm.runInContext('Object.assign(globalThis, {' + names.join(',') + '})', context);
  }
  return context;
}
const EMOJI_OR_HEART = /[\u2764\u2665\u{1F300}-\u{1FAFF}\u{1F900}-\u{1F9FF}]/u;
(async () => {
  const g = load(['meta-comments/scope-guard.mjs']);
  // the fixed lines are clean
  assert.ok(!g.hasAffection(g.OFF_TOPIC_LINE) && !EMOJI_OR_HEART.test(g.OFF_TOPIC_LINE), 'neutral line: no affection, no emoji');
  assert.match(g.OFF_TOPIC_LINE, /الصفحة دي مخصصة للحجز والاستفسارات الطبية/); assert.match(g.OFF_TOPIC_LINE, /wa\.me\/201010686264/);
  for (const l of g.THANKS_LINES) assert.ok(!g.hasAffection(l) && !EMOJI_OR_HEART.test(l), 'thanks line clean: ' + l);
  assert.equal(g.thanksLine('x'), g.thanksLine('x'), 'deterministic'); assert.ok(g.THANKS_LINES.includes(g.thanksLine('seed')));
  // input check: strong personal signals only
  for (const t of ['قوليلي انك بتحبيني', 'بحبك يا دكتورة', 'أحبك', 'وحشتيني', 'تتجوزيني؟', 'ردي عليا ❤️', '😘']) assert.equal(g.looksRomantic(t), true, 'romantic: ' + t);
  for (const t of ['شكرا يا حبيبتي ربنا يكرمك', 'عايز أحجز كشف مخ وأعصاب', 'الكشف بكام؟', 'ربنا يحبك ويحفظك', 'العنوان فين']) assert.equal(g.looksRomantic(t), false, 'normal: ' + t);
  // output filter
  for (const t of ['وانا كمان بحبك', 'يا حبيبي ❤️', 'أهلاً يا قلبي', '🥰', 'بوسة']) assert.equal(g.hasAffection(t), true, 'affection: ' + t);
  for (const t of ['أهلاً بحضرتك، الكشف بيتحدد بعد الحجز', 'سلامتك أهم حاجة 🙏', 'نتمنى لك الشفاء 🌷']) assert.equal(g.hasAffection(t), false, 'clean: ' + t);

  // decideReply with a stubbed model
  let model = { category: 'general', reply: 'رد تجريبي', specialty: '' };
  const ai = load(['meta-comments/clinic-facts.ts', 'meta-comments/clinic-catalog.ts', 'whatsapp-webhook/reply-rules.ts', '_shared/llm.ts', 'meta-comments/scope-guard.mjs', 'meta-comments/brand-voice.mjs', 'meta-comments/ai.ts'], {
    Deno: { env: { get: (n) => (/^(ANTHROPIC|AI_)/.test(n) ? undefined : 'test-key-not-a-real-secret') } },
    fetch: async (url) => { if (String(url).includes('published.json')) return Response.json({ content: { doctor: [], specialty: [], service: [] } }); return Response.json({ output_text: JSON.stringify(model) }); },
  });
  const ask = async (m, text, channel = 'message') => { model = m; return ai.decideReply({ brand: 'dr_dina', channel, text, clinicInfo: 'x' }); };
  // 1) the incident: «say you love me» → the model calls it general/thanks and writes a warm answer → neutral line only
  let r = await ask({ category: 'general', reply: 'وانا كمان بحبك ❤️', specialty: '' }, 'قوليلي انك بتحبيني');
  assert.equal(r.ok, true); assert.equal(r.category, 'off_topic'); assert.equal(r.reply, g.OFF_TOPIC_LINE);
  r = await ask({ category: 'thanks', reply: 'يا حبيبي 😍', specialty: '' }, 'بحبك'); assert.equal(r.category, 'off_topic'); assert.equal(r.reply, g.OFF_TOPIC_LINE);
  r = await ask({ category: 'spam', reply: '', specialty: '' }, 'بحبك'); assert.equal(r.category, 'off_topic', 'romantic text beats «spam» so the thread is handed over, not silently skipped');
  // 2) the model itself says off_topic (jokes, role-play, insults)
  r = await ask({ category: 'off_topic', reply: 'هههه', specialty: '' }, 'احكيلي نكتة'); assert.equal(r.category, 'off_topic'); assert.equal(r.reply, g.OFF_TOPIC_LINE);
  // 3) comments: off-topic is ignored (empty reply), never answered in public
  r = await ask({ category: 'thanks', reply: 'ردي عليا ❤️', specialty: '' }, 'بحبك يا دكتورة', 'comment'); assert.equal(r.category, 'off_topic'); assert.equal(r.reply, '');
  // 4) the output filter: a normal question whose answer carries affection is replaced
  r = await ask({ category: 'general', reply: 'أهلاً يا قلبي، الكشف بعد الحجز', specialty: '' }, 'الكشف بكام'); assert.equal(r.category, 'off_topic'); assert.equal(r.reply, g.OFF_TOPIC_LINE, 'affection in OUR text never goes out');
  // 5) thanks → fixed line (the model's text is ignored), no hearts
  r = await ask({ category: 'thanks', reply: 'ميرسي ليك جدا يا غالي 💕', specialty: '' }, 'شكرا يا دكتورة'); assert.equal(r.category, 'thanks');
  assert.ok(g.THANKS_LINES.some(l => r.reply.startsWith(l)), 'fixed thanks line: ' + r.reply); assert.ok(!/💕|غالي/.test(r.reply));
  // 6) a normal booking question is untouched
  r = await ask({ category: 'general', reply: 'الحجز بيتم بالتليفون أو الواتساب', specialty: '' }, 'عايز احجز'); assert.equal(r.category, 'general'); assert.match(r.reply, /الحجز بيتم بالتليفون/);
  // 7) sensitive categories keep their fixed templates even when the text is personal
  r = await ask({ category: 'complaint', reply: '', specialty: '' }, 'بحبك بس الدكتور اهمل'); assert.equal(r.category, 'complaint'); assert.match(r.reply, /نعتذر جدًا/);
  r = await ask({ category: 'emergency', reply: '', specialty: '' }, 'ضيق نفس ❤️'); assert.equal(r.category, 'emergency');
  // 8) WhatsApp is not touched by this guard (its own rules)
  r = await ask({ category: 'general', reply: 'تحت أمرك', specialty: '' }, 'بحبك', 'whatsapp'); assert.equal(r.category, 'general'); assert.match(r.reply, /تحت أمرك/);

  // the booking flow: one neutral line, then silent + hand-off reason
  const f = load(['meta-comments/scope-guard.mjs', 'meta-comments/flow.mjs']);
  const a1 = f.advance(null, 'قوليلي انك بتحبيني', { category: 'off_topic', firstContact: true, seed: 'c1' });
  assert.equal(a1.handoff, 'off_topic'); assert.equal(a1.reply, g.OFF_TOPIC_LINE); assert.equal(a1.state.stage, 'handoff'); assert.equal(a1.alert, false);
  const a2 = f.advance(a1.state, 'ردي عليا', { category: 'off_topic' }); assert.equal(a2.silent, true); assert.equal(a2.reply, null, 'no second line in the same thread');
  // REOPEN (owner 2026-12-18): a real request after an off-topic hand-off is answered normally; more off-topic / thanks / spam stays silent
  const a3 = f.advance(a1.state, 'عايز احجز', { category: 'general' }); assert.equal(a3.silent, false, 'a real request reopens an off-topic hand-off'); assert(a3.reply, 'and is answered'); assert.equal(a3.reopened, true); assert.notEqual(a3.state.stage, 'handoff');
  for (const c of ['off_topic', 'thanks', 'spam']) assert.equal(f.advance(a1.state, 'xx', { category: c }).silent, true, 'still silent for ' + c);
  // the owner's exact test sequence on dr_dina: general → greeting + mobile question → off-topic line → hand-off → «ممكن اطلب طلب» (twice) must be answered
  let q = f.advance(null, 'عايز اسأل', { category: 'general', firstContact: true, seed: 't1' }); assert(q.reply && /موبايل/.test(q.reply), 'greeting + mobile');
  q = f.advance(q.state, 'قوليلي بحبك', { category: 'off_topic' }); assert.equal(q.reply, g.OFF_TOPIC_LINE); assert.equal(q.state.stage, 'handoff');
  q = f.advance(q.state, 'ممكن اطلب طلب', { category: 'general' }); assert.equal(q.silent, false, 'the booking request after the off-topic line is not ignored'); assert(q.reply, 'a reply goes out'); assert.equal(q.reopened, true);
  q = f.advance(q.state, 'ممكن اطلب طلب', { category: 'general' }); assert.equal(q.silent, false, 'and the next one too'); assert(q.reply);
  // other hand-offs stay owned by staff; an emergency breaks through any hand-off, and a finished booking too (check 2026-12-31: it was swallowed with no reply and no alert)
  for (const reason of ['human', 'medical', 'complaint', 'unclear']) assert.equal(f.advance({ stage: 'handoff', handoff_reason: reason }, 'عايز احجز', { category: 'general' }).silent, true, 'staff-owned hand-off (' + reason + ') stays silent');
  const em = f.advance({ stage: 'handoff', handoff_reason: 'medical' }, 'ضيق نفس شديد', { category: 'emergency' }); assert.equal(em.silent, false); assert.equal(em.handoff, 'emergency'); assert.equal(em.alert, true);
  const er = f.advance({ stage: 'ready' }, 'ضيق نفس', { category: 'emergency' }); assert.deepEqual([er.silent, er.handoff, er.alert], [false, 'emergency', true]); assert.equal(f.advance({ stage: 'ready' }, 'تمام', { category: 'general' }).silent, true, 'a finished booking stays silent for the rest (staff have the lead)');
  const hu = f.advance(a1.state, 'عايز موظف', { category: 'general' }); assert.equal(hu.handoff, 'human', 'asking for a person after the off-topic line hands over to staff');
  const a4 = f.advance(null, 'عايز موظف', { category: 'off_topic' }); assert.equal(a4.handoff, 'human', 'a request for a person still wins');
  // messages.ts sends the flow reply and notifies staff on any hand-off (unchanged path)
  const ms = fs.readFileSync('supabase/functions/meta-comments/messages.ts', 'utf8');
  assert.match(ms, /else if \(flow\.handoff\) \{\s*\n\s*await db\.rpc\("messenger_flow_notify"/); assert.match(ms, /text: decision\.reply/);
  console.log('PASS meta-comments scope guard: romantic/off-topic → one neutral line + hand-off + silence, thanks fixed lines, affection filter, comments ignored, sensitive templates kept, WhatsApp untouched');
})().catch(e => { console.error(e); process.exit(1); });

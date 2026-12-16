// ci:fast
// Stubbed test (agent_owns, migration 20261209100000): when the WhatsApp agent owns a page, syncMessages still syncs the inbox but
// sends NO automatic reply and NO flow reminder for that page; when it doesn't, the dashboard path runs exactly as before.
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs"), path = require("node:path"), os = require("node:os");
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "mcao-"));
const out = path.join(dir, "messages.cjs"), stub = path.join(dir, "supabase-stub.cjs");
fs.writeFileSync(stub, "exports.createClient = () => ({});");
require('./helpers/esbuild.cjs')(["supabase/functions/meta-comments/messages.ts", "--bundle", "--platform=node", "--external:npm:*", "--format=cjs", "--log-level=error", `--outfile=${out}`], { stdio: "inherit" });
const Module = require("node:module"), orig = Module._resolveFilename;
Module._resolveFilename = function (req, ...rest) { return String(req).startsWith("npm:") ? stub : orig.call(this, req, ...rest); };
globalThis.Deno = { env: { get: () => undefined } };
const { syncMessages, agentOwnsOf } = require(out);
const idx = fs.readFileSync("supabase/functions/meta-comments/index.ts", "utf8");
assert.deepEqual(agentOwnsOf(null), { sono: false, dr_dina: false }, "missing row → dashboard keeps replying");
assert.deepEqual(agentOwnsOf({ sono: true }), { sono: true, dr_dina: false });
assert.deepEqual(agentOwnsOf({ sono: "true", dr_dina: 1 }), { sono: false, dr_dina: false }, "only a real boolean true hands the page over");
assert(/syncMessages\(db, brand, cfg, token, report, messagesAutopilot\(auto\.messages, agent, brand\), agentOn\(agent, brand\), deadline\)/.test(idx), "index.ts passes the page's own switch");
assert(/eq\("key", "agent_owns"\)[\s\S]{0,40}return agentOwnsOf\(data\?\.value\)/.test(idx), "index.ts reads agent_owns (the key the agent reads), not agent_messages");
assert(!/eq\("key", "agent_messages"\)/.test(idx), "the old agent_messages key no longer drives the edge");
assert(/agentOn\(agent, c\.brand\) \? agentCommentDecision\(d0\) : d0/.test(idx), "#1252 comment rule («كلّمنا في الرسايل») kept");
// agent.mjs (#1252) fed with agentOwnsOf(agent_owns): only that page goes quiet
const ag = path.join(dir, "agent.mjs"); fs.copyFileSync("supabase/functions/meta-comments/agent.mjs", ag);

// Recording db stub: every chain is accepted; we log (table, op, filters).
function makeDb() {
  const calls = [];
  const db = {
    from(table) {
      const c = { table, op: "select", filters: [] }; calls.push(c);
      const q = new Proxy({}, { get(_, k) {
        if (k === "then") return (res) => res({ data: c.table === "social_messages" && c.op === "select" ? { status: "replied" } : (c.op === "select" ? [] : null), error: null });
        if (k === "maybeSingle" || k === "single") return () => Promise.resolve({ data: c.table === "social_messages" ? { status: "replied" } : null, error: null });
        if (k === "limit") return () => { c.limited = true; return Promise.resolve({ data: [], error: null }); };
        return (...a) => { if (["select", "update", "upsert", "insert"].includes(k)) c.op = k; else c.filters.push([k, ...a.map(String)]); return q; };
      } });
      return q;
    },
    rpc(name) { calls.push({ table: "rpc:" + name, op: "rpc", filters: [] }); return Promise.resolve({ data: null, error: null }); }
  };
  return { db, calls };
}
const recent = new Date(Date.now() - 5 * 60e3).toISOString();
let posts = [];
globalThis.fetch = async (url, init) => {
  const u = String(url);
  if (init && init.method === "POST") { posts.push(u); return new Response(JSON.stringify({ message_id: "x" }), { status: 200 }); }
  if (u.includes("/conversations")) return new Response(JSON.stringify({ data: [{ id: "t1", link: "/t/1", updated_time: recent,
    messages: { data: [{ id: "m1", message: "عايز احجز", from: { id: "cust", name: "C" }, created_time: recent }] } }] }), { status: 200 });
  return new Response(JSON.stringify({ data: [] }), { status: 200 });
};
const cfg = { facebook_page_id: "PAGE" };
const remindersQuery = (calls) => calls.some((c) => c.table === "messenger_flow_state" && c.filters.some((f) => f[0] === "eq" && f[1] === "stage" && f[2] === "collecting"));
const replyGate = (calls) => calls.some((c) => c.table === "social_messages" && c.op === "select" && c.filters.some((f) => f[0] === "eq" && f[1] === "id" && f[2] === "facebook:m1"));
const handoffReview = (calls) => calls.some((c) => c.table === "messenger_flow_state" && c.filters.some((f) => f[0] === "in" && f[1] === "stage"));
const synced = (calls) => calls.some((c) => c.table === "social_messages" && c.op === "upsert");

(async () => {
  const { agentOn, messagesAutopilot } = await import(ag);
  const ownsDina = agentOwnsOf({ sono: false, dr_dina: true });
  assert.equal(agentOn(ownsDina, "dr_dina"), true); assert.equal(agentOn(ownsDina, "sono"), false);
  assert.equal(messagesAutopilot(true, ownsDina, "dr_dina"), false); assert.equal(messagesAutopilot(true, ownsDina, "sono"), true);
  assert.equal(messagesAutopilot(false, ownsDina, "sono"), false, "global autopilot off still wins");
  // 1) agent owns the page: inbox still synced, no auto-reply path, no reminders, page reported
  { posts = []; const { db, calls } = makeDb(); const report = { errors: [] };
    await syncMessages(db, "sono", cfg, "TOKEN", report, true, true);
    assert(synced(calls), "inbox still synced when the agent owns the page");
    assert(!replyGate(calls), "no automatic reply attempt");
    assert(!remindersQuery(calls), "no flow reminders");
    assert(!handoffReview(calls), "no handoff review (#1252)");
    assert.equal(posts.length, 0, "nothing sent to Meta");
    assert.deepEqual(report.agentOwnsPages, ["sono"]); }
  // 2) dashboard owns the page (default): same as before — reply path reached and reminders checked
  { posts = []; const { db, calls } = makeDb(); const report = { errors: [] };
    await syncMessages(db, "dr_dina", cfg, "TOKEN", report, true, false);
    assert(synced(calls)); assert(replyGate(calls), "auto-reply path still runs"); assert(remindersQuery(calls), "reminders still run"); assert(handoffReview(calls), "handoff review still runs");
    assert(!report.agentOwnsPages); }
  // 3) default argument (old callers) = dashboard owns
  { const { db, calls } = makeDb(); const report = { errors: [] };
    await syncMessages(db, "sono", cfg, "TOKEN", report, true);
    assert(replyGate(calls) && remindersQuery(calls)); }
  // 4) autopilot off + dashboard owns: no auto-reply (unchanged), reminders unchanged
  { const { db, calls } = makeDb(); const report = { errors: [] };
    await syncMessages(db, "sono", cfg, "TOKEN", report, false, false);
    assert(!replyGate(calls)); assert(remindersQuery(calls)); }
  console.log("PASS meta-comments agent_owns: agent page → inbox synced, no auto-reply, no reminders, no handoff review; dashboard page → unchanged");
})().catch((e) => { console.error(e); process.exit(1); });

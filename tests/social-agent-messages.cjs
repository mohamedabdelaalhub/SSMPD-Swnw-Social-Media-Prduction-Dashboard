// ci:fast
// Per-page handover of DMs to the WhatsApp agent (social_settings 'agent_messages', 2026-12-07; key renamed 'agent_owns' in 20261209100000):
// (1) agent.mjs decisions; (2) the live rollback file carries the migration body verbatim; (3) the migration only seeds false and
// never overwrites; (4) index.ts / messages.ts are wired so a handed-over page gets sync only (no autopilot, flow, reminders, review)
// and its comment autopilot answers with the «كلّمنا في الرسايل» line.
const fs = require("fs"), assert = require("node:assert/strict");
(async () => {
  const a = await import("../supabase/functions/meta-comments/agent.mjs");
  assert.equal(a.AGENT_COMMENT_REPLY, "أهلاً بحضرتك 🌷 كلّمنا في الرسايل وهنحجزلك على طول");
  for (const v of [undefined, null, {}, [], "x", { sono: "true" }, { sono: 1 }, { sono: false, dr_dina: false }]) {
    assert.equal(a.agentOn(v, "sono"), false, "only an explicit true hands a page over: " + JSON.stringify(v));
    assert.equal(a.messagesAutopilot(true, v, "sono"), true, "default keeps today's behaviour");
  }
  const one = { sono: false, dr_dina: true };
  assert.equal(a.agentOn(one, "dr_dina"), true); assert.equal(a.agentOn(one, "sono"), false);
  assert.equal(a.messagesAutopilot(true, one, "dr_dina"), false, "handed-over page: no dashboard autopilot");
  assert.equal(a.messagesAutopilot(true, one, "sono"), true, "other page unchanged");
  assert.equal(a.messagesAutopilot(false, {}, "sono"), false, "old global switch still wins when off");
  const q = { ok: true, category: "question", reply: "رد ذكاء" };
  assert.deepEqual(a.agentCommentDecision(q), { ok: true, category: "question", reply: a.AGENT_COMMENT_REPLY, agent: true });
  for (const keep of [{ ok: true, category: "spam", reply: "" }, { ok: true, category: "complaint", reply: "قالب شكوى" }, { ok: true, category: "emergency", reply: "طوارئ" }, { ok: false, error: "x" }])
    assert.deepEqual(a.agentCommentDecision(keep), keep, "spam / complaint / emergency / failures keep the normal path");

  const MIG = "supabase/migrations/20261207870000_social_agent_messages.sql", LIVE = "tests/social-agent-messages-live-rollback.sql";
  const mig = fs.readFileSync(MIG, "utf8"), live = fs.readFileSync(LIVE, "utf8"), L = mig.split("\n"), bi = L.indexOf("begin;"), ci = L.lastIndexOf("commit;");
  assert(bi >= 0 && ci > bi); const body = L.slice(bi + 1, ci).join("\n");
  assert(live.includes(body), "live test carries the migration body verbatim");
  const st = live.split("\n").map((x) => x.trim());
  assert.equal(st.filter((x) => x === "begin;").length, 1); assert.equal(st.filter((x) => x === "commit;").length, 0); assert.equal(st.filter(Boolean).pop(), "rollback;");
  assert.match(live, /admin_extra_roles/); assert.match(live, /raise notice 'PASS all /); assert.match(live, /raise notice 'FAIL /);
  assert.match(mig, /on conflict \(key\) do nothing/, "never overwrites a live value");
  assert.match(mig, /'\{"sono":false,"dr_dina":false\}'/, "seeded false = no behaviour change");
  assert.doesNotMatch(mig, /'autopilot'/, "autopilot settings untouched");
  assert(fs.existsSync("supabase/rollbacks/20261207870000_social_agent_messages.rollback.sql"));

  const idx = fs.readFileSync("supabase/functions/meta-comments/index.ts", "utf8"), msg = fs.readFileSync("supabase/functions/meta-comments/messages.ts", "utf8");
  assert.match(idx, /eq\("key", "agent_owns"\)/, "since 20261209100000 the switch is agent_owns (the key the agent reads)");
  assert.match(idx, /syncMessages\(db, brand, cfg, token, report, messagesAutopilot\(auto\.messages, agent, brand\), agentOn\(agent, brand\), deadline\)/);
  assert.match(idx, /agentOn\(agent, c\.brand\) \? agentCommentDecision\(d0\) : d0/);
  assert.match(msg, /autopilot: boolean, agent = false, deadline = Infinity, light = false\) \{[\s\S]{0,80}if \(agent\) \{ autopilot = false;/);
  assert(msg.indexOf("if (agent) return;") > 0 && msg.indexOf("if (agent) return;") < msg.indexOf("await sendFlowReminders(db, brand"), "no reminders / handoff review for a handed-over page");
  assert.match(msg, /export async function sendManualMessage/, "manual reply untouched");
  console.log("PASS social agent_messages: per-page handover logic, seed false + no overwrite, live file verbatim, wiring");
})().catch((e) => { console.error(e); process.exit(1); });

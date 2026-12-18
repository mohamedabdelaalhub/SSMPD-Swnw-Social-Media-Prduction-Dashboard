// ci:fast
// meta-comments must finish inside the edge worker's ~1 minute (546 WORKER_LIMIT, 2026-12-12 evening). Guards added 2026-12-16:
//  - a page under a Meta pause is looked at ONCE per run: nothing is read from it, no reply is queued for it, none is sent (approved replies stay approved);
//  - one run re-reads at most MAX_READS_PER_RUN posts per brand, oldest-read first (the rest are not stamped, so they come next run);
//  - the run deadline is checked INSIDE the post pool and the message loops, not only between stages;
//  - the jobs query is ordered (no more «the same arbitrary 60 posts»).
const assert = require("node:assert/strict"), fs = require("node:fs"), path = require("node:path"), os = require("node:os"), vm = require("node:vm"), ts = require("typescript");
const read = (f) => fs.readFileSync(f, "utf8");
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "rg-"));
const bundle = (src, name) => { const out = path.join(dir, name + ".cjs"); require("./helpers/esbuild.cjs")([src, "--bundle", "--format=cjs", "--log-level=error", `--outfile=${out}`], { stdio: "inherit" }); return require(out); };
const cs = bundle("supabase/functions/meta-comments/comment-store.ts", "cs");

// ---- 1) approved replies of a paused brand are not claimed and not sent ----
function fakeDb() {
  const rows = [["a1", "sono"], ["a2", "dr_dina"], ["a3", "sono"], ["a4", "dr_dina"]].map(([id, brand]) => ({ id, brand, status: "approved", platform: "facebook", platform_comment_id: "c" + id, parent_comment_id: null, final_reply: "رد " + id }));
  const log = [];
  return { rows, log, from() {
    const st = { filters: {}, notIn: null }, api = {
      select() { if (st.update) st.claim = true; return api; }, eq(k, v) { st.filters[k] = v; return api; }, limit() { return api; },
      not(k, op, v) { st.notIn = [k, String(v).replace(/[()]/g, "").split(",")]; return api; }, update(v) { st.update = v; return api; },
      then(ok, bad) {
        let res;
        if (st.update) { const r = rows.find((x) => x.id === st.filters.id); if (st.claim) { if (r && r.status === st.filters.status) { Object.assign(r, st.update); log.push(["claim", r.id]); res = { data: [{ id: r.id }] }; } else res = { data: [] }; } else { Object.assign(r, st.update); res = {}; } }
        else res = { data: rows.filter((x) => x.status === "approved" && (!st.filters.id || x.id === st.filters.id) && !(st.notIn && st.notIn[1].includes(x.brand))).slice(0, 20) };
        return Promise.resolve(res).then(ok, bad);
      } }; return api; } };
}
(async () => {
  const sent = [], deps = { pageToken: (b) => "TOK-" + b, withContact: (t) => t, gpost: async (p) => { sent.push(p); return { ok: true, data: { id: "r" } }; } };
  let db = fakeDb(), rep = { errors: [], sent: 0 };
  await cs.sendApprovedComments(db, rep, deps, { pausedBrands: new Set(["dr_dina"]) });
  assert.equal(rep.sent, 2, "only the free brand's replies go out"); assert.deepEqual(db.rows.map((r) => r.status), ["replied", "approved", "replied", "approved"], "the paused brand's replies stay approved");
  db = fakeDb(); rep = { errors: [], sent: 0 }; await cs.sendApprovedComments(db, rep, deps, {});
  assert.equal(rep.sent, 4, "no pause: all four, as before");
  db = fakeDb(); rep = { errors: [], sent: 0 }; await cs.sendApprovedComments(db, rep, deps, { onlyId: "a2", pausedBrands: new Set(["dr_dina"]) });
  assert.equal(rep.sent, 1, "a staff member's own «send now» is not held by the background pause (as before)");

  // ---- 2) messages.ts: past the deadline nothing is called and the report says so ----
  const js = ts.transpileModule(read("supabase/functions/meta-comments/messages.ts").replace(/^import .*$/gm, ""), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
  let graphCalls = 0;
  const sb = { exports: {}, module: {}, gget: async () => { graphCalls++; return { ok: false, data: {}, error: "x" }; }, isCoolingDown: async () => false, startCooldown: async () => {}, Date, JSON, String, Number, Set, Promise, console, URL, Math, advance: () => ({}), serviceLabel: (x) => x, decideReply: async () => ({ ok: true }), clinicInfo: async () => "", reviewHandoffs: async () => {} };
  sb.module.exports = sb.exports; vm.runInNewContext(js, sb);
  const report = { errors: [] };
  await sb.exports.syncMessages({ from() { throw new Error("no db call expected"); } }, "sono", { facebook_page_id: "P", instagram_business_account_id: "I" }, "T", report, false, false, Date.now() - 1);
  assert.equal(graphCalls, 0, "no Graph call after the deadline"); assert.equal(report.deadline, true);

  // ---- 3) index.ts wiring (Deno file: read as text, like the other meta-comments tests) ----
  const idx = read("supabase/functions/meta-comments/index.ts");
  assert.match(idx, /MAX_READS_PER_RUN = Number\(Deno\.env\.get\("META_COMMENTS_MAX_READS"\)\) \|\| 6/);
  assert.match(idx, /jobs = jobs\.slice\(\)\.sort\(\(a, b\) => readAt\(a\) - readAt\(b\)\);\s*\n\s*if \(jobs\.length > MAX_READS_PER_RUN\)[\s\S]{0,160}jobs = jobs\.slice\(0, MAX_READS_PER_RUN\)/, "oldest-read first, then capped");
  assert.match(idx, /if \(Date\.now\(\) > deadline\) \{ out\.failedRef = /, "deadline checked inside the post pool; the post is not stamped");
  assert.match(idx, /\.order\("published_at", \{ ascending: false \}\)\.limit\(60\)/, "ordered jobs query");
  assert.match(idx, /const pausedBrands = new Set<string>\(\);\s*\n\s*for \(const \[b\] of Object\.entries\(byBrand\)\) if \(await cooldownUntil\(db, b\)\) pausedBrands\.add\(b\)/);
  assert.match(idx, /if \(pausedBrands\.has\(brand\)\) \{ report\.errors\.push\(`\$\{brand\}: paused[\s\S]{0,40}continue; \}/, "paused brand: no syncBrand");
  assert.match(idx, /syncBrand\(db, brand, cfg, list, report, deadline\)/); assert.match(idx, /syncMessages\(db, brand, cfg, token, report, [^)]*\), agentOn\(agent, brand\), deadline\)/);
  assert.match(idx, /autopilotComments\(db, report, agent, pausedBrands, deadline\)/); assert.equal((idx.match(/sendApproved\(db, report, undefined, pausedBrands\)/g) || []).length, 2 + 0, "both background sendApproved calls skip paused brands");
  assert.match(idx, /q = q\.not\("brand", "in", /, "autopilot does not queue replies for a paused page");
  // ---- 4) the run is split in two halves that alternate by themselves (no cron change): «read» and «reply» ----
  assert.match(idx, /const RUN_BUDGET_MS = Number\(Deno\.env\.get\("META_COMMENTS_BUDGET_MS"\)\) \|\| 25000/);
  assert.match(idx, /async function nextRunMode[\s\S]*?upsert\(\{ key: "comments_run_mode", value: \{ next: cur === "read" \? "reply" : "read"[\s\S]*?return cur;/, "alternates read/reply, flipped before the work");
  assert.match(idx, /\["all", "read", "reply"\]\.includes\(body\.mode\) \? body\.mode : await nextRunMode\(db\)/, "a cron body {mode} overrides the alternation");
  const run = idx.slice(idx.indexOf("async function runSync"), idx.indexOf("async function sendApproved"));
  assert.match(run, /if \(mode !== "reply"\) for \(const \[brand, list\] of brands\)[\s\S]*syncBrand/, "reading comments only in read/all");
  assert.match(run, /if \(mode !== "reply"\) await budgeted\("autoReply"/);
  assert.match(run, /if \(mode !== "read" && auto\.comments\) \{[\s\S]*autopilotComments[\s\S]*sendApproved \(autopilot\)/, "autopilot only in reply/all");
  assert.match(run, /if \(mode !== "read"\) for \(const \[brand\] of brands\)[\s\S]*syncMessages/, "messages only in reply/all");
  assert.match(idx, /if \(Date\.now\(\) > deadline\) \{ report\.deadline = true; break; \}[\s\S]{0,160}await tick\(\);/, "autopilot stops at the deadline and yields between comments");
  assert.match(idx, /if \(\+\+n % 10 === 0\) await tick\(\);/, "autoReply yields every 10 rows");
  // the mode logic itself, run for real on a tiny store: strict alternation, and a broken store falls back to «read»
  const modeSrc = idx.slice(idx.indexOf("async function nextRunMode"), idx.indexOf("const tick"));
  const nm = new Function("return (" + ts.transpileModule(modeSrc, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText.replace(/^"use strict";/, "").trim() + ")")();
  const store = new Map(), sdb = { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: store.has("m") ? { value: store.get("m") } : null }) }) }), upsert: async (r) => { store.set("m", r.value); return {}; } }) };
  const seq = []; for (let i = 0; i < 5; i++) seq.push(await nm(sdb));
  assert.deepEqual(seq, ["read", "reply", "read", "reply", "read"], "strict alternation");
  assert.equal(await nm({ from() { throw new Error("db down"); } }), "read", "store down → read");
  // ---- 5) request budget per brand per run: a post is started only under the budget (and read completely), calls are counted ----
  assert.match(idx, /MAX_GRAPH_CALLS_PER_BRAND = Number\(Deno\.env\.get\("META_COMMENTS_MAX_CALLS"\)\) \|\| 40/);
  assert.match(idx, /calls\+\+;\s*\n\s*const r = await gget\(path, params\);/, "every Graph call of the page is counted");
  assert.match(idx, /return Object\.assign\(fn, \{ calls: \(\) => calls \}\);/);
  assert.match(idx, /if \(gget\.calls\(\) >= MAX_GRAPH_CALLS_PER_BRAND\) \{ out\.failedRef = [^;]*; report\.call_budget = true; return out; \}/, "whole post left for the next run, not stamped");
  assert.match(idx, /report\.graph_calls = \(report\.graph_calls \|\| 0\) \+ gget\.calls\(\);/);
  const rl = read("supabase/functions/meta-comments/run-log.ts");
  assert.match(rl, /Deno\?\.cpuUsage\?\.\(\)/); assert.match(rl, /cpu_ms: cpu\(\)/g, "cpu time in the run trace");
  // ---- 6) private messages are polled in EVERY run: a cheap Messenger-only poll in the «read» half, the full poll in the «reply» half ----
  assert.match(idx, /async function inboxPoll\(db: any, brand: string, cfg: any, auto: any, agent: any, deadline: number, report: any\) \{[\s\S]*?syncMessages\(db, brand, cfg, token, report, messagesAutopilot\(auto\.messages, agent, brand\), agentOn\(agent, brand\), deadline, true\);/);
  assert.match(run, /if \(mode === "read"\) for \(const \[brand\] of brands\) \{[\s\S]*?pausedBrands\.has\(brand\)[\s\S]*?inboxPoll\(db, brand, cfg, auto, agent, deadline, report\)/, "read half: poll first, paused pages skipped");
  assert.ok(run.indexOf("inboxPoll(") < run.indexOf("syncBrand(db, brand"), "the inbox poll comes BEFORE the comment reads");
  assert.match(run, /if \(mode !== "read"\) for \(const \[brand\] of brands\)[\s\S]*syncMessages\(db, brand, cfg, token, report, messagesAutopilot\(auto\.messages, agent, brand\), agentOn\(agent, brand\), deadline\)\)/, "the full poll stays in reply/all, unchanged");
  const ms2 = ts.transpileModule(read("supabase/functions/meta-comments/messages.ts").replace(/^import .*$/gm, ""), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
  const calls = [], sb2 = { exports: {}, module: {}, gget: async (path, params) => { calls.push({ path, platform: params.platform, limit: params.limit }); return { ok: false, data: {}, error: "x" }; }, isCoolingDown: async () => false, startCooldown: async () => {}, Date, JSON, String, Number, Set, Promise, console, URL, Math, advance: () => ({}), serviceLabel: (x) => x, decideReply: async () => ({ ok: true }), clinicInfo: async () => "", reviewHandoffs: async () => {} };
  sb2.module.exports = sb2.exports; vm.runInNewContext(ms2, sb2);
  const cfg2 = { facebook_page_id: "P", instagram_business_account_id: "I" };
  await sb2.exports.syncMessages({ from() { throw new Error("no db"); } }, "dr_dina", cfg2, "T", { errors: [] }, false, false, Infinity, true);
  assert.deepEqual(calls.map((c) => c.platform + ":" + c.limit), ["messenger:5"], "light poll = Messenger only, 5 conversations, ONE Graph call");
  calls.length = 0; await sb2.exports.syncMessages({ from() { throw new Error("no db"); } }, "dr_dina", cfg2, "T", { errors: [] }, false, false, Infinity);
  assert.deepEqual(calls.map((c) => c.platform + ":" + c.limit), ["messenger:20", "instagram:10"], "the full poll is unchanged: Messenger 20 + Instagram 10");
  // the sync stays inside the owner's rules: nothing removed — the earlier guards are still there
  assert.match(idx, /RUN_BUDGET_MS/); assert.match(idx, /mapPool\(jobs, 5,/); assert.match(idx, /isPermanentGraphError/);
  console.log("PASS meta-comments run guard: paused page untouched (read/queue/send), per-run read cap oldest-first, deadline inside loops, ordered jobs");
})().catch((e) => { console.error(e); process.exit(1); });

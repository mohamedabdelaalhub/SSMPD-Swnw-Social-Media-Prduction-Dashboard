// ci:fast
// The partner's card payments can be paid once only (20261228100000 + ec-sync).
// 1) The real partner and card migrations on PGlite, then the whole live dry-run file runs here: it shows the fault first, then the fix, then the exact rollback.
// 2) Apply / apply again (refused) / roll back / roll back again (refused); a screen that is not the expected one is refused and stays as it was.
// 3) The edge function itself, against an invented file: a queued payment line is written first and is among the rows read in the same run.
const { PGlite } = require('@electric-sql/pglite'), fs = require('node:fs'), assert = require('node:assert/strict'), ts = require('typescript');
const read = f => fs.readFileSync(f, 'utf8');
const MIG = 'supabase/migrations/20261228100000_card_payment_once.sql', RB = 'supabase/rollbacks/20261228100000_card_payment_once.rollback.sql', LIVE = 'tests/card-payment-once-live-rollback.sql';
const part = (s, k) => { const m = s.match(new RegExp(`-- >>> ${k} >>>\\n([\\s\\S]*?)-- <<< ${k} <<<`)); assert.ok(m, k); return m[1]; };
const STAND = `create role anon; create role authenticated; create role service_role; create schema auth; create schema clinic_finance; create schema clinic_reception; set check_function_bodies = off;
 create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
 create function auth.role() returns text language sql stable as $$ select 'authenticated'::text $$;
 grant usage on schema auth to authenticated;
 create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
 create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, email text, name text, role text, active boolean default true, created_at timestamptz default now());
 create table public.admin_module_permissions(admin_id uuid, module_key text, can_view boolean, can_create boolean, can_update boolean, can_delete boolean, primary key(admin_id, module_key));
 create table public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id)); create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
 create function public.default_branch_id() returns uuid language sql as $$ select '00000000-0000-4000-8000-000000000002'::uuid $$;
 create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() $$;
 create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins where user_id = auth.uid() and role = r) $$;
 create function clinic_finance.lock_day() returns void language sql as $$ select $$;
 create table clinic_finance.audit(id bigserial, actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());
 create table clinic_finance.accounts(code text primary key, name text, kind text);
 create table clinic_finance.account_config(code text primary key, parent_code text, is_system boolean default false, is_postable boolean default true, active boolean default true, archived boolean default false, revision int default 1);
 create table clinic_finance.breakdown_archived(code text primary key, name text, parent_code text, archived_at timestamptz default now());
 create function clinic_finance.next_chart_code(p text) returns text language sql as $$ select p || '02' $$;
 create table clinic_finance.registers(id uuid primary key, treasury_kind text);
 create table clinic_finance.shifts(id uuid primary key, register_id uuid, status text default 'open', ended_at timestamptz, opened_at timestamptz default now());
 create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid, created_at timestamptz default clock_timestamp());
 create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
 create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$ select 0::numeric $$;
 create function clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid language plpgsql security definer as $f$ declare v uuid; begin
   insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_source_id, p_description, p_shift, public.my_admin_id()) returning id into v;
   insert into clinic_finance.lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $f$;
 create table clinic_finance.platform_audits(id uuid primary key, party text, month date, status text, claim_no text); create table clinic_finance.month_end_settlements(id uuid primary key, party text, month date, amount numeric, method text, status text, created_by uuid, token uuid); create function public.clinic_finance_month_end(p_action text, p jsonb) returns jsonb language sql as $$ select null::jsonb $$;
 create table clinic_reception.workspaces(id uuid primary key, mode text, created_at timestamptz default now()); create table clinic_reception.appointments(id uuid primary key);
 create table clinic_reception.patients(id uuid primary key); create table clinic_reception.providers(id uuid primary key); create table clinic_reception.visits(id uuid primary key); create table clinic_reception.services(id uuid primary key);
 insert into clinic_finance.accounts values ('0505', 'x', 'expense'), ('05050801', 'x', 'expense'), ('05051001', 'x', 'expense'), ('0102010304', 'x', 'asset'), ('2112', 'x', 'liability'), ('5233', 'x', 'expense'), ('1111', 'x', 'asset'), ('1112', 'x', 'asset');`;

(async () => {
  const db = new PGlite();
  const screen = async () => (await db.query("select md5(pg_get_functiondef('public.clinic_finance_expenses_claims(text,jsonb)'::regprocedure)) m")).rows[0].m;
  await db.exec(STAND);
  await db.exec(read('supabase/migrations/20261126120000_partner_accounts.sql'));
  await db.exec(read('supabase/migrations/20261201150000_finance_expenses_claims.sql'));
  await db.exec('set check_function_bodies = off');
  const mig = read(MIG), rb = read(RB), live = read(LIVE), was = await screen();
  assert.equal(part(live, 'body'), part(mig, 'body'), 'the live test carries the migration as it is'); assert.equal(part(live, 'rollback'), part(rb, 'rollback'), 'and the rollback');

  const out = (await db.exec(live)).flatMap(r => r.rows || []).filter(r => r.step);
  for (const r of out) assert.equal(r.ok, true, `${r.n} ${r.step}: ${r.detail}`);
  assert.equal(out.length, 12); assert.equal(await screen(), was, 'the live test leaves nothing');

  await db.exec(mig); assert.notEqual(await screen(), was);
  await assert.rejects(db.exec(mig), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(rb); assert.equal(await screen(), was);
  await assert.rejects(db.exec(rb), /مش متطبق/); await db.exec('rollback');
  // another body on the server: refused, nothing half done
  const def = (await db.query("select pg_get_functiondef('public.clinic_finance_expenses_claims(text,jsonb)'::regprocedure) d")).rows[0].d;
  await db.exec(def.replace("o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done')", "o.op = 'payment_row' and o.ref_id = m.id and o.status = 'other')"));
  const other = await screen();
  await assert.rejects(db.exec(mig), /مختلفة عن المتوقع/); await db.exec('rollback');
  assert.equal(await screen(), other); assert.equal((await db.query("select to_regprocedure('clinic_finance.ec_payment_in_file(uuid)') f")).rows[0].f, null);

  // ---- the edge function
  const js = f => ts.transpileModule(read(f), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;
  const load = (code, req, globals) => { const m = { exports: {} }; new Function('module', 'exports', 'require', ...Object.keys(globals), code)(m, m.exports, req, ...Object.values(globals)); return m.exports; };
  const normalize = load(js('supabase/functions/ec-sync/normalize.ts'), () => ({}), {});
  const run = async bridgeWrites => {
    const file = [{ date: '2026-12-01', type: 'سحب', amount: 1000, opCode: 'INV1' }], steps = [], acks = []; let handler, ingested;
    const client = { rpc: async (name, a) => {
      if (name === 'ec_sync_token_valid') return { data: true };
      if (name === 'ec_outbox_lease') return { data: [{ id: 'job1', op: 'payment_row', payload: { code: 'SSMPD-ABCDEF0123', date: '2026-12-02', amount: 1000 } }] };
      if (name === 'ec_outbox_ack') { acks.push(a); return {}; }
      if (name === 'ec_ingest') { ingested = a.p; return { data: { ok: true } }; }
      return { data: null, error: { message: 'not here' } }; } };
    const fetch_ = async (url, init) => {
      if (init.method === 'POST') { steps.push('write'); if (!bridgeWrites) return { ok: true, status: 200, json: async () => { throw new Error('html'); } };
        const p = JSON.parse(init.body).payload; file.push({ date: p.date, type: 'سداد', amount: p.amount, opCode: p.code }); return { ok: true, status: 200, json: async () => ({ ok: true }) }; }
      steps.push('read'); return { ok: true, status: 200, json: async () => ({ transactions: file }) }; };
    load(js('supabase/functions/ec-sync/index.ts'), n => n.includes('supabase-js') ? { createClient: () => client } : n.includes('normalize') ? normalize
      : n.includes('ec-gmail') ? { syncGmail: async () => null } : n.includes('daily-report') ? { dailyReport: async () => null } : {},
      { Deno: { env: { get: k => k.includes('URL') ? 'http://bridge.invalid' : 'x' }, serve: h => { handler = h; } }, fetch: fetch_ });
    const res = await handler(new Request('http://edge.invalid', { method: 'POST', headers: { 'X-SW-EC-Token': 't' } })), body = await res.json();
    return { steps, acks, body, codes: ingested.rows.map(r => r.payload.op_code) };
  };
  const good = await run(true);
  assert.deepEqual(good.steps, ['write', 'read'], 'write first, then read'); assert.ok(good.codes.includes('SSMPD-ABCDEF0123'), 'the line written is read back in the same run');
  assert.equal(good.acks[0].p_ok, true); assert.equal(good.body.write.written, 1);
  const old = await run(false);   // a bridge without its write part: the line stays queued and the file is still read
  assert.equal(old.acks[0].p_ok, false); assert.deepEqual(old.steps, ['write', 'read']); assert.ok(old.codes.includes('INV1')); assert.equal(old.body.read.ok, true);
  console.log('PASS card payment once: fault shown, fix, approval check, exact rollback; ec-sync writes then reads.');
  process.exit(0);
})().catch(e => { console.error(String(e && e.message), e && e.where || '', String(e && e.stack).split('\n').filter(l => l.includes('card-payment-once-sql')).join(' ')); process.exit(1); });

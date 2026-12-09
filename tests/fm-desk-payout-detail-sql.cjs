// ci:fast
// 20261209510000 «حساب الطبيب» detail for the financial manager (PGlite): the migration patches the LIVE body of
// clinic_finance.doctor_payout_before_review (tests/fixtures/fm-desk-detail-before-review-live.sql, read 2026-12-09 through the
// mailbox) with stand-ins of what it calls. After it:
//   - 'detail': FM / GM / super_admin (desk_approver) read it without reception «book»; a reception user with «book» still reads it;
//     anyone else (no «book», not an approver) is still refused 42501; a provider of another workspace is still «الطبيب غير موجود»;
//   - every other action keeps its gate: the FM without «book» is still refused on 'request' and 'board';
//   - the anchor appears once, a second run is refused, the rollback restores the exact previous body; the live dry-run carries the
//     migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const MIG = fs.readFileSync('supabase/migrations/20261209510000_fm_desk_payout_detail.sql', 'utf8');
const RB = fs.readFileSync('supabase/rollbacks/20261209510000_fm_desk_payout_detail.rollback.sql', 'utf8');
const LIVE_DEF = fs.readFileSync('tests/fixtures/fm-desk-detail-before-review-live.sql', 'utf8');
const LIVE = fs.readFileSync('tests/fm-desk-payout-detail-live-rollback.sql', 'utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(90), WS2 = U(91), PR = U(1), PR2 = U(2), FM = U(11), GM = U(12), SA = U(13), REC = U(14), DES = U(15), FLAG = U(16);
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create schema clinic_reception; create schema clinic_finance;
    create table public.admins(id uuid primary key, role text, can_approve_doctor_payouts boolean default false);
    insert into public.admins values ('${FM}','financial_manager',false),('${GM}','general_manager',false),('${SA}','super_admin',false),('${REC}','reception',false),('${DES}','designer',false),('${FLAG}','nursing',true);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table clinic_reception.members(workspace_id uuid, admin_id uuid); insert into clinic_reception.members values ('${WS}','${REC}'),('${WS}','${GM}'),('${WS}','${SA}');
    create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql as $$ begin
      if not exists (select 1 from clinic_reception.members where workspace_id = p_workspace and admin_id = public.my_admin_id()) then
        raise exception 'ليس لديك صلاحية هذه المساحة' using errcode = '42501'; end if; return p_workspace; end $$;
    create table clinic_reception.providers(id uuid primary key, workspace_id uuid, doctor_key text, name text, active boolean default true);
    insert into clinic_reception.providers values ('${PR}','${WS}','EMP-1','د. تجربة',true),('${PR2}','${WS2}','EMP-2','د. تانية',true);
    create table clinic_reception.appointments(provider_id uuid, status text, starts_at timestamptz);
    create table clinic_finance.doctor_payouts(id uuid primary key, created_at timestamptz default now(), created_by uuid, token uuid);
    create table clinic_finance.desk_payouts(payout_id uuid, provider_id uuid, workspace_id uuid);
    create function clinic_finance.desk_approver() returns boolean language sql stable as $$
      select public.my_admin_id() is not null and (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')
        or coalesce((select a.can_approve_doctor_payouts from public.admins a where a.id = public.my_admin_id()), false)) $$;
    create function clinic_finance.desk_row(p clinic_reception.providers, day date) returns jsonb language sql stable as $$ select jsonb_build_object('provider_id', p.id, 'doctor_key', p.doctor_key, 'day', day) $$;
    create function clinic_finance.desk_payable(k text) returns table(invoice_id uuid, reference text, description text, amount numeric, fee numeric, created_at timestamptz) language sql stable as $$ select null::uuid, 'RX-1', 'كشف', 500::numeric, 250::numeric, now() where k = 'EMP-1' $$;
    create function clinic_finance.desk_payout_json(q clinic_finance.doctor_payouts) returns jsonb language sql stable as $$ select jsonb_build_object('id', q.id) $$;
    create function clinic_finance.lock_day() returns void language sql as $$ select $$;
    set check_function_bodies = off;`);
  await db.exec(LIVE_DEF.replace(/\s*$/, ';'));
  await db.exec('set check_function_bodies = on; grant usage on schema public, clinic_finance, clinic_reception to authenticated; grant execute on all functions in schema clinic_finance, clinic_reception, public to authenticated; grant select on all tables in schema clinic_reception, clinic_finance, public to authenticated;');
  const def = async () => (await db.query(`select pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure) d`)).rows[0].d;
  const before = await def();
  const call = async (who, action, payload) => { await db.query("select set_config('test.me',$1,false)", [who]); await db.exec('set role authenticated');
    try { return (await db.query('select clinic_finance.doctor_payout_before_review($1,$2::jsonb,$3) v', [action, JSON.stringify(payload), U(99)])).rows[0].v; } finally { await db.exec('reset role'); } };
  const detail = { workspace_id: WS, provider_id: PR };
  const refused = (who, action, payload, re) => assert.rejects(() => call(who, action, payload), e => (re ? re.test(e.message) : e.code === '42501'), who + ' ' + action);
  // before: the FM is refused (the live bug), GM / SA / reception (members) are ok
  await refused(FM, 'detail', detail);
  for (const w of [GM, SA, REC]) assert.equal((await call(w, 'detail', detail)).doctor_key, 'EMP-1');
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await def();
  assert.equal((after.match(/if not clinic_finance\.desk_approver\(\) then perform clinic_reception\.access\(ws, 'book'\); end if;/g) || []).length, 1, 'exactly the detail gate changed');
  assert.equal(after.replace(/  elsif p_action = 'detail' then\n[\s\S]*?end if;\n/, ''), before.replace(/  elsif p_action = 'detail' then\n    perform clinic_reception\.access\(ws, 'book'\);\n/, ''), 'nothing else in the body changed');
  // after: FM (and the can_approve flag) read it; GM / SA / reception unchanged; others refused; foreign provider refused
  for (const w of [FM, FLAG, GM, SA, REC]) { const r = await call(w, 'detail', detail); assert.equal(r.doctor_key, 'EMP-1', w); assert.equal(r.invoices.length, 1); }
  await refused(DES, 'detail', detail);
  await refused(FM, 'detail', { workspace_id: WS, provider_id: PR2 }, /الطبيب غير موجود/);
  // other actions keep their gate
  await refused(FM, 'request', detail); await refused(FM, 'board', { workspace_id: WS });
  assert.equal((await call(REC, 'board', { workspace_id: WS })).approver, false);
  // rollback = the exact previous body, FM refused again
  await db.exec(RB); assert.equal(await def(), before); await refused(FM, 'detail', detail);
  assert.equal((await db.query("select to_regclass('clinic_finance.fm_desk_detail_saved_defs') t")).rows[0].t, null);
  console.log('PASS fm desk payout detail: FM / approver flag read detail without «book», GM / SA / reception unchanged, others + foreign provider refused, request / board still gated, exact rollback, live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });

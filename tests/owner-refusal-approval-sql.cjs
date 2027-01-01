// ci:fast
// 20270103305000: a settlement the owner refused is approved by his own account only. The real migration text over small stand-ins (invented people and
// amounts). It first shows the fault (refused, asked again, approved by another reviewer), then the rule, and the exact rollback.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20270103305000_owner_refusal_approval', up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/owner-refusal-approval-live-rollback.sql');
const cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0], id = n => '00000000-0000-4000-8000-0000000000' + n;
const [ASKER, FM, ADMIN2, OWNER] = ['a1', 'a2', 'a3', 'a4'].map(id), [C1, C2] = ['d1', 'd2'].map(id);
(async () => {
  assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
  const db = new PGlite();
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, name text, role text, active boolean default true);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create table clinic_finance.owner_override(admin_id uuid primary key, scope text default 'contracts', reason text);
    create table clinic_finance.platform_repairs(id uuid);
    create table clinic_finance.cash_cases(id uuid primary key, settle_status text, settle_by uuid, updated_by uuid);
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default clock_timestamp());
    create function public.clinic_finance_case_settle(p_action text, p_payload jsonb, p_token uuid) returns jsonb language plpgsql security definer as $$
    declare me uuid := public.my_admin_id(); c clinic_finance.cash_cases%rowtype; st text; begin
      if p_action = 'list' then return (select jsonb_agg(jsonb_build_object('id', x.id,
        'settle_by_name', (select a.name from public.admins a where a.id = x.settle_by)) order by x.id) from clinic_finance.cash_cases x); end if;
      select * into c from clinic_finance.cash_cases where id = (p_payload->>'id')::uuid;
      if p_action = 'review' and c.settle_by = me then raise exception 'same person'; end if;
      st := case when p_action = 'request' then 'pending' when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end;
      update clinic_finance.cash_cases set settle_status = st, settle_by = case when p_action = 'request' then me else settle_by end, updated_by = me where id = c.id;
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_settle_' || p_action, c.id, jsonb_build_object('settle_status', st, 'note', p_payload->>'note'));
      return jsonb_build_object('settle_status', st); end $$;
    create function public.clinic_review_inbox() returns jsonb language sql stable as $$ select jsonb_build_object('visible', true, 'requests', coalesce(jsonb_agg(jsonb_build_object('source',
      case when settle_status = 'pending' then 'cash_case_settle' else 'cash_case' end, 'id', id, 'approve_blocked', null) order by id), '[]') || '[{"source":"other","id":"not-a-uuid"}]'::jsonb) from clinic_finance.cash_cases where settle_status is distinct from 'approved' $$;
    revoke all on function public.clinic_review_inbox() from public, anon; grant execute on function public.clinic_review_inbox() to authenticated;
    insert into public.admins(id, name, role) values ('${ASKER}','طالب','financial_manager'),('${FM}','مراجع','financial_manager'),('${ADMIN2}','سوبر تاني','super_admin'),('${OWNER}','مالك','super_admin');
    insert into clinic_finance.owner_override(admin_id, reason) values ('${OWNER}','x');
    insert into clinic_finance.cash_cases(id) values ('${C1}'),('${C2}');`);
  const as = who => db.query("select set_config('t.me', $1, false)", [who]);
  const call = async (who, action, p) => { await as(who); try { return (await db.query('select public.clinic_finance_case_settle($1,$2::jsonb,gen_random_uuid()) v', [action, JSON.stringify(p || {})])).rows[0].v; } catch (e) { return { error: e.message, hint: e.hint }; } };
  const inbox = async who => { await as(who); return (await db.query('select public.clinic_review_inbox() v')).rows[0].v.requests; };
  const snap = async () => (await db.query(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, (select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance','public') order by 1`)).rows;
  const ask = c => ({ id: c, note: 'سبب' }), yes = c => ({ id: c, approve: true, note: 'تمام' }), no = c => ({ id: c, approve: false, note: 'لأ' });

  await call(ASKER, 'request', ask(C1)); await call(OWNER, 'review', no(C1)); await call(ASKER, 'request', ask(C1));
  assert.equal((await call(FM, 'review', yes(C1))).settle_status, 'approved', 'the fault: what he refused was approved by somebody else');
  await db.query("update clinic_finance.cash_cases set settle_status='rejected' where id=$1", [C1]);
  const before = await snap(); await db.exec(up); await assert.rejects(db.exec(up), /سبق تطبيق/); await db.exec('rollback');

  assert.equal((await call(OWNER, 'request', ask(C1))).hint, 'owner_asks'); assert.equal((await call(ASKER, 'request', ask(C1))).settle_status, 'pending', 'an old refusal counts; others may ask');
  for (const who of [FM, ADMIN2]) assert.equal((await call(who, 'review', yes(C1))).hint, 'owner_only');
  let q = await inbox(FM); assert.match(q[0].approve_blocked, /سبق أن رفضها المالك/); assert.deepEqual([q[0].owner_refused.me, q[1].owner_refused, q.length], [false, undefined, 3]);
  q = await inbox(OWNER); assert.deepEqual([q[0].approve_blocked, q[0].owner_refused.me], [null, true]);
  const l = await call(FM, 'list'); assert.deepEqual([l[0].owner_refused.me, l[1].owner_refused], [false, null]);
  assert.equal((await call(FM, 'review', no(C1))).settle_status, 'rejected'); await db.query('update clinic_finance.cash_cases set settle_status=null where id=$1', [C1]);
  await call(ASKER, 'request', ask(C1)); assert.equal((await call(FM, 'review', yes(C1))).hint, 'owner_only', 'reopening does not clear it');
  await db.query('update public.admins set active=false where id=$1', [OWNER]); assert.equal((await call(ADMIN2, 'review', yes(C1))).hint, 'owner_only', 'closed, not open, when his account is off'); await db.query('update public.admins set active=true where id=$1', [OWNER]);
  assert.equal((await call(OWNER, 'review', yes(C1))).settle_status, 'approved');
  await call(ASKER, 'request', ask(C2)); await call(ADMIN2, 'review', no(C2)); await call(ASKER, 'request', ask(C2)); assert.equal((await call(FM, 'review', yes(C2))).settle_status, 'approved', 'refused by somebody else: as before');

  await db.exec(down); assert.deepEqual(await snap(), before, 'the rollback restores every function and grant exactly');
  console.log('owner refusal approval: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });

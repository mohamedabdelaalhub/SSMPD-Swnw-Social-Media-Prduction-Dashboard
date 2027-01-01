// ci:fast
// 20261224460000: a platform's share that was counted with the drawer goes back to its envelope. The real migration text over small stand-ins (invented people
// and amounts): request → review by another person, entries balance, 1119 unchanged, the rest of the surplus stays; who may not approve; the exact rollback.
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20261224460000_platform_surplus_repair', up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/platform-surplus-repair-live-rollback.sql');
const cut = (s, m) => s.split(`-- >>> ${m} >>>\n`)[1].split(`-- <<< ${m} <<<`)[0], id = n => '00000000-0000-4000-8000-0000000000' + n;
const [CASHIER, ASKER, KEEPER, HOLDER, OWNER, OTHER] = ['a1', 'a2', 'a3', 'a4', 'a5', 'a6'].map(id), MAIN = id('b1'), D1 = id('b2'), D2 = id('b3'), S1 = id('c1'), S2 = id('c2'), SM = id('c3'), C1 = id('d1'), C2 = id('d2'), H1 = id('e1'), H2 = id('e2'), BR = id('f1');
(async () => {
  assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
  const db = new PGlite();
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, name text, role text, active boolean default true);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function clinic_finance.allowed(a text) returns boolean language sql stable as $$ select public.has_role('financial_manager') or public.has_role('super_admin') $$;
    create function clinic_finance.require_access(a text) returns uuid language plpgsql stable as $$ begin if not clinic_finance.allowed(a) then raise exception 'no access'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.branch_visible(b uuid) returns boolean language sql stable as $$ select true $$;
    create function clinic_finance.lock_day() returns void language sql as $$ select pg_advisory_xact_lock(1) $$;
    create table clinic_finance.registers(id uuid primary key, name text, treasury_kind text, parent_register_id uuid, account_code text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text, opened_at timestamptz default now(), ended_at timestamptz, branch_id uuid default '${BR}');
    create table clinic_finance.cash_cases(id uuid primary key, shift_id uuid, difference numeric, status text default 'recorded', decision text, settle_status text, carried_duplicate boolean not null default false);
    create table clinic_finance.cross_shift_settlements(case_id uuid, amount numeric);
    create table clinic_finance.platform_handovers(id uuid primary key, from_shift uuid, total numeric, status text default 'in_transit', created_at timestamptz default now());
    create table clinic_finance.platform_custody(holder_id uuid, active boolean);
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid, unique(source, source_id));
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric, credit numeric);
    create table clinic_finance.audit(actor uuid not null, action text, entity_id uuid, detail jsonb);
    create function clinic_finance.t_cash_line() returns trigger language plpgsql as $$ begin if new.account = '1111' then select r.account_code into new.account from clinic_finance.entries e join clinic_finance.shifts s on s.id = e.shift_id join clinic_finance.registers r on r.id = s.register_id where e.id = new.entry_id; end if; return new; end $$;
    create trigger t before insert on clinic_finance.lines for each row execute function clinic_finance.t_cash_line();
    create function clinic_finance.case_settle_book(p_register uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.registers r on r.id = p_register and r.account_code = l.account $$;
    create function clinic_finance.cash_limit(p_shift uuid) returns numeric language sql stable as $$ select clinic_finance.case_settle_book((select register_id from clinic_finance.shifts where id = p_shift)) $$;
    create function clinic_finance.case_settle_amount(p_case uuid) returns numeric language sql stable as $$ select greatest(0, least(c.difference, -clinic_finance.case_settle_book(s.register_id))) from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id where c.id = p_case $$;
    create function clinic_finance.case_todo(p_case uuid) returns text language sql stable as $$ select case when c.settle_status in ('pending', 'approved') or c.decision = 'correct_records' or clinic_finance.case_settle_amount(c.id) <= 0 then null when c.status = 'decided' then 'settle' else 'decide' end from clinic_finance.cash_cases c where c.id = p_case $$;
    create function public.clinic_review_inbox() returns jsonb language sql stable as $$ select jsonb_build_object('visible', true, 'requests', coalesce(jsonb_agg(jsonb_build_object('source', 'cash_case', 'id', c.id, 'difference', c.difference, 'mine', false)), '[]'), 'counts', jsonb_build_object('requests', count(*), 'total', count(*))) from clinic_finance.cash_cases c where clinic_finance.case_todo(c.id) is not null $$;
    revoke all on function public.clinic_review_inbox() from public, anon; grant execute on function public.clinic_review_inbox() to authenticated;
    revoke all on function clinic_finance.case_settle_amount(uuid) from public, anon, authenticated;
    insert into public.admins(id, name, role) values ('${CASHIER}','كاشير','reception'),('${ASKER}','طالب','financial_manager'),('${KEEPER}','أمين','financial_manager'),('${HOLDER}','مسؤول','financial_manager'),('${OWNER}','مالك','super_admin'),('${OTHER}','محاسب','financial_manager');
    insert into clinic_finance.registers values ('${MAIN}','رئيسية','main',null,'M'),('${D1}','درج 1','collection','${MAIN}','D1'),('${D2}','درج 2','collection','${MAIN}','D2');
    insert into clinic_finance.shifts(id, register_id, cashier_id, status) values ('${S1}','${D1}','${CASHIER}','reviewed'),('${S2}','${D2}','${CASHIER}','reviewed'),('${SM}','${MAIN}','${KEEPER}','open');
    insert into clinic_finance.cash_cases(id, shift_id, difference, status, decision) values ('${C1}','${S1}',101.25,'recorded',null),('${C2}','${S2}',90,'decided','correct_records');
    insert into clinic_finance.platform_handovers(id, from_shift, total) values ('${H1}','${S1}',100),('${H2}','${S2}',50);
    insert into clinic_finance.platform_custody values ('${HOLDER}', true);
    insert into clinic_finance.lines values (null,'D1',0,101.25),(null,'D2',0,20),(null,'M',500,0),(null,'1119',150,0);`);
  const one = async (q, p) => (await db.query(q, p)).rows[0];
  const snap = async () => (await db.query(`select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, (select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance','public') order by 1`)).rows;
  const call = async (who, action, p = {}, tok = null) => { await db.query("select set_config('t.me', $1, false)", [who]); try { return (await one('select public.clinic_finance_platform_repair($1,$2::jsonb,$3) v', [action, JSON.stringify(p), tok])).v; } catch (e) { return { error: e.message, hint: e.hint }; } };
  const inbox = async who => { await db.query("select set_config('t.me', $1, false)", [who]); return (await one('select public.clinic_review_inbox() v')).v; };
  const bal = async a => Number((await one('select coalesce(sum(debit - credit),0) v from clinic_finance.lines where account=$1', [a])).v), T = n => '00000000-0000-4000-9000-0000000000' + n;
  const before = await snap();
  await db.exec(up); await assert.rejects(db.exec(up), /من قبل/); await db.exec('rollback');

  const L = await call(ASKER, 'list'); assert.deepEqual(L.map(x => [x.id, x.share, x.shortage, x.finished]).sort(), [[C1, 100, 0, false], [C2, 50, 30, true]]);
  assert.match((await call(CASHIER, 'list')).error, /no access/);
  let v = await inbox(ASKER); assert.deepEqual(v.requests[0].platform, { share: 100, shortage: 0, remainder: 1.25 });
  assert.match((await call(ASKER, 'request', { id: C1, note: 'x' }, T('01'))).error, /السبب/); assert.match((await call(ASKER, 'request', { id: C1, note: 'سبب' })).error, /مفتاح/);
  const q = await call(ASKER, 'request', { id: C1, note: 'سبب' }, T('01')); assert.equal(q.status, 'pending', q.error); assert.equal((await call(ASKER, 'request', { id: C1, note: 'سبب' }, T('01'))).id, q.id);
  assert.match((await call(OTHER, 'request', { id: C1, note: 'سبب' }, T('01'))).error, /مكرر/); assert.match((await call(OTHER, 'request', { id: C1, note: 'سبب' }, T('02'))).error, /متقدّم/);
  await assert.rejects(db.query(`update clinic_finance.cash_cases set settle_status='pending' where id='${C1}'`), /مستني موافقة/); await assert.rejects(db.query(`update clinic_finance.platform_handovers set status='received' where id='${H1}'`), /لسه في الخزينة/);
  v = await inbox(KEEPER); assert.deepEqual([v.requests.length, v.requests[0].source, v.requests[0].approve_blocked, v.counts.requests, v.counts.total], [1, 'platform_repair', null, 1, 1]);
  v = await inbox(ASKER); assert.deepEqual([v.requests[0].mine, v.counts.requests], [true, 0]); v = await inbox(HOLDER); assert.match(v.requests[0].approve_blocked, /لعهدتك/);

  const yes = { id: q.id, approve: true, shortage: 0 };
  assert.match((await call(ASKER, 'review', yes)).error, /غير اللي طلب/); assert.match((await call(OTHER, 'review', yes)).error, /ماسك الخزينة/); assert.match((await call(HOLDER, 'review', yes)).error, /لعهدتك/);
  await db.query('update clinic_finance.shifts set cashier_id=$1 where id=$2', [HOLDER, SM]); assert.match((await call(HOLDER, 'review', yes)).error, /لعهدتك/, 'not even while keeping the safe');
  await db.query("update public.admins set role='super_admin' where id=$1", [HOLDER]); assert.match((await call(HOLDER, 'review', yes)).error, /لعهدتك/, 'not even as super_admin'); await db.query("update public.admins set role='financial_manager' where id=$1", [HOLDER]);
  await db.query('update clinic_finance.shifts set cashier_id=$1 where id=$2', [KEEPER, SM]);
  await db.exec('update public.admins set active=false where id=\'' + HOLDER + "'"); assert.match((await call(KEEPER, 'review', yes)).error, /مسؤول شغّال/); await db.exec("update public.admins set active=true where id='" + HOLDER + "'");
  await db.exec("insert into clinic_finance.lines values (null,'M',0,450)"); assert.match((await call(KEEPER, 'review', yes)).error, /المتاح/); await db.exec("insert into clinic_finance.lines values (null,'M',450,0)");
  assert.equal((await call(KEEPER, 'review', { ...yes, shortage: 1 })).hint, 'stale'); assert.equal(Number((await one('select count(*) n from clinic_finance.entries')).n), 0, 'nothing posted by any refusal');
  assert.equal((await call(KEEPER, 'review', yes)).status, 'approved'); assert.equal((await call(KEEPER, 'review', yes)).status, 'approved'); assert.equal(Number((await one('select count(*) n from clinic_finance.entries')).n), 2);
  assert.deepEqual([await bal('M'), await bal('D1'), await bal('1119'), await bal('5227')], [400, -1.25, 150, 0]);
  assert.equal(Number((await one(`select clinic_finance.case_settle_amount('${C1}') v`)).v), 1.25); v = await inbox(ASKER); assert.deepEqual([v.requests.length, v.requests[0].source, v.requests[0].platform], [1, 'cash_case', undefined]);

  const q2 = await call(HOLDER, 'request', { id: C2, note: 'قديم' }, T('03')); assert.equal(q2.shortage, 30); assert.match((await call(KEEPER, 'review', { id: q2.id, approve: false })).error, /السبب/);
  assert.equal((await call(KEEPER, 'review', { id: q2.id, approve: false, note: 'لأ يعني' })).status, 'rejected'); const q3 = await call(HOLDER, 'request', { id: C2, note: 'قديم' }, T('04'));
  assert.equal((await call(OWNER, 'review', { id: q3.id, approve: true, shortage: 30 })).status, 'approved'); assert.deepEqual([await bal('M'), await bal('D2'), await bal('1119'), await bal('5227')], [350, 0, 150, 30]);
  await db.query("update clinic_finance.platform_handovers set status='received'");
  assert.equal((await one("select has_table_privilege('authenticated','clinic_finance.platform_repairs','select') v")).v, false);

  await assert.rejects(db.exec(down), /ممنوع/, 'an approved repair is in the books'); await db.exec('rollback'); await db.exec('delete from clinic_finance.platform_repairs'); await db.exec(down);
  assert.deepEqual(await snap(), before, 'the rollback restores every function and grant exactly');
  console.log('platform surplus repair: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });

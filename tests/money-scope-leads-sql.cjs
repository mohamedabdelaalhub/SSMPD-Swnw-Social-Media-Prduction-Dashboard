// ci:fast
// «فصل الأرقام المالية» PR1 (20261201140000, PGlite): the REAL migration + rollback over the real setup.sql / 20261125150000
// lead_invoices policies.
//   money_scope(): all for super / GM / financial manager / accountant (primary OR extra role), reception for reception, none for
//     every other role — an extra finance role wins.
//   lead_collected: customer service (assigned lead) gets the visit count only, reception / GM keep the amount.
//   lead_invoices direct SELECT: customer service and a non-finance archive-grant holder no longer read rows (amounts); reception,
//     GM, and an archive-grant holder with an extra finance role still do.
//   lead_invoice_rows: the same people as before see the invoices; the amount only for money scopes; a lead not assigned to
//     a plain customer-service employee is still refused.
//   lead_revenue_summary: refused for customer service / reception / page manager, passes the guard for accountant + FM.
//   Rollback restores the old behaviour.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception;
    create table public.admins(id uuid primary key, role text, active boolean default true, has_leads_archive_access boolean default false);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.is_super() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
    create function public.can_access_leads() returns boolean language sql stable security definer as $$
      select public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')$$;
    create function public.has_leads_archive_grant() returns boolean language sql stable security definer as $$
      select coalesce((select has_leads_archive_access from public.admins where id=public.my_admin_id() and active), false)$$;
    create table public.leads(id uuid primary key, assigned_to uuid, current_status text default 'new');
    create table public.lead_invoices(id uuid primary key default gen_random_uuid(), lead_id uuid, amount numeric, service_name text, uploaded_by uuid, uploaded_at timestamptz default now());
    create function clinic_reception.lead_revenue_rows(p_from date, p_to date) returns table(lead_id uuid, appointment_id uuid, collected numeric, last_at timestamptz)
      language sql stable as $$select '10000000-0000-0000-0000-000000000001'::uuid, '20000000-0000-0000-0000-000000000001'::uuid, 1200::numeric, now()$$;
    create function clinic_reception.lead_supply_rows(p_from date, p_to date) returns table(x int) language sql as $$select 1$$;
    grant usage on schema clinic_reception to authenticated;
    grant select on public.leads, public.lead_invoices to authenticated;`);
  // the pre-PR functions + policies, exactly as live
  const lc = fs.readFileSync('supabase/migrations/20261129200000_lead_revenue.sql', 'utf8').split('\n').slice(136, 154).join('\n');
  assert.match(lc, /^create function public\.lead_collected/);
  const lrs = fs.readFileSync('supabase/migrations/20261201120000_lead_net_ads_supplies.sql', 'utf8').split('\n').slice(75, 151).join('\n');
  assert.match(lrs, /^create or replace function public\.lead_revenue_summary/);
  const setup = fs.readFileSync('supabase/setup.sql', 'utf8');
  const i = setup.lastIndexOf('create policy "lead_invoices select"');
  await db.exec(lc + '\n' + lrs + '\nalter table public.lead_invoices enable row level security;\n' + setup.slice(i, setup.indexOf(';', i) + 1) +
    '\ncreate policy "leads archive grant select" on public.lead_invoices for select to authenticated using (public.has_leads_archive_grant());');

  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const L1 = '10000000-0000-0000-0000-000000000001', L2 = '10000000-0000-0000-0000-000000000002';
  const P = { cs: U('01'), cs2: U('02'), rec: U('03'), gm: U('04'), acc: U('05'), fm: U('06'), pm_grant: U('07'), nurse_acc: U('08'), pm_grant_acc: U('09'), super: U('10'), nurse: U('11') };
  await db.exec(`insert into public.admins values
    ('${P.cs}','customer_service',true,false),('${P.cs2}','customer_service',true,false),('${P.rec}','reception',true,false),('${P.gm}','general_manager',true,false),
    ('${P.acc}','accountant',true,false),('${P.fm}','financial_manager',true,false),('${P.pm_grant}','page_manager',true,true),('${P.nurse_acc}','nursing',true,false),
    ('${P.pm_grant_acc}','page_manager',true,true),('${P.super}','super_admin',true,false),('${P.nurse}','nursing',true,false);
    insert into public.admin_extra_roles values ('${P.nurse_acc}','accountant'),('${P.pm_grant_acc}','financial_manager');
    insert into public.leads values ('${L1}','${P.cs}','service_done'),('${L2}','${P.cs2}','booked');
    insert into public.lead_invoices(lead_id,amount,service_name,uploaded_by) values ('${L1}',750,'كشف جلدية','${P.cs}');`);
  const as = async (who, sql) => { await db.exec(`reset role; select set_config('test.admin','${who}',false); set role authenticated;`); try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); } };
  const invCount = async (who) => (await as(who, `select count(*)::int n from public.lead_invoices`))[0].n;

  // before: the leaks this PR closes
  assert.equal((await as(P.cs, `select public.lead_collected('${L1}') v`))[0].v.collected, 1200, 'before: CS reads the collected amount');
  assert.equal(await invCount(P.cs), 1, 'before: CS reads the invoice amount directly');
  assert.equal(await invCount(P.pm_grant), 1, 'before: page manager with the archive grant reads invoice amounts');
  await assert.rejects(() => as(P.acc, `select public.lead_revenue_summary(null,null,'agent')`), /للمدير العام ومدير النظام فقط/, 'before: accountant refused');

  const M = fs.readFileSync('supabase/migrations/20261201140000_money_scope_leads.sql', 'utf8');
  const LIVE = fs.readFileSync('tests/money-scope-leads-live-rollback.sql', 'utf8');
  const migBody = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;'));
  const liveBody = LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<'));
  assert.equal(liveBody.trim(), migBody.trim(), 'live dry-run carries the exact migration body');
  assert.match(LIVE, /\nrollback;\s*$/, 'live dry-run ends in rollback');
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/, 'second run refused');
  await db.exec('rollback');

  // money_scope
  const scope = async (who) => (await as(who, 'select public.money_scope() s'))[0].s;
  for (const [k, want] of [['cs', 'none'], ['rec', 'reception'], ['gm', 'all'], ['acc', 'all'], ['fm', 'all'], ['super', 'all'], ['pm_grant', 'none'],
    ['nurse', 'none'], ['nurse_acc', 'all'], ['pm_grant_acc', 'all']]) assert.equal(await scope(P[k]), want, 'money_scope ' + k);
  assert.equal((await as('', 'select public.money_scope() s'))[0].s, 'none', 'no admin → none');

  // lead_collected
  const cs = (await as(P.cs, `select public.lead_collected('${L1}') v`))[0].v;
  assert.deepEqual(cs, { visits: 1, money_hidden: true }, 'CS: visit count only (no amount, no payment date)');
  for (const k of ['rec', 'gm', 'super']) {
    const v = (await as(P[k], `select public.lead_collected('${L1}') v`))[0].v;
    assert.equal(v.collected, 1200, k + ' keeps the amount'); assert.ok(v.last_collected_at, k + ' keeps the date');
  }
  await assert.rejects(() => as(P.cs2, `select public.lead_collected('${L1}')`), /مش متاح لحسابك/, 'another CS still refused');

  // lead_invoices direct SELECT
  for (const [k, n] of [['cs', 0], ['pm_grant', 0], ['nurse', 0], ['rec', 1], ['gm', 1], ['super', 1], ['pm_grant_acc', 1]]) assert.equal(await invCount(P[k]), n, 'direct lead_invoices rows: ' + k);

  // lead_invoice_rows
  const rows = async (who, lead) => (await as(who, `select public.lead_invoice_rows('${lead || L1}') r`))[0].r;
  let r = await rows(P.cs);
  assert.equal(r.length, 1); assert.equal(r[0].service_name, 'كشف جلدية'); assert.ok(!('amount' in r[0]), 'CS: no amount'); assert.ok(r[0].uploaded_at);
  r = await rows(P.pm_grant); assert.equal(r.length, 1); assert.ok(!('amount' in r[0]), 'page manager (grant): no amount');
  for (const k of ['rec', 'gm', 'super', 'pm_grant_acc']) assert.equal(Number((await rows(P[k]))[0].amount), 750, k + ': amount');
  await assert.rejects(() => rows(P.cs2), /مش متاح لحسابك/, 'lead not assigned to this CS: refused as before');
  await assert.rejects(() => rows(P.nurse), /لا توجد صلاحية/, 'no leads access: refused');
  assert.deepEqual(await rows(P.cs2, L2), [], 'own lead without invoices: empty list');

  // lead_revenue_summary guard
  for (const k of ['cs', 'rec', 'pm_grant', 'nurse']) await assert.rejects(() => as(P[k], `select public.lead_revenue_summary(null,null,'agent')`), /متاحة للإدارة والحسابات فقط/, k + ' refused');
  for (const k of ['acc', 'fm', 'nurse_acc']) {
    // passes the guard (the body then needs the real revenue helpers, which this fixture does not have)
    await assert.rejects(() => as(P[k], `select public.lead_revenue_summary(null,null,'agent')`), (e) => !/متاحة/.test(e.message), k + ' passes the guard');
  }

  // rollback
  await db.exec(fs.readFileSync('supabase/rollbacks/20261201140000_money_scope_leads.rollback.sql', 'utf8'));
  assert.equal((await as(P.cs, `select public.lead_collected('${L1}') v`))[0].v.collected, 1200, 'rollback: old lead_collected');
  assert.equal(await invCount(P.cs), 1, 'rollback: old policy');
  assert.equal((await db.query(`select to_regprocedure('public.money_scope()') p, to_regprocedure('public.lead_invoice_rows(uuid)') q`)).rows[0].p, null, 'rollback drops money_scope');
  await assert.rejects(() => as(P.acc, `select public.lead_revenue_summary(null,null,'agent')`), /للمدير العام ومدير النظام فقط/, 'rollback: old guard');
  console.log('PASS money scope + leads (PGlite, real migration/rollback): money_scope per role incl. extra finance roles; lead_collected visits-only for CS; lead_invoices rows hidden from CS / non-finance grant; lead_invoice_rows same visibility, amount only for money roles; lead_revenue_summary open to accountant + FM; rollback.');
})().catch((e) => { console.error(e); process.exit(1); });

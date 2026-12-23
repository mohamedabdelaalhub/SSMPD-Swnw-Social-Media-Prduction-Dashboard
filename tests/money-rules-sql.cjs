// ci:fast
// 20261224020000: the 7 rules that followed a renamed function call public.money_scope() again; dry run = migration; nightly query.
const fs = require('fs'), path = require('path'), assert = require('assert');
const { PGlite } = require('@electric-sql/pglite');
const read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const mig = read('supabase/migrations/20261224020000_money_rules_function.sql'), dry = read('tests/money-rules-live-rollback.sql');
const block = s => /do \$\$\ndeclare r record;[\s\S]*?end \$\$;/.exec(s)[0];
assert.strictEqual(block(dry), block(mig), 'the dry run carries the migration');
const TABLES = ['ad_campaigns', 'media_buyer_plans', 'media_buyer_actions', 'meta_ad_performance_lifetime', 'contracting_partner_transactions', 'contracting_settlements', 'lead_invoices'];
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create schema auth; grant usage on schema public, auth to authenticated;
    create function auth.uid() returns uuid language sql stable as $$ select (nullif(current_setting('request.jwt.claims', true), '')::json->>'sub')::uuid $$;
    create table public.admins(user_id uuid, role text, active boolean);
    insert into public.admins values ('00000000-0000-4000-8000-000000000001', 'super_admin', true), ('00000000-0000-4000-8000-000000000002', 'reception', true), ('00000000-0000-4000-8000-000000000003', 'approver', true);
    grant select on public.admins to authenticated;
    create function public.money_scope() returns text language sql stable security definer as
      $$ select case when exists (select 1 from public.admins where user_id = auth.uid() and role = 'super_admin') then 'all' else 'none' end $$;`);
  for (const t of TABLES) {
    const name = /^(contracting)/.test(t) ? 'contracting_security_select' : t === 'lead_invoices' ? 'leads archive grant select' : 'money roles read ' + t;
    await db.exec(`create table public.${t}(id int); insert into public.${t} values (1); alter table public.${t} enable row level security; grant select, update on public.${t} to authenticated;
      create policy "writers ${t}" on public.${t} for update to authenticated using (auth.uid() is not null and exists (select 1 from public.admins a where a.user_id = auth.uid() and a.role in ('super_admin', 'approver')));
      create policy "${name}" on public.${t} for select to authenticated using (public.money_scope() = 'all');`);
  }
  // the fault, as 20261218610000 made it
  await db.exec(`alter function public.money_scope() rename to money_scope_before_supervisor;
    create function public.money_scope() returns text language sql stable security definer as $$ select public.money_scope_before_supervisor() $$;
    revoke all on function public.money_scope_before_supervisor() from public, authenticated;`);
  const rows = async () => (await db.query(read('tests/policy-function-grants-live.sql'))).rows.length;
  const grid = async () => { const r = await db.exec(dry); return r.filter(x => x.fields.some(f => f.name === 'before')).pop().rows; };
  assert.strictEqual(await rows(), 7);
  const g = await grid();
  assert.strictEqual(g.length, 56);
  for (const r of g) {
    const write = r.tbl.endsWith('(write)'), after = r.who === 'super_admin' ? '1' : '0';
    if (!write) assert.deepStrictEqual([r.before, r.after], ['42501', after], r.who + ' ' + r.tbl);
    // a writer without money rights: no error, but nothing is saved (the read rule hides the row)
    else assert.strictEqual(r.after, after, r.who + ' ' + r.tbl);
    if (write && r.who !== 'no staff row' && r.who !== 'reception') assert.strictEqual(r.before, '42501', r.who + ' ' + r.tbl);
  }
  assert.strictEqual(await rows(), 7, 'the dry run rolled back');
  await db.exec(mig);
  assert.strictEqual(await rows(), 0);
  await db.exec(read('supabase/rollbacks/20261224020000_money_rules_function.rollback.sql'));
  assert.strictEqual(await rows(), 7);
  console.log('money-rules-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });

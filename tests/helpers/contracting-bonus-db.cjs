// PGlite with the pieces the contracting bonus stands on: accounts, entities and branches, contracting entities and contracts, and the reception / accounts tables it reads.
// Two entities (a clinic with TWO branches, a hospital with one), so nothing may lean on «one branch per entity». Every name and every rate here is invented.
// The time comes from a setting (db.at('2027-02-10')) so months can be closed.
const fs = require('fs'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20270103510000_contracting_bonus.sql'), RB = R('supabase/rollbacks/20270103510000_contracting_bonus.rollback.sql');
const cut = (s, a, b) => s.slice(s.indexOf('-- >>> ' + a + ' >>>') + a.length + 12, s.indexOf('-- <<< ' + b + ' <<<')).trim();
const id = (k, n) => `${k}0000000-0000-4000-9000-${String(n).padStart(12, '0')}`;
const CLINIC = 'e1000000-0000-4000-8000-000000000001', HOSPITAL = 'e1000000-0000-4000-8000-000000000002', B1 = id('b', 1), B2 = id('b', 2), H1 = id('b', 3);
// owner approves; gm sees the clinic only; gmH the hospital only; e1..e3 the clinic team; h1 the hospital team; nurse = no contracting role
const WHO = { owner: 1, director: 2, gm: 3, gmH: 4, e1: 5, e2: 6, e3: 7, h1: 8, nurse: 9 };
const NAMES = { 1: 'المالك التجريبي', 2: 'مدير طبي تجريبي', 3: 'مدير تجريبي 1', 4: 'مدير تجريبي 2', 5: 'موظف تجريبي 1', 6: 'موظف تجريبي 2', 7: 'موظف تجريبي 3', 8: 'موظف تجريبي 4', 9: 'تمريض تجريبي' };
const ROLE = { 1: 'super_admin', 2: 'super_admin', 3: 'general_manager', 4: 'general_manager', 5: 'contract_manager', 6: 'contract_manager', 7: 'contract_manager', 8: 'contract_manager', 9: 'nursing' };
const STEPS = [{ from: 75, cash: 1, credit: 0.5 }, { from: 90, cash: 2, credit: 1 }, { from: 100, cash: 3, credit: 1.5 }];   // invented rates
const RATES = { starts_on: '2027-01-01', steps: STEPS, deduct_fees: false, deduct_supplies: false, clawback: true, activation_min: 300, activation_max: 900, activation_after: 10000, activation_rule: 'min' };

async function boot({ migrate = true } = {}) {
  const db = new PGlite(); let n = 1000;
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema auth;
    create function public.tnow() returns timestamptz language sql stable as $$ select coalesce(nullif(current_setting('test.now', true), '')::timestamptz, now()) $$;
    create table public.admins(id uuid primary key, user_id uuid unique, name text, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    insert into public.admins select * from (values ${Object.keys(NAMES).map(k => `('${id('a', k)}'::uuid, '${id('d', k)}'::uuid, '${NAMES[k]}', '${ROLE[k]}')`)}) v(a, b, c, d);
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() and active $$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = p) or exists (select 1 from public.admin_extra_roles where admin_id = public.my_admin_id() and role = p) $$;
    create table public.report_target_approvers(admin_id uuid); insert into public.report_target_approvers values ('${id('a', 1)}');
    create function public.report_target_is_approver() returns boolean language sql stable security definer as $$ select exists (select 1 from public.report_target_approvers where admin_id = public.my_admin_id()) $$;
    create table public.inventory_branches(id uuid primary key, name text); insert into public.inventory_branches values ('${B1}', 'فرع 1'), ('${B2}', 'فرع 2'), ('${H1}', 'فرع 3');
    insert into public.inventory_branches values ('${id('b', 7)}', 'إدارة');
    create table public.branch_settings(branch_id uuid primary key, kind text, is_default boolean, doc_prefix text); insert into public.branch_settings values ('${B1}', 'branch', true, null), ('${H1}', 'branch', false, 'ZM'), ('${id('b', 7)}', 'group_office', false, 'GR');
    create table clinic_finance.lines(debit numeric, credit numeric); create table clinic_finance.shifts(id uuid, status text);
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${B1}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid);
    insert into public.admin_branches values ('${id('a', 3)}', '${B2}'), ('${id('a', 4)}', '${H1}'), ('${id('a', 5)}', '${B1}'), ('${id('a', 7)}', '${B2}'), ('${id('a', 8)}', '${H1}');
    create function public.can_see_branch(p uuid) returns boolean language sql stable security definer as $$ select public.has_role('super_admin') or exists (select 1 from public.admin_branches where admin_id = public.my_admin_id() and branch_id = p) $$;
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.active_branch_id() returns uuid language sql stable security definer as $$ select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and public.can_see_branch(a.branch_id)),
      case when public.has_role('super_admin') or public.my_admin_id() is null then null else (select case when count(*) = 0 then public.default_branch_id() when count(*) = 1 then (array_agg(branch_id))[1] end from public.admin_branches where admin_id = public.my_admin_id()) end) $$;
    create table public.contracting_entities(id uuid primary key, name text, branch_id uuid, entity_kind text, merged_into uuid);
    create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid, start_date date, status text default 'active');
    create function clinic_reception.business_day(p timestamptz) returns date language sql immutable as $$ select ((p at time zone 'Africa/Cairo') - interval '4 hours')::date $$;
    create function public.staff_bd_lo(p date) returns timestamptz language sql stable as $$ select (p::timestamp + interval '4 hours') at time zone 'Africa/Cairo' $$;
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid); insert into clinic_reception.workspaces values ('${B1}', 'live', '${B1}'), ('${B2}', 'live', '${B2}'), ('${H1}', 'live', '${H1}'), ('${id('e', 9)}', 'trial', '${B1}');
    create table clinic_reception.entities(id uuid primary key, contracting_entity_id uuid);
    create table clinic_reception.appointments(id uuid primary key, payer_entity_id uuid, payer_contract_id uuid); create table clinic_reception.visits(id uuid primary key, appointment_id uuid);
    create table clinic_reception.orders(id uuid primary key, fee numeric default 0, cost numeric default 0);
    create table clinic_reception.invoices(id uuid primary key, workspace_id uuid, visit_id uuid, order_id uuid, amount numeric(14,2), payer_amount numeric(14,2) default 0);
    create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(), workspace_id uuid, invoice_id uuid, source text, amount numeric(14,2), created_at timestamptz);
    create table clinic_reception.requests(id uuid primary key default gen_random_uuid(), workspace_id uuid, kind text, subject_id uuid, amount numeric(14,2), status text, created_at timestamptz);
    create table clinic_reception.journal(id uuid primary key default gen_random_uuid(), workspace_id uuid, source text, source_id uuid, created_at timestamptz);
    create table clinic_reception.claims(id uuid primary key, workspace_id uuid, invoice_id uuid, entity_id uuid, amount numeric(14,2));
    create table clinic_finance.invoices(id uuid primary key, branch_id uuid); create table clinic_finance.entity_service_invoices(invoice_id uuid, entity_id uuid);
    create table clinic_finance.insurance_claims(id uuid primary key, invoice_id uuid, desk_claim_id uuid, contract_id uuid, amount numeric(14,2), status text);
    create table clinic_finance.insurance_claim_receipts(id uuid primary key default gen_random_uuid(), claim_id uuid, amount numeric(14,2), created_at timestamptz);
    create table clinic_finance.insurance_actions(id uuid primary key default gen_random_uuid(), claim_id uuid, kind text, amount numeric(14,2), status text, created_at timestamptz, reviewed_at timestamptz);
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text);
    create function clinic_finance.desk_claim_branch(p uuid) returns uuid language sql stable as $$ select w.branch_id from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id where c.id = p $$;
    create function clinic_finance.claim_due(p uuid) returns numeric language sql stable as $$ select k.amount - coalesce((select sum(amount) from clinic_finance.insurance_claim_receipts where claim_id = k.id), 0) - coalesce((select sum(amount) from clinic_finance.insurance_actions where claim_id = k.id and status = 'approved'), 0) from clinic_finance.insurance_claims k where k.id = p $$;
    create function clinic_finance.order_direct_costs(p_order uuid, out fees numeric, out cuts numeric, out supplies numeric) language sql stable as $$ select coalesce((select fee from clinic_reception.orders where id = p_order), 0), 0::numeric, coalesce((select cost from clinic_reception.orders where id = p_order), 0) $$;
    create function public.ro_wall() returns trigger language plpgsql as $$ begin return coalesce(new, old); end $$;
    create function public.ro_wall_attach() returns integer language plpgsql as $$ declare r record; n int := 0; begin
      for r in select x.nspname, c.relname from pg_class c join pg_namespace x on x.oid = c.relnamespace where c.relkind = 'r' and x.nspname not in ('pg_catalog', 'information_schema', 'auth') and x.nspname !~ '^pg_' and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall') loop
        execute format('create trigger _ro_wall before insert or update or delete on %I.%I for each row execute function public.ro_wall()', r.nspname, r.relname); n := n + 1; end loop; return n; end $$;
    select public.ro_wall_attach();`);
  db.sql = MIG.replace(/\bnow\(\)/g, 'public.tnow()'); if (migrate) { await db.exec(db.sql); await db.exec(`insert into contracting_bonus.entity_branches values ('${B2}', '${CLINIC}')`); }   // the clinic's second branch: a row
  const at = d => (d.length === 10 ? d + 'T12:00' : d), ts = d => `('${at(d)}'::timestamp at time zone 'Africa/Cairo')`, uid = k => id(k, ++n);
  db.q = async (s, a) => (await db.query(s, a)).rows;
  db.at = d => db.query(`select set_config('test.now', $1, false)`, [new Date(at(d) + ':00Z').toISOString()]);
  db.as = who => db.query(`select set_config('test.uid', $1, false)`, [who ? id('d', WHO[who]) : '']);
  // the branch picked at the top of the page (null = all). db.follow: a call that names an entity is made from a branch of it, as the page does; false = the branch stays as picked
  db.pick = (who, branch) => db.query('insert into public.admin_active_branch values ($1, $2) on conflict (admin_id) do update set branch_id = excluded.branch_id', [id('a', WHO[who]), branch]); db.follow = true;
  // as a signed-in browser: the role «authenticated» and only the public functions
  db.rpc = async (name, args) => { args = args || {}; const k = Object.keys(args); if (db.follow && args.p_org) await db.query('insert into public.admin_active_branch select public.my_admin_id(), (select b.branch_id from contracting_bonus.entity_branches b where b.org_id = $1 and public.can_see_branch(b.branch_id) limit 1) where public.has_role($2) on conflict (admin_id) do update set branch_id = excluded.branch_id', [args.p_org, 'super_admin']); await db.exec('set role authenticated');
    try { return (await db.query(`select public.${name}(${k.map((x, i) => `${x} => $${i + 1}`).join(', ')}) v`, k.map(x => (args[x] && typeof args[x] === 'object' ? JSON.stringify(args[x]) : args[x])))).rows[0].v; } finally { await db.exec('reset role'); } };
  db.act = (org, a, p) => db.rpc('contracting_bonus_act', { p_org: org, p_action: a, p: p || {} });
  db.board = (org, m) => db.rpc('contracting_bonus_board', { p_org: org, p_month: m || null });
  db.my = (org, m) => db.rpc('contracting_bonus_my', { p_org: org, p_month: m || null });
  db.entity = async (name, branch = B1) => { const e = uid('1'); await db.query(`insert into public.contracting_entities values ($1, $2, $3, 'contracted')`, [e, name, branch]); await db.query('insert into clinic_reception.entities values ($1, $1)', [e]); return e; };
  db.contract = async (e, start, status = 'active') => (await db.q('insert into public.contracting_entity_contracts(entity_id, start_date, status) values ($1, $2, $3) returning id', [e, start, status]))[0].id;
  // a visit through an entity: an invoice, and what the patient paid (none when paid = 0)
  db.visit = async (e, amount, paid, day, { ws = B1, fee = 0, cost = 0, claim = 0, source = 'payment' } = {}) => { const i = uid('2');
    await db.query('insert into clinic_reception.appointments values ($1, $2)', [i, e]); await db.query('insert into clinic_reception.visits values ($1, $1)', [i]); await db.query('insert into clinic_reception.orders values ($1, $2, $3)', [i, fee, cost]);
    await db.query('insert into clinic_reception.invoices values ($1, $2, $1, $1, $3, $4)', [i, ws, amount, claim]); if (paid) await db.pay(i, paid, day, { ws, source }); return i; };
  db.pay = (i, a, day, { ws = B1, source = 'payment' } = {}) => db.query(`insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount, created_at) values ($1, $2, $3, $4, ${ts(day)})`, [ws, i, source, a]);
  db.credit = async (i, a, asked, approved, { ws = B1, kind = 'credit_note', status = 'approved' } = {}) => { const r = uid('3'); await db.query(`insert into clinic_reception.requests values ($1, $2, $3, $4, $5, $6, ${ts(asked)})`, [r, ws, kind, i, a, status]);
    if (status === 'approved') await db.query(`insert into clinic_reception.journal(workspace_id, source, source_id, created_at) values ($1, $2, $3, ${ts(approved)})`, [ws, kind, r]); };
  // a desk claim linked to the accounts, and what the entity paid of it
  db.claim = async (e, amount, ws = B1, o = {}) => { const i = await db.visit(e, amount, 0, null, { ws, claim: amount, ...o }), k = uid('4'); await db.query('insert into clinic_reception.claims values ($1, $2, $1, $3, $4)', [i, ws, e, amount]);
    await db.query(`insert into clinic_finance.insurance_claims values ($1, null, $2, null, $3, 'open')`, [k, i, amount]); return k; };
  db.receipt = (k, a, day) => db.query(`insert into clinic_finance.insurance_claim_receipts(claim_id, amount, created_at) values ($1, $2, ${ts(day)})`, [k, a]);
  db.admin = who => id('a', WHO[who]);
  // approved rates, the team, approved targets, and the switch on
  db.start = async (org, team, { rates = {}, on = true } = {}) => { await db.as('owner'); await db.act(org, 'rates_save', { ...RATES, ...rates });
    const v = (await db.rpc('contracting_bonus_setup', { p_org: org })).versions.find(x => x.status === 'pending'); await db.act(org, 'rates_decide', { id: v.id, ok: true });
    for (const [who, t] of Object.entries(team)) { await db.act(org, 'member', { admin_id: db.admin(who) }); if (t) await db.act(org, 'target', { admin_id: db.admin(who), month: '2027-01-01', amount: String(t) }); }
    if (on) await db.act(org, 'switch', { on: true }); };
  db.give = (org, e, who, from = '2027-01-01') => db.act(org, 'assign', { entity_id: e, admin_id: who ? db.admin(who) : '', from_day: from });
  await db.at('2027-01-20'); return db;
}
module.exports = { boot, MIG, RB, cut, id, CLINIC, HOSPITAL, B1, B2, H1, STEPS, RATES, NAMES };

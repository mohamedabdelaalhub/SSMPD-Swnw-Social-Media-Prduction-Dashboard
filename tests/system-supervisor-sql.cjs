// ci:fast
// 20261218610000 «مشرف النظام (اطّلاع فقط)» (base role system_supervisor) on PGlite: stubs of the reception / finance gates + the REAL edit-requests migration.
// Proves: the key is accepted as a BASE role only; only the super admin changes sup_money / sup_patients; every app table gets the _ro_wall trigger (also a table
// created later); a supervisor READS the live reception snapshot (patients masked unless sup_patients, no catalog write), the finance snapshot only with sup_money
// (payroll stripped) and every staff edit request, but EVERY write is refused 42501 (RPC on live, direct table, finance, admins, set_status, other storage buckets);
// inside the TRAINING workspace his writes work, and a child-row write after a live access in the same transaction is refused; normal users and cron (no JWT)
// are untouched; second run refused; rollback restores everything; later migrations that create a table must call public.ro_wall_attach();
// live dry-run body = migration body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');
const MIG_FILE = '20261218610000_system_supervisor.sql';
const MIG = rd('supabase/migrations/' + MIG_FILE), RB = rd('supabase/rollbacks/20261218610000_system_supervisor.rollback.sql'), LIVE = rd('tests/system-supervisor-live-rollback.sql');
{ const i = LIVE.indexOf('<<<\n', LIVE.indexOf('-- >>> BEGIN migration body')) + 4, j = LIVE.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  const L = MIG.split('\n'), a = L.indexOf('begin;'), b = L.indexOf('commit;');
  assert.ok(a > 0 && b > a && L.lastIndexOf('begin;') === a && L.lastIndexOf('commit;') === b, 'migration: ONE short transaction (step a)');
  assert.equal(LIVE.slice(i, j), L.slice(a + 1, b).join('\n').replace(/\n+$/, ''), 'live body = migration step (a)');
  assert.match(L.slice(a, a + 2).join('\n'), /begin;\nset local lock_timeout = '2s';/, 'step (a) with lock_timeout 2s');
  assert.match(L.slice(b + 1).join('\n'), /^\s*(--[^\n]*\n\s*)*call public\.ro_wall_attach_all\(\);\s*$/, 'step (b) = the per-table procedure, after the commit, nothing else');
  assert.match(LIVE, /set local lock_timeout = '2s';\nset local statement_timeout = '300s';/, 'live test: lock / statement timeouts');
  assert.ok(!/select public\.ro_wall_attach\(\)/.test(LIVE), 'live test never walls every table at once');
  assert.match(LIVE, /\nrollback;\s*$/, 'live test ends in rollback');
  // deadlock-safe shape (main chat 10, 2026-12-19): three short transactions, all rolled back; T1 changes no existing table but one wall at a time;
  // T2 never locks admins / admin_extra_roles / storage.objects; only T3 runs section 7 (those three, held for its few statements)
  assert.equal((LIVE.match(/^begin;$/gm) || []).length, 3, 'live test: three transactions'); assert.equal((LIVE.match(/^rollback;$/gm) || []).length, 3, 'all rolled back');
  const [T1, TX2, T2] = LIVE.split('\nrollback;\n');
  assert.ok(!/lock table public\.admins|alter table public\.admins|on public\.admins for each|storage\.objects as restrictive/i.test(TX2.replace(/--[^\n]*/g, '')), 'transaction 2 takes no lock on admins / admin_extra_roles / storage.objects');
  { const p = TX2.indexOf('<<<\n', TX2.indexOf('-- >>> BEGIN step (a) without section 7')) + 4, q = TX2.indexOf('\n-- >>> END step (a) without section 7 <<<');
    const L = MIG.split('\n'), k7 = L.findIndex(l => l.startsWith('-- ===================================================================== 7.'));
    assert.equal(TX2.slice(p, q), L.slice(L.indexOf('begin;') + 1, k7).join('\n').replace(/\n+$/, ''), 'transaction 2 body = step (a) up to section 7, verbatim');
    assert.ok(/lock table public\.admins, public\.admin_extra_roles, storage\.objects in access exclusive mode nowait/.test(L.slice(k7).join('\n')), 'section 7 starts with the one NOWAIT lock');
    assert.ok(!/\b(alter table public\.(admins|admin_extra_roles)|on public\.(admins|admin_extra_roles) for each|on storage\.objects)\b/i.test(L.slice(0, k7).join('\n').replace(/--[^\n]*/g, '')), 'nothing before section 7 touches those three tables'); }
  assert.match(T1, /begin;\nset local lock_timeout = '100ms';\nset local statement_timeout = '300s';/, 'transaction 1 timeouts');
  assert.ok(!/alter table|add column|-- >>> BEGIN migration body/i.test(T1.replace(/--[^\n]*/g, '')), 'transaction 1 changes no existing table');
  const fx = T1.indexOf('<<<\n', T1.indexOf('-- >>> BEGIN wall functions')) + 4, fy = T1.indexOf('\n-- >>> END wall functions <<<');
  for (const blk of T1.slice(fx, fy).split(/\n(?=create function )/)) assert.ok(MIG.includes(blk), 'wall function verbatim from the migration: ' + blk.slice(0, 60));
  assert.match(T2, /-- >>> END migration body <<<\nset local lock_timeout = '100ms';/, 'transaction 2: short waits after the body');
  for (const m of LIVE.matchAll(/create trigger _ro_wall[^\n]*/g)) {
    const before = LIVE.slice(Math.max(0, m.index - 260), m.index);
    assert.ok(/lock table [^\n]* nowait/.test(before) || /-- >>> BEGIN migration body[\s\S]*$/.test(LIVE.slice(0, m.index)) && LIVE.indexOf('-- >>> END migration body <<<') > m.index, 'every live wall attach takes its table lock NOWAIT first'); }
  assert.match(MIG, /lock table public\.admins, public\.admin_extra_roles, storage\.objects in access exclusive mode nowait;/, 'step (a) takes its table locks in one NOWAIT statement');
  assert.ok(MIG.indexOf('in access exclusive mode nowait') < MIG.indexOf('7a. role key'), 'section 7 locks before its DDL'); }
// coverage of FUTURE tables: a migration after this one that creates a table must re-attach the wall (the event trigger may be missing on the server)
{ const dir = path.join(ROOT, 'supabase/migrations');
  const later = fs.readdirSync(dir).filter(f => f > MIG_FILE && /\bcreate\s+(unlogged\s+)?table\b/i.test(fs.readFileSync(path.join(dir, f), 'utf8')));
  // applied on the server BEFORE this file (applied live 2026-12-19 13:17Z) → step (b) walled their tables (978 / 978). Close list: nothing is added after that.
  const GRANDFATHERED = ['20261218900000_shift_checklist.sql', '20261218910000_shift_promo.sql'];
  // guarded, so it also works on a server where this migration is not applied yet
  const GUARD = /if\s+to_regprocedure\('public\.ro_wall_attach\(\)'\)\s+is\s+not\s+null\s+then\s+perform\s+public\.ro_wall_attach\(\);/i;
  const bad = later.filter(f => !GRANDFATHERED.includes(f) && !GUARD.test(fs.readFileSync(path.join(dir, f), 'utf8')));
  assert.deepEqual(bad, [], "a migration that creates a table must end with: do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$; (system supervisor write wall)"); }
// the key is mentioned by no other migration, and by no edge function allow-list
{ const dir = path.join(ROOT, 'supabase/migrations');
  assert.deepEqual(fs.readdirSync(dir).filter(f => f !== MIG_FILE && f !== '20270103530000_supervisor_one_entity.sql' && /system_supervisor/.test(fs.readFileSync(path.join(dir, f), 'utf8'))), [], 'key in no other migration');
  const fdir = path.join(ROOT, 'supabase/functions'), hits = [];
  for (const d of fs.readdirSync(fdir)) { const p = path.join(fdir, d); if (!fs.statSync(p).isDirectory()) continue;
    for (const f of fs.readdirSync(p)) if (/\.(ts|js)$/.test(f) && /system_supervisor/.test(fs.readFileSync(path.join(p, f), 'utf8'))) hits.push(d + '/' + f); }
  assert.deepEqual(hits, [], 'no edge function lets the supervisor in'); }

const U = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const acc = { SU: [U(1), U(101)], SUP: [U(2), U(102)], REC: [U(3), U(103)], GM: [U(4), U(104)], NUR: [U(5), U(105)] };
const WS_LIVE = U(901), WS_TRN = U(902), WS_OLD = U(903);
(async () => {
  const db = new PGlite();
  const ROLES = "'page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing','accountant','financial_manager'";
  await db.exec(`create role anon; create role authenticated; create role service_role; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create function auth.role() returns text language sql stable as $$ select nullif(current_setting('request.jwt.claim.role', true), '') $$;
    grant usage on schema auth to anon, authenticated, service_role; grant execute on all functions in schema auth to anon, authenticated, service_role;
    create schema storage; grant usage on schema storage to authenticated;
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner uuid);
    alter table storage.objects enable row level security; grant select, insert, update, delete on storage.objects to authenticated;
    create policy any_bucket_insert on storage.objects for insert to authenticated with check (true);
    create policy any_bucket_select on storage.objects for select to authenticated using (true);
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, created_at timestamptz default now(), name text, email text,
      constraint admins_role_check check (role in (${ROLES})));
    create table public.admin_extra_roles(admin_id uuid, role text, constraint admin_extra_roles_role_check check (role in (${ROLES})));
    create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins a where a.user_id=auth.uid() and a.active
      and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r))) $$;
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id=auth.uid() and active $$;
    grant execute on function public.has_role(text), public.my_admin_id() to authenticated;
    -- live guard (20261107180000): only the owner changes a role / active — the live dry-run fixture must act as the owner
    create function public.is_super() returns boolean language sql stable security definer as $$ select public.has_role('super_admin') $$;
    create function public.guard_admin_changes() returns trigger language plpgsql security definer as $$ begin
      if public.is_super() then return new; end if;
      if new.role is distinct from old.role or new.active is distinct from old.active then raise exception 'غير مسموح بتغيير الدور أو الحالة'; end if;
      return new; end $$;
    create trigger admins_guard before update on public.admins for each row execute function public.guard_admin_changes();
    grant select, update on public.admins to authenticated; grant select, insert, delete on public.admin_extra_roles to authenticated;
    create table public.login_sessions(id uuid primary key default gen_random_uuid(), admin_id uuid, login_at timestamptz default now());
    create table public.pricing_services(id uuid primary key default gen_random_uuid(), name text, base_price numeric);
    grant select, insert, update, delete on public.login_sessions, public.pricing_services to authenticated;
    insert into public.pricing_services(name, base_price) values ('كشف', 300);
    -- reception (stub of the live gate chain: live = role based, training = any active admin)
    create schema clinic_reception;
    create table clinic_reception.workspaces(id uuid primary key, mode text, training boolean default false, training_archived_at timestamptz, branch_id uuid);
    create table clinic_reception.patients(id uuid primary key default gen_random_uuid(), workspace_id uuid, file_no text, name text, phone text);
    create table clinic_reception.visit_lines(id uuid primary key default gen_random_uuid(), visit_ref text);   -- a child table WITHOUT workspace_id
    create table clinic_reception.catalog_sync(workspace_id uuid, at timestamptz default now());
    create table clinic_reception.catalog_read_syncs(workspace_id uuid primary key, synced_at timestamptz default now());   -- live: opening the snapshot records a sync
    create table clinic_reception.members(workspace_id uuid, admin_id uuid, capabilities text[]);
    insert into clinic_reception.workspaces values ('${WS_LIVE}', 'live', false, null, null), ('${WS_TRN}', 'trial', true, null, null), ('${WS_OLD}', 'trial', false, null, null);
    insert into clinic_reception.patients(workspace_id, file_no, name, phone) values ('${WS_LIVE}', '10234', 'مريض حقيقي', '01011112222'), ('${WS_TRN}', 'TRN-001', 'مريض تدريب 1', '01000000001');
    create function clinic_reception.ws_is_live(p uuid) returns boolean language sql stable security definer as $$ select exists(select 1 from clinic_reception.workspaces where id=p and mode='live') $$;
    create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language plpgsql security definer as $$ declare me uuid := public.my_admin_id(); begin
      if me is null then raise exception 'سجل الدخول' using errcode='42501'; end if;
      if exists(select 1 from clinic_reception.workspaces w where w.id=p_workspace and w.training and w.training_archived_at is null and w.mode='trial') and p_action in ('view','book','execute','collect') then return me; end if;
      if clinic_reception.ws_is_live(p_workspace) and (public.has_role('super_admin') or public.has_role('reception')) then return me; end if;
      raise exception 'ليس لديك صلاحية' using errcode='42501'; end $$;
    create function clinic_reception.is_pilot_participant() returns boolean language sql stable security definer as $$ select public.has_role('reception') or public.has_role('super_admin') $$;
    create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer as $$ begin insert into clinic_reception.catalog_sync(workspace_id) values (p_workspace); end $$;
    create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer as $$ begin perform clinic_reception.sync_catalog(p_workspace);
      insert into clinic_reception.catalog_read_syncs(workspace_id) values (p_workspace) on conflict (workspace_id) do update set synced_at = now(); end $$;
    create function public.clinic_reception_workspaces() returns jsonb language plpgsql security definer as $$ begin
      if not clinic_reception.is_pilot_participant() then return '[]'::jsonb; end if; return (select jsonb_agg(id) from clinic_reception.workspaces where mode='live'); end $$;
    create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_reception.access(p_workspace, 'view'); perform clinic_reception.sync_catalog_for_read(p_workspace);
      return jsonb_build_object('patients', (select jsonb_agg(jsonb_build_object('id', id, 'file_no', file_no, 'name', name, 'phone', phone)) from clinic_reception.patients where workspace_id=p_workspace),
        'services', jsonb_build_array(jsonb_build_object('name', 'كشف أسنان', 'price', 350))); end $$;
    create function public.clinic_reception_directory(p_workspace uuid, p_q text) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_reception.access(p_workspace, 'book');
      return (select jsonb_agg(jsonb_build_object('file_no', file_no, 'name', name, 'phone', phone)) from clinic_reception.patients where workspace_id=p_workspace); end $$;
    create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_reception.access(p_workspace, 'book');
      if p_action = 'add_line' then insert into clinic_reception.visit_lines(visit_ref) values (p_payload->>'ref'); return '{"ok":true}'; end if;
      update clinic_reception.patients set name = coalesce(p_payload->>'name', name) where workspace_id=p_workspace and file_no=p_payload->>'file_no'; return '{"ok":true}'; end $$;
    create function public.clinic_reception_mixed(p_live uuid, p_trn uuid) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_reception.access(p_live, 'view'); perform clinic_reception.access(p_trn, 'book');
      insert into clinic_reception.visit_lines(visit_ref) values ('mixed'); return '{}'; end $$;
    create function public.clinic_reception_training(p_action text default 'open') returns jsonb language plpgsql security definer as $$ declare me uuid := public.my_admin_id(); begin
      insert into clinic_reception.members values ('${WS_TRN}', me, array['view','book','execute','collect']); return jsonb_build_object('workspace_id', '${WS_TRN}'); end $$;
    grant execute on function public.clinic_reception_workspaces(), public.clinic_reception_snapshot(uuid, date, date), public.clinic_reception_directory(uuid, text),
      public.clinic_reception_command(uuid, text, jsonb, uuid), public.clinic_reception_mixed(uuid, uuid), public.clinic_reception_training(text) to authenticated;
    -- finance (stub of clinic_finance.allowed / require_access)
    create schema clinic_finance;
    create table clinic_finance.invoices(id uuid primary key default gen_random_uuid(), amount numeric, patient_name text);
    create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(), kind text, amount numeric);
    insert into clinic_finance.invoices(amount, patient_name) values (350, 'مريض حقيقي');
    insert into clinic_finance.business_requests(kind, amount) values ('payroll', 9000), ('asset', 1200);
    create function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer as $$
      select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager')) $$;
    create function clinic_finance.require_access(p_action text) returns uuid language plpgsql security definer as $$ begin
      if not clinic_finance.allowed(p_action) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501'; end if; return public.my_admin_id(); end $$;
    create function public.money_scope() returns text language sql stable security definer as $$
      select case when public.my_admin_id() is null then 'none' when public.has_role('super_admin') or public.has_role('general_manager') then 'all'
                  when public.has_role('reception') then 'reception' else 'none' end $$;
    grant execute on function public.money_scope() to authenticated, service_role;
    create function public.clinic_finance_snapshot(p_from date default current_date, p_to date default current_date, p_page integer default 0) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_finance.require_access('view');
      return jsonb_build_object('invoices', (select jsonb_agg(jsonb_build_object('amount', amount, 'patient_name', patient_name)) from clinic_finance.invoices),
        'business_requests', (select jsonb_agg(jsonb_build_object('kind', kind, 'amount', amount)) from clinic_finance.business_requests),
        'employment_contracts', '[{"salary":9000}]'::jsonb); end $$;
    create function public.clinic_finance_payroll_debt(p_action text default 'list', p_month date default current_date) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_finance.require_access('create'); return '{"rows":[{"salary":9000}]}'; end $$;
    create function public.clinic_finance_collect(p_invoice uuid, p_shift uuid, p_method text, p_amount numeric, p_reference text, p_token uuid) returns jsonb language plpgsql security definer as $$ begin
      perform clinic_finance.require_access('create'); update clinic_finance.invoices set amount = amount - p_amount where id = p_invoice; return '{}'; end $$;
    grant execute on function public.clinic_finance_snapshot(date, date, integer), public.clinic_finance_payroll_debt(text, date), public.clinic_finance_collect(uuid, uuid, text, numeric, text, uuid) to authenticated;
  `);
  await db.exec(rd('supabase/migrations/20261215400000_modification_requests.sql'));
  const add = (k, role) => db.exec(`insert into public.admins(id,user_id,role,name) values ('${acc[k][0]}','${acc[k][1]}','${role}','${k}')`);
  await add('SU', 'super_admin'); await add('REC', 'reception'); await add('GM', 'general_manager'); await add('NUR', 'nursing');   // NUR = the live test's supervisor fixture
  await assert.rejects(() => add('SUP', 'system_supervisor'), /admins_role_check/, 'before: key refused');

  // live dry-run on this stub first: every step PASS and nothing kept
  { const res = await db.exec(LIVE), tabs = res.filter(x => x.rows && x.rows.length && x.rows[0].result !== undefined), rows = tabs.flatMap(x => x.rows);
    assert.equal(tabs.length, 3, 'three result tables');
    if (process.env.SHOW_LIVE) console.table(rows);
    assert.deepEqual(rows.filter(r => !['PASS', 'INFO'].includes(r.result)), [], 'live dry-run: every step PASS');
    assert.ok(rows.length >= 12, 'live dry-run steps');
    for (const st of ['S0', 'G1', 'G2', 'G3', 'T3', 'W1', 'W2', 'W3', 'R2', 'M1', 'P1', 'P2', 'P3', 'X3']) assert.ok(rows.some(r => r.result === 'PASS' && r.step.startsWith(st + ' ')), 'live step ' + st + ' PASS');
    await assert.rejects(() => add('SUP', 'system_supervisor'), /admins_role_check/, 'dry-run kept nothing'); }

  const [STEP_A, STEP_B] = (() => { const k = MIG.indexOf('\ncommit;\n') + 9; return [MIG.slice(0, k), MIG.slice(k)]; })();
  await db.exec(STEP_A);
  // between the steps: tables unwalled → the role cannot be assigned
  assert.ok(await (async () => (await db.query('select public.ro_wall_missing() n')).rows[0].n > 0)(), 'step (a) attaches no wall');
  await assert.rejects(() => add('SUP', 'system_supervisor'), /قبل اكتمال حماية كل الجداول/, 'role refused while tables are unwalled');
  await db.exec(STEP_B);
  assert.equal((await db.query('select public.ro_wall_missing() n')).rows[0].n, 0, 'step (b) walls every table');
  // the read-only helpers the main chat runs: pre-flight (any time) and the post-apply check (all PASS / INFO now)
  { const pre = (await db.query(rd('tests/system-supervisor-preflight.sql'))).rows; assert.equal(pre.find(r => r.kind === 'verdict').waiting_on, 'GO', 'pre-flight verdict');
    const post = (await db.query(rd('tests/system-supervisor-post-apply-check.sql'))).rows;
    assert.deepEqual(post.filter(r => r.result === 'FAIL'), [], 'post-apply check: no FAIL'); assert.ok(post.filter(r => r.result === 'PASS').length >= 8, 'post-apply PASS rows');
    for (const f of ['tests/system-supervisor-preflight.sql', 'tests/system-supervisor-post-apply-check.sql'])
      assert.ok(!/\b(insert|update|delete|alter|create|drop|truncate|grant|revoke|call|set)\s/i.test(rd(f).replace(/--[^\n]*/g, '')), f + ' is read-only'); }
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused'); await db.exec('rollback');

  // every app table has the wall; platform schemas do not
  const unwalled = async () => (await db.query(`select n.nspname||'.'||c.relname t from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where c.relkind in ('r','p') and not c.relispartition and public.ro_wall_schema(n.nspname)
        and not exists (select 1 from pg_trigger g where g.tgrelid=c.oid and g.tgname='_ro_wall') order by 1`)).rows.map(r => r.t);
  assert.deepEqual(await unwalled(), [], 'every app table walled');
  assert.equal((await db.query(`select count(*)::int n from pg_trigger g join pg_class c on c.oid=g.tgrelid join pg_namespace n on n.oid=c.relnamespace where g.tgname='_ro_wall' and n.nspname in ('auth','storage')`)).rows[0].n, 0);
  await db.exec('create table public.after_migration(id int)');
  if ((await unwalled()).length) await db.exec('select public.ro_wall_attach()');   // no event trigger → the CI rule above
  assert.deepEqual(await unwalled(), [], 'a later table gets the wall');

  await add('SUP', 'system_supervisor');
  const as = async k => { await db.exec('reset role'); await db.query("select set_config('request.jwt.claim.sub', $1, false)", [k ? acc[k][1] : '']); if (k) await db.exec('set role authenticated'); };
  const q = async (sql, p) => (await db.query(sql, p)).rows;
  const one = async sql => Object.values((await q(sql))[0])[0];
  const ro = /حسابك للاطّلاع فقط|42501|غير متاحة|row-level security|ليس لديك صلاحية/;

  // base-role only; switches = super admin only
  await assert.rejects(() => db.exec(`insert into public.admin_extra_roles values ('${acc.REC[0]}','system_supervisor')`), /دور أساسي فقط/);
  await assert.rejects(() => db.exec(`insert into public.admin_extra_roles values ('${acc.SUP[0]}','reception')`), /لا يُجمع/);
  await as('GM'); await assert.rejects(() => db.exec(`update public.admins set sup_money = true where id='${acc.SUP[0]}'`), /المالك فقط/);
  await as('SUP'); await assert.rejects(() => db.exec(`update public.admins set sup_money = true where id='${acc.SUP[0]}'`), /المالك فقط|للاطّلاع فقط/);

  // supervisor, both switches OFF
  await as('SUP');
  assert.equal(await one('select public.is_supervisor()'), true);
  assert.equal((await one('select public.clinic_reception_workspaces()')).length, 1, 'sees the live workspace in the list');
  const snap = await one(`select public.clinic_reception_snapshot('${WS_LIVE}')`);
  assert.equal(snap.patients[0].name, '••••'); assert.equal(snap.patients[0].phone, '••••'); assert.equal(snap.patients[0].file_no, '10234', 'file number stays');
  assert.equal(snap.services[0].name, 'كشف أسنان', 'service names are not masked');
  assert.equal((await one(`select public.clinic_reception_directory('${WS_LIVE}', '')`))[0].name, '••••', 'directory (a "book" read) works, masked');
  await as(null); assert.equal(await one('select count(*)::int from clinic_reception.catalog_sync'), 0, 'his snapshot did not sync the catalog');
  assert.equal(await one('select count(*)::int from clinic_reception.catalog_read_syncs'), 0, 'nor record a read sync'); await as('SUP');
  await assert.rejects(() => db.query(`select public.clinic_reception_command('${WS_LIVE}', 'rename', '{"file_no":"10234","name":"x"}', gen_random_uuid())`), /حسابك للاطّلاع فقط/, 'live write refused by the wall');
  await assert.rejects(() => db.query(`select public.clinic_reception_command('${WS_LIVE}', 'add_line', '{"ref":"x"}', gen_random_uuid())`), /حسابك للاطّلاع فقط/, 'live child row refused');
  await assert.rejects(() => db.exec(`update public.pricing_services set base_price = 1`), /حسابك للاطّلاع فقط/, 'direct table write refused');
  await assert.rejects(() => db.exec(`delete from public.pricing_services`), /حسابك للاطّلاع فقط/);
  assert.equal(await one('select public.money_scope()'), 'none');
  await assert.rejects(() => db.query('select public.clinic_finance_snapshot()'), /ليس لديك صلاحية/, 'no money switch → no treasury');
  await db.exec(`insert into public.login_sessions(admin_id) values ('${acc.SUP[0]}')`);   // own session log allowed
  await assert.rejects(() => db.exec(`insert into public.login_sessions(admin_id) values ('${acc.REC[0]}')`), /حسابك للاطّلاع فقط/, 'someone else\'s log refused');
  // storage: own edit-request screenshot only
  await assert.rejects(() => db.exec(`insert into storage.objects(bucket_id, name) values ('payment-proofs', 'x.png')`), /row-level security/);
  await db.exec(`insert into storage.objects(bucket_id, name) values ('modification-requests', '${acc.SUP[0]}/${U(77)}.png')`);

  // edit requests: submit own, read all, never change a status
  await as('REC'); const rq = await one(`select public.modification_request_submit('{"body":"الزر لا يظهر في الاستقبال","screen":"reception"}')`);
  await as('SUP'); await one(`select public.modification_request_submit('{"body":"طلب من مشرف النظام للتجربة","screen":"reception"}')`);
  const mine = await one('select public.modification_request_mine()');
  assert.equal(mine.is_manager, false); assert.equal(mine.can_read_all, true);
  assert.equal((await one('select public.modification_request_list(null)')).items.length, 2, 'sees all requests');
  await assert.rejects(() => db.query(`select public.modification_request_set_status('${rq.id}', 'done', 'تم')`), /للمالك والإدارة/);
  await as('REC'); await assert.rejects(() => db.query('select public.modification_request_list(null)'), /للمالك والإدارة/, 'reception still cannot list all');

  // practice: training writes work, archived / personal trial and mixed live+training refused
  await as('SUP');
  assert.equal((await one(`select public.clinic_reception_training('open')`)).workspace_id, WS_TRN);
  await one(`select public.clinic_reception_command('${WS_TRN}', 'rename', '{"file_no":"TRN-001","name":"تدريب معدّل"}', gen_random_uuid())`);
  await one(`select public.clinic_reception_command('${WS_TRN}', 'add_line', '{"ref":"trn"}', gen_random_uuid())`);
  assert.equal((await one(`select public.clinic_reception_snapshot('${WS_TRN}')`)).patients[0].name, '••••', 'training data also masked (switch off)');
  await assert.rejects(() => db.query(`select public.clinic_reception_mixed('${WS_LIVE}', '${WS_TRN}')`), /حسابك للاطّلاع فقط/, 'live access then child write → refused');
  await assert.rejects(() => db.query(`select public.clinic_reception_command('${WS_OLD}', 'rename', '{}', gen_random_uuid())`), /ليس لديك صلاحية/, 'personal trial: not his');

  // switches ON (owner)
  await as('SU'); await db.exec(`update public.admins set sup_money = true, sup_patients = true where id='${acc.SUP[0]}'`);
  await as('SUP');
  assert.equal(await one('select public.money_scope()'), 'all');
  const fin = await one('select public.clinic_finance_snapshot()');
  assert.equal(fin.invoices[0].patient_name, 'مريض حقيقي', 'patients visible with the switch');
  assert.deepEqual(fin.business_requests.map(r => r.kind), ['asset'], 'payroll rows stripped'); assert.equal(fin.employment_contracts, undefined, 'employment stripped');
  await assert.rejects(() => db.query('select public.clinic_finance_payroll_debt()'), /الرواتب ومستحقات الموظفين غير متاحة/);
  await db.exec('reset role'); const inv = await one('select id from clinic_finance.invoices limit 1'); await as('SUP');
  await assert.rejects(() => db.query(`select public.clinic_finance_collect('${inv}', null, 'cash', 10, null, gen_random_uuid())`), /حسابك للاطّلاع فقط/, 'money switch never allows a write');
  assert.equal((await one(`select public.clinic_reception_snapshot('${WS_LIVE}')`)).patients[0].name, 'مريض حقيقي');

  // normal users + cron untouched
  await as('REC');
  assert.equal((await one(`select public.clinic_reception_snapshot('${WS_LIVE}')`)).patients[0].phone, '01011112222', 'reception unmasked');
  await one(`select public.clinic_reception_command('${WS_LIVE}', 'rename', '{"file_no":"10234","name":"مريض حقيقي"}', gen_random_uuid())`);
  await assert.rejects(() => db.query('select public.clinic_finance_snapshot()'), /ليس لديك صلاحية/, 'reception still no finance');
  await as('GM'); assert.equal((await one('select public.clinic_finance_snapshot()')).business_requests.length, 2, 'GM keeps payroll');
  await as(null); await db.exec(`update public.pricing_services set base_price = base_price; update clinic_finance.invoices set amount = amount; insert into clinic_reception.visit_lines(visit_ref) values ('cron')`);

  // rollback refuses while a supervisor exists, then restores
  await assert.rejects(() => db.exec(RB), /فيه حسابات بدور/); await db.exec('rollback');
  await db.exec(`delete from modreq.requests where created_by='${acc.SUP[0]}'; delete from public.admins where id='${acc.SUP[0]}'`);
  // like psql -f: the CALL runs on its own (it COMMITs per table), the rest as written
  { const k = RB.indexOf('\ncall public.ro_wall_detach_all();\n'); assert.ok(k > 0, 'rollback step (a) = per-table procedure');
    await db.exec(RB.slice(0, k)); await db.exec('call public.ro_wall_detach_all();'); await db.exec(RB.slice(k + 34)); }
  assert.equal(await one(`select count(*)::int from pg_trigger where tgname='_ro_wall'`), 0, 'wall removed');
  assert.equal(await one(`select to_regprocedure('public.is_supervisor()') is null`), true);
  assert.equal(await one(`select to_regprocedure('clinic_reception.access_before_supervisor(uuid,text)') is null and to_regprocedure('clinic_reception.access(uuid,text)') is not null`), true);
  assert.equal(await one(`select prosrc like '%supervisor%' from pg_proc where oid='public.clinic_reception_snapshot(uuid,date,date)'::regprocedure`), false, 'original snapshot back');
  assert.equal(await one(`select has_function_privilege('authenticated','public.clinic_reception_snapshot(uuid,date,date)','execute')`), true, 'grant back');
  assert.equal(await one(`select position('can_read_all' in pg_get_functiondef('public.modification_request_list(text)'::regprocedure)) = 0`), true, 'modreq restored');
  await assert.rejects(() => add('SUP', 'system_supervisor'), /admins_role_check/, 'key removed');
  await db.exec(STEP_A); await db.exec(STEP_B); // re-apply after rollback works
  console.log('system-supervisor-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });

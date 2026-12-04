// ci:fast
// «إعداد ربط جوجل» (20261205260000, PGlite): the REAL migration + rollback over a stand-in vault — owner-only write-only status/set,
// values never returned to a signed-in user, service-role-only read for the edge functions, audit without values; plus the edge
// function source: vault first / env fallback, the dashboard-page 'finish' route with an allow-listed redirect.
const { PGlite } = require('@electric-sql/pglite'); const fs = require('fs'); const assert = require('node:assert/strict');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role; create schema vault; create schema clinic_finance; create schema clinic_people; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid default gen_random_uuid(), role text);
  create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id = auth.uid() $$;
  create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists (select 1 from public.admins where user_id = auth.uid() and role = r) $$;
  create table clinic_people.people(admin_id uuid, full_name text);
  create table clinic_finance.audit(id bigint generated always as identity, actor uuid not null, action text, entity_id uuid, detail jsonb default '{}', created_at timestamptz default clock_timestamp());
  create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique, secret text, description text);
  create view vault.decrypted_secrets as select id, name, secret decrypted_secret from vault.secrets;
  create function vault.create_secret(s text, n text, d text) returns uuid language sql as $$ insert into vault.secrets(name, secret, description) values (n, s, d) returning id $$;
  create function vault.update_secret(i uuid, s text) returns void language sql as $$ update vault.secrets set secret = s where id = i $$;
  grant usage on schema auth to authenticated, service_role;`);
  const q = async (s, p) => (await db.query(s, p)).rows;
  const [sa] = await q(`insert into public.admins(role) values ('super_admin') returning id, user_id`);
  const [fm] = await q(`insert into public.admins(role) values ('financial_manager') returning id, user_id`);
  await q(`insert into clinic_people.people values ($1, 'المالك')`, [sa.id]);
  const M = fs.readFileSync('supabase/migrations/20261205260000_ec_google_client.sql', 'utf8');
  await db.exec(M);
  const as = async (u, sql, p) => { await q(`select set_config('request.jwt.claim.sub', $1, false)`, [u || '']); await db.exec(`set role ${u ? 'authenticated' : 'service_role'}`);
    try { return (await db.query(sql, p)).rows; } finally { await db.exec('reset role'); } };
  // FM refused, SA status empty
  await assert.rejects(as(fm.user_id, `select public.ec_google_client('status')`), /للمالك/);
  let st = (await as(sa.user_id, `select public.ec_google_client('status') r`))[0].r;
  assert.deepEqual([st.client_id_set, st.client_secret_set], [false, false]);
  // first time both required; shape checked
  await assert.rejects(as(sa.user_id, `select public.ec_google_client('set', '{"client_id":"123-abc.apps.googleusercontent.com"}')`), /أول مرة لازم الاتنين/);
  await assert.rejects(as(sa.user_id, `select public.ec_google_client('set', '{"client_id":"bad","client_secret":"GOCSPX-xxxxxxxxx"}')`), /apps\.googleusercontent\.com/);
  await assert.rejects(as(sa.user_id, `select public.ec_google_client('set', '{"client_id":"123-abc.apps.googleusercontent.com","client_secret":"has space here"}')`), /مسافات/);
  st = (await as(sa.user_id, `select public.ec_google_client('set', '{"client_id":"123-abc.apps.googleusercontent.com","client_secret":"GOCSPX-secret-one"}') r`))[0].r;
  assert.deepEqual([st.client_id_set, st.client_secret_set, st.updated_by], [true, true, 'المالك']);
  assert.ok(!JSON.stringify(st).includes('GOCSPX') && !JSON.stringify(st).includes('123-abc'), 'status never returns a value');
  // later: one of them alone is fine (update in place)
  await as(sa.user_id, `select public.ec_google_client('set', '{"client_secret":"GOCSPX-secret-two"}')`);
  assert.equal((await q(`select count(*)::int n from vault.secrets`))[0].n, 2);
  // audit without values
  const au = await q(`select actor, detail from clinic_finance.audit where action = 'ec_google_client_set' order by id`);
  assert.equal(au.length, 2); assert.equal(au[0].actor, sa.id); assert.ok(!JSON.stringify(au).includes('GOCSPX'));
  // the read: service role only
  await assert.rejects(as(sa.user_id, `select public.ec_google_client_get()`), /permission denied/);
  await assert.rejects(as(fm.user_id, `select public.ec_google_client_get()`), /permission denied/);
  assert.deepEqual((await as(null, `select public.ec_google_client_get() r`))[0].r, { client_id: '123-abc.apps.googleusercontent.com', client_secret: 'GOCSPX-secret-two' });
  // re-apply refused; rollback removes the functions and the secrets
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205260000_ec_google_client.rollback.sql', 'utf8'));
  assert.equal((await q(`select count(*)::int n from vault.secrets`))[0].n, 0);
  assert.equal((await q(`select to_regprocedure('public.ec_google_client(text,jsonb)') x`))[0].x, null);
  // edge function source
  const g = fs.readFileSync('supabase/functions/ec-gmail/index.ts', 'utf8'), sh = fs.readFileSync('supabase/functions/_shared/ec-gmail.ts', 'utf8');
  assert.ok(!/Deno\.env\.get\("GOOGLE_OAUTH_CLIENT_(ID|SECRET)"\)/.test(g), 'ec-gmail reads the client per request (vault first)');
  assert.match(sh, /rpc\("ec_google_client_get"\)/); assert.match(sh, /env\("GOOGLE_OAUTH_CLIENT_ID"\)/, 'env fallback kept');
  assert.match(g, /body\.action === "finish"/); assert.match(g, /REDIRECTS\.includes\(ru\)/); assert.match(g, /"https:\/\/dashboard\.swnwclinics\.com\/"/);
  assert.match(fs.readFileSync('supabase/functions/_shared/ec-daily-report.ts', 'utf8'), /env = await googleEnv\(client, env\)/);
  console.log('PASS ec google client: owner-only write-only vault setting, status without values, audit without values, service-role-only read, env fallback, dashboard finish route, rollback.');
})().catch(e => { console.error(e); process.exit(1); });

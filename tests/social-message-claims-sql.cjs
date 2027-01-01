// ci:fast
// Migration 20261218410000: public.social_claim_message — first caller wins, a second caller (the other path) loses, a claim expires after the TTL,
// bad ids refused, only service_role may execute, old claims are pruned, rollback removes everything. (Real chain: tests/social-message-claims-live-rollback.sql.)
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create role service_role; create table public.social_messages(id text primary key);`);
  await db.exec(fs.readFileSync('supabase/migrations/20261218410000_social_message_claims.sql', 'utf8'));
  const claim = async (id, ttl) => (await db.query('select public.social_claim_message($1,$2) ok', [id, ttl ?? 120])).rows[0].ok;
  assert.equal(await claim('facebook:m1'), true, 'first caller wins');
  assert.equal(await claim('facebook:m1'), false, 'the other path loses');
  assert.equal(await claim('facebook:m1'), false, 'replay of the same event loses too');
  assert.equal(await claim('facebook:m2'), true, 'another message is independent');
  // expiry: a path that died halfway does not block the message forever
  await db.query("update public.social_message_claims set claimed_at = now() - interval '3 minutes' where message_id='facebook:m1'");
  assert.equal(await claim('facebook:m1'), true, 'expired claim can be taken again');
  assert.equal(await claim('facebook:m1'), false, 'and is then held again');
  // a custom TTL
  await db.query("update public.social_message_claims set claimed_at = now() - interval '5 seconds' where message_id='facebook:m2'");
  assert.equal(await claim('facebook:m2', 10), false, 'younger than a 10 s TTL: still held');
  assert.equal(await claim('facebook:m2', 2), true, 'older than a 2 s TTL: free');
  // bad ids
  for (const bad of [null, '', 'x'.repeat(201)]) assert.equal(await claim(bad), false, 'refused: ' + String(bad).slice(0, 10));
  // pruning of old claims
  await db.query("insert into public.social_message_claims values ('facebook:old', now() - interval '4 days')");
  await claim('facebook:m3'); assert.equal((await db.query("select count(*)::int n from public.social_message_claims where message_id='facebook:old'")).rows[0].n, 0, 'claims older than 3 days are pruned');
  // grants: edge functions (service_role) only
  const can = async (role) => (await db.query("select has_function_privilege($1,'public.social_claim_message(text,integer)','execute') ok", [role])).rows[0].ok;
  assert.equal(await can('service_role'), true); assert.equal(await can('anon'), false); assert.equal(await can('authenticated'), false);
  assert.equal((await db.query("select has_table_privilege('authenticated','public.social_message_claims','select') ok")).rows[0].ok, false, 'table closed to clients');
  // applying twice is refused; rollback removes both
  await assert.rejects(db.exec(fs.readFileSync('supabase/migrations/20261218410000_social_message_claims.sql', 'utf8')), /تم تطبيق هذا الملف من قبل/);
  await db.exec('rollback');
  await db.exec(fs.readFileSync('supabase/rollbacks/20261218410000_social_message_claims.rollback.sql', 'utf8'));
  assert.equal((await db.query("select to_regclass('public.social_message_claims') t")).rows[0].t, null);
  assert.equal((await db.query("select to_regprocedure('public.social_claim_message(text,integer)') t")).rows[0].t, null);
  console.log('PASS social message claims SQL: first wins, replay/other path loses, TTL expiry, bad ids, pruning, service_role only, double-apply refused, rollback');
})().catch(e => { console.error(e); process.exit(1); });

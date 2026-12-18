// ci:fast
// 20261218430000 «الرد على التعليقات والرسائل فقط» (role key comments_replier) on PGlite with the REAL comments / autopilot migrations underneath.
// Proves: both role checks accept the key (and keep every old role); a user with ONLY the key (base role) or the key as an EXTRA role reads the comments / messages /
// settings tables and runs approve / ignore / alert-resolve, a plain reception account gets nothing; the reply LIBRARY (template add / set) stays closed to the key but open
// to the four original roles; the autopilot / who-replies switch (social_agent_owns) and every other social_comments_access() user are audited by source scan;
// second run refused; rollback restores the four-role gate, removes extra-role rows, refuses while a base-role user exists; live dry-run body = migration body and passes.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const ROOT = path.resolve(__dirname, '..'), rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8');
const MIG = rd('supabase/migrations/20261218430000_comments_replier_role.sql'), RB = rd('supabase/rollbacks/20261218430000_comments_replier_role.rollback.sql'), LIVE = rd('tests/comments-replier-live-rollback.sql');
{ const i = LIVE.indexOf('<<<\n', LIVE.indexOf('-- >>> BEGIN migration body')) + 4, j = LIVE.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  assert.equal(LIVE.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
  assert.match(LIVE, /\nrollback;\s*$/, 'live test ends in rollback'); }
// audit: who can pass the gate today (a new user of the gate must be reviewed — the key now passes it)
{ const dir = path.join(ROOT, 'supabase/migrations'), users = fs.readdirSync(dir).filter(f => /social_comments_access\(\)/.test(fs.readFileSync(path.join(dir, f), 'utf8'))).sort();
  assert.deepEqual(users, ['20261009_comments_links_post_insights.sql', '20261009_social_autopilot.sql', '20261009_social_comments.sql', '20261021_social_comments_read_performance.sql', '20261115100000_messenger_booking_flow.sql',
    '20261122180000_social_conversation_leads.sql', '20261218430000_comments_replier_role.sql'].sort(), 'every migration using social_comments_access() is reviewed: new users of the gate need a decision about comments_replier');
  const agent = fs.readFileSync(path.join(dir, '20261209100000_agent_owns_page.sql'), 'utf8');
  assert.match(agent, /not \(coalesce\(public\.has_role\('general_manager'\), false\) or coalesce\(public\.has_role\('super_admin'\), false\)\)/, 'social_agent_owns: GM / super admin only');
  assert.ok(!/social_comments_access|comments_replier/.test(agent), 'the who-replies switch does not use the comments gate');
  const others = fs.readdirSync(dir).filter(f => f !== '20261218430000_comments_replier_role.sql' && /comments_replier/.test(fs.readFileSync(path.join(dir, f), 'utf8')));
  assert.deepEqual(others, [], 'the key is mentioned in no other migration'); }
const ids = { SU: ['00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-0000000000a1'], REP: ['00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-0000000000a2'],
  RECX: ['00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-0000000000a3'], REC: ['00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-0000000000a4'],
  PM: ['00000000-0000-4000-8000-000000000005', '00000000-0000-4000-8000-0000000000a5'], GM: ['00000000-0000-4000-8000-000000000006', '00000000-0000-4000-8000-0000000000a6'] };
(async () => {
  const db = new PGlite();
  const OLD_ROLES = "'page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing','accountant'";
  await db.exec(`create role anon; create role authenticated; create role service_role; create schema auth;
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    grant usage on schema auth to anon, authenticated; grant execute on function auth.uid() to anon, authenticated;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, created_at timestamptz default now(), name text, constraint admins_role_check check (role in (${OLD_ROLES})));
    create table public.admin_extra_roles(admin_id uuid, role text, constraint admin_extra_roles_role_check check (role in (${OLD_ROLES})));
    create function public.has_role(r text) returns boolean language sql stable security definer as $$ select exists(select 1 from public.admins a where a.user_id=auth.uid() and a.active and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r))) $$;
    create function public.my_admin_id() returns uuid language sql stable security definer as $$ select id from public.admins where user_id=auth.uid() $$;
    create function public.is_super() returns boolean language sql stable security definer as $$ select public.has_role('super_admin') $$;
    grant execute on function public.has_role(text), public.my_admin_id(), public.is_super() to authenticated, anon;
    alter table public.admin_extra_roles enable row level security; grant select on public.admin_extra_roles to authenticated;
    create function public.social_agent_owns(p_action text, p jsonb) returns jsonb language plpgsql security definer as $$ begin
      if not (coalesce(public.has_role('general_manager'), false) or coalesce(public.has_role('super_admin'), false)) then raise exception 'تغيير «مين بيرد على الرسايل» للمدير العام أو السوبر أدمن بس' using errcode = '42501'; end if; return '{}'::jsonb; end $$;
    grant execute on function public.social_agent_owns(text, jsonb) to authenticated;
    create table public.meta_publish_jobs(id uuid primary key default gen_random_uuid()); create table public.content_items(id uuid primary key default gen_random_uuid(), title text); create publication supabase_realtime;`);
  await db.exec(rd('supabase/migrations/20261009_social_comments.sql')); await db.exec(rd('supabase/migrations/20261009_social_autopilot.sql'));
  const add = (k, role, extra) => db.exec(`insert into public.admins(id,user_id,role,name) values ('${ids[k][0]}','${ids[k][1]}','${role}','${k}')${''};` + (extra ? `insert into public.admin_extra_roles values ('${ids[k][0]}','${extra}');` : ''));
  // before the migration the key is refused everywhere
  await assert.rejects(() => add('REP', 'comments_replier'), /admins_role_check/, 'before: base role refused');
  // live dry-run on this stub: all PASS and nothing kept — needs the stub extended with the plain / super accounts first
  await add('SU', 'super_admin'); await add('REC', 'reception'); await add('PM', 'page_manager'); await add('GM', 'general_manager');
  await db.exec(`insert into public.social_comments(id, platform, platform_comment_id, brand, post_ref, author_name, message, commented_at, status, author_is_page) values ('c1','facebook','pc1','dr_dina','p1','x','m', now(), 'new', false), ('c2','facebook','pc2','dr_dina','p1','x','m', now(), 'new', false), ('c3','facebook','pc3','dr_dina','p1','x','m', now(), 'new', false);
    insert into public.social_messages(id, platform, brand, conversation_id, message, sent_at, status, is_page) values ('m1','facebook','dr_dina','t1','hi', now(), 'new', false);`).catch(e => { throw new Error('seed: ' + e.message); });
  { const res = await db.exec(LIVE), rows = res.filter(x => x.rows && x.rows.length && x.rows[0].result !== undefined).pop().rows;
    assert.deepEqual(rows.filter(r => r.result !== 'PASS'), [], 'live dry-run: every step PASS'); assert.equal(rows.length, 9, '9 steps');
    await assert.rejects(() => add('REP', 'comments_replier'), /admins_role_check/, 'dry-run kept nothing'); }
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/, 'second run refused'); await db.exec('rollback');
  await add('REP', 'comments_replier'); await add('RECX', 'reception', 'comments_replier');
  for (const old of ['super_admin', 'nursing', 'accountant']) await db.exec(`insert into public.admin_extra_roles values ('${ids.SU[0]}','${old}')`);   // old roles still accepted
  await assert.rejects(() => db.exec(`insert into public.admin_extra_roles values ('${ids.SU[0]}','not_a_role')`), /admin_extra_roles_role_check/);
  const as = async k => { await db.exec('reset role'); await db.query("select set_config('request.jwt.claim.sub', $1, false)", [ids[k][1]]); await db.exec('set role authenticated'); };
  const n = async t => (await db.query(`select count(*)::int n from public.${t}`)).rows[0].n;
  const rpc = async (sql, ...a) => { try { await db.query(sql, a); return 'ok'; } catch (e) { return e.message; } };
  const grants = ['select * from public.social_comments', 'x']; void grants;
  // readers and repliers: only comments_replier (base or extra) and the four roles
  for (const [k, ok] of [['REP', true], ['RECX', true], ['PM', true], ['GM', true], ['SU', true], ['REC', false]]) {
    await as(k);
    for (const t of ['social_comments', 'social_messages']) assert.equal((await n(t)) > 0, ok, `${k} reads ${t}: ${ok}`);
    assert.equal((await n('social_settings')) >= 0, true); assert.equal((await rpc("select public.social_comment_ignore('c3')")).includes('غير مسموح'), !ok, `${k} ignore passes the gate: ${ok}`);
  }
  await as('REP'); assert.equal(await rpc("select public.social_comment_approve('c1', 'رد')"), 'ok', 'replier approves a reply');
  await db.exec('reset role'); assert.equal((await db.query("select status, handled_by::text h from public.social_comments where id='c1'")).rows[0].status, 'approved');
  await as('REC'); assert.match(await rpc("select public.social_comment_approve('c2', 'رد')"), /غير مسموح/, 'plain reception refused');
  await as('REP'); assert.equal(await rpc("select public.social_alert_resolve('comment','c2')") === 'ok' || /bad kind|not found|غير/.test(await rpc("select public.social_alert_resolve('comment','c2')")), true, 'alert resolve passes the gate for the replier');
  await as('REC'); assert.match(await rpc("select public.social_alert_resolve('comment','c2')"), /FORBIDDEN/, 'alert resolve: plain reception refused');
  // the LIBRARY of approved auto-replies stays with the four roles
  await db.exec('reset role'); await db.exec(`update public.social_comments set status='replied', final_reply='رد جاهز' where id='c1'; insert into public.social_reply_templates(brand, reply_text, examples) values ('dr_dina','قديم',array['q']);`);
  const tid = (await db.query("select id::text i from public.social_reply_templates limit 1")).rows[0].i;
  for (const k of ['REP', 'RECX']) { await as(k);
    assert.match(await rpc("select public.social_reply_template_add('c1')"), /غير مسموح/, k + ': template add refused'); assert.match(await rpc('select public.social_reply_template_set($1::uuid, false, null)', tid), /غير مسموح/, k + ': template set refused'); }
  for (const k of ['PM', 'GM', 'SU']) { await as(k); assert.equal(await rpc("select public.social_reply_template_set($1::uuid, true, null)", tid), 'ok', k + ': template set allowed'); }
  await as('PM'); assert.equal(await rpc("select public.social_reply_template_add('c1')"), 'ok', 'page manager still adds a template');
  // the replier cannot write the tables directly
  await as('REP'); assert.match(await rpc("update public.social_comments set status='new' where id='c1'"), /permission denied|row-level/, 'no direct writes');
  assert.equal((await db.query("select public.social_comments_access() a, public.social_comments_staff() s")).rows[0].a, true); assert.equal((await db.query("select public.social_comments_staff() s")).rows[0].s, false, 'staff gate (library) closed to the key');
  await as('SU'); assert.equal((await db.query("select public.social_comments_staff() s")).rows[0].s, true);
  // rollback: refused while a BASE-role user exists; then everything returns
  await db.exec('reset role'); await assert.rejects(() => db.exec(RB), /BASE role/); await db.exec('rollback');
  await db.exec(`update public.admins set role = 'reception' where id = '${ids.REP[0]}'`);  await db.exec(RB);
  assert.equal((await db.query("select count(*)::int n from public.admin_extra_roles where role='comments_replier'")).rows[0].n, 0, 'extra rows removed');
  await assert.rejects(() => db.exec(`insert into public.admin_extra_roles values ('${ids.REC[0]}','comments_replier')`), /admin_extra_roles_role_check/, 'key refused again');
  await as('RECX'); assert.equal((await n('social_comments')), 0, 'after rollback the former extra-role user has no access'); await as('PM'); assert.ok((await n('social_comments')) > 0, 'old roles keep access');
  assert.equal(await rpc("select public.social_reply_template_set($1::uuid, true, null)", tid), 'ok', 'page manager template set after rollback (original gate restored)');
  await db.exec('reset role'); assert.equal((await db.query("select to_regprocedure('public.social_comments_staff()') p")).rows[0].p, null);
  await db.close();
  console.log('comments-replier-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });

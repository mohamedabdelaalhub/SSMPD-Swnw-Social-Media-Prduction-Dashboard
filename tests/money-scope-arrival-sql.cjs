// ci:fast
// «فصل الأرقام المالية» — «التحصيل عند الوصول» (20261205240000, PGlite): the REAL migration + rollback over a stand-in of the live
// clinic_reception_arrival (20261205100000) and public.money_scope(). Owner 2026-12-04: CS sees the amount in «الباقي يتأجل» only.
const { PGlite } = require('@electric-sql/pglite'); const fs = require('fs'); const assert = require('node:assert/strict');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
  create function public.money_scope() returns text language sql stable as $$ select coalesce(nullif(current_setting('t.scope', true), ''), 'all') $$;
  create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language plpgsql security definer as $$
  begin
    if p_action = 'board' then return jsonb_build_object('rows', jsonb_build_array(
      jsonb_build_object('appointment_id', 'a1', 'visit_id', 'v1', 'to_collect', 750, 'state', 'waiting', 'reason_code', null),
      jsonb_build_object('appointment_id', 'a2', 'visit_id', 'v2', 'to_collect', 0, 'state', 'paid'))); end if;
    if p_action = 'due' then return jsonb_build_object('visit_id', 'v1', 'appointment_id', 'a1', 'patient_id', 'p1', 'visit_no', 7, 'visit_status', 'open',
      'patient_name', 'x', 'file_no', 'F-1', 'lines', jsonb_build_array(jsonb_build_object('order_id', 'o1', 'name', 'كشف', 'status', 'ordered', 'gross', 900,
      'discount', 10, 'patient', 810, 'covered', false)), 'paid', 60, 'credit', 0, 'to_collect', 750, 'invoice_ids', '[]'::jsonb, 'pay_later', null); end if;
    if p_action = 'pay_later' then return jsonb_build_object('visit_id', 'v1', 'ok', true); end if;
    raise exception 'إجراء غير معروف';
  end $$;`);
  const call = async (scope, action) => { await db.query(`select set_config('t.scope', $1, false)`, [scope]);
    return (await db.query(`select public.clinic_reception_arrival(gen_random_uuid(), $1, '{}') r`, [action])).rows[0].r; };
  const before = {}; for (const a of ['due', 'board', 'pay_later']) before[a] = await call('all', a);
  const M = fs.readFileSync('supabase/migrations/20261205240000_money_scope_arrival.sql', 'utf8');
  await db.exec(M);
  // all / reception: identical
  for (const s of ['all', 'reception']) for (const a of ['due', 'board', 'pay_later']) assert.deepEqual(await call(s, a), before[a], s + ' ' + a);
  // none: no amount anywhere
  const due = await call('none', 'due'), board = await call('none', 'board'), pl = await call('none', 'pay_later');
  const keys = j => JSON.stringify(j).match(/"(to_collect|paid|credit|gross|patient)":/g);
  assert.equal(keys(due), null, 'due has no amount key'); assert.equal(keys(board), null, 'board has no amount key');
  assert.equal(due.has_due, true); assert.equal(due.money_hidden, true); assert.equal(due.patient_name, 'x'); assert.equal(due.lines[0].discount, 10);
  assert.equal(due.lines[0].name, 'كشف'); assert.equal(due.lines[0].covered, false);
  assert.deepEqual(board.rows.map(r => r.state), ['waiting', 'paid']); assert.equal(board.money_hidden, true);
  assert.deepEqual(pl, before.pay_later, 'pay_later unchanged');
  // grants: anon cannot execute; the saved body is not callable by authenticated
  const g = (await db.query(`select has_function_privilege('anon', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute') a,
    has_function_privilege('authenticated', 'public.clinic_reception_arrival(uuid,text,jsonb)', 'execute') b,
    has_function_privilege('authenticated', 'clinic_reception.arrival_before_money_scope(uuid,text,jsonb)', 'execute') c`)).rows[0];
  assert.deepEqual(g, { a: false, b: true, c: false });
  // applied twice → refused
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // rollback → the original back, money for everyone again
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205240000_money_scope_arrival.rollback.sql', 'utf8'));
  assert.deepEqual(await call('none', 'due'), before.due); assert.equal((await db.query(`select to_regprocedure('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)') x`)).rows[0].x, null);
  await db.exec(M); assert.equal(keys(await call('none', 'due')), null, 're-apply after rollback');
  console.log('PASS money scope arrival (PGlite, real migration/rollback): none → no to_collect / paid / credit / gross / patient (has_due + state kept), all / reception unchanged, pay_later unchanged, grants, re-apply refused, rollback restores.');
})().catch(e => { console.error(e); process.exit(1); });

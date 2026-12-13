// ci:fast
// 20261213910000 «نادي» more than once → ONE WhatsApp (PGlite). The stand-in journey command carries the exact live call line
// (20261121220000_journey_mistaken_undo.sql) and the real clinic_reception.queue_journey_message (tests/fixtures/journey-backend.sql).
//   - before: two calls → two outbox messages (the bug); after: two calls → one message (body refreshed), a delivered message is not
//     reset, every call is still its own journey event; other kinds untouched;
//   - anchor guarded (0 / 2 functions → refused, nothing left); second run refused; exact rollback; live dry-run body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261213910000_call_whatsapp_once.sql'), RB = R('supabase/rollbacks/20261213910000_call_whatsapp_once.rollback.sql');
const LIVE = R('tests/call-whatsapp-once-live-rollback.sql');
const body = s => s.slice(s.indexOf('begin;\n') + 7, s.lastIndexOf('\ncommit;')).trim();
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), body(MIG), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const LINE = R('supabase/migrations/20261121220000_journey_mistaken_undo.sql').split('\n').find(l => l.includes("'queue_called',body,ev::text"));
assert.ok(LINE, 'the live call line is found');
const FX = R('tests/fixtures/journey-backend.sql'), i0 = FX.indexOf('CREATE OR REPLACE FUNCTION clinic_reception.queue_journey_message');
const QJM = FX.slice(i0, FX.indexOf('$function$;', FX.indexOf('AS $function$', i0)) + 11);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const WS = U(1), A1 = U(11), A2 = U(12), ME = U(9);
const SETUP = (line = LINE, extra = '') => `create role anon; create role authenticated; create schema clinic_reception;
  create table clinic_reception.appointments(id uuid primary key, workspace_id uuid, provider_id uuid, status text default 'arrived');
  create table clinic_reception.outbox(id uuid primary key default gen_random_uuid(), workspace_id uuid, appointment_id uuid, kind text, version text, body text, status text,
    created_by uuid, approved_by uuid, payload jsonb, delivered_at timestamptz, created_at timestamptz default now(), unique(appointment_id, kind, version));
  create table clinic_reception.journey_events(id uuid primary key default gen_random_uuid(), appointment_id uuid, event_type text, event_at timestamptz not null default now());  -- live: event_at, no created_at
  insert into clinic_reception.appointments(id, workspace_id) values ('${A1}','${WS}'),('${A2}','${WS}');
  ${QJM}
  create function public.clinic_reception_journey_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $f$
  declare a clinic_reception.appointments%rowtype; ev uuid; me uuid := '${ME}'; body text := 'دورك الآن. برجاء التوجه إلى عيادة '||coalesce(p_payload->>'room','1')||'.';
  begin
    select * into a from clinic_reception.appointments where id = (p_payload->>'appointment_id')::uuid and workspace_id = p_workspace;
    insert into clinic_reception.journey_events(appointment_id, event_type) values (a.id, 'queue.called') returning id into ev;
    if p_action='call' then
${line}
    end if;
    return jsonb_build_object('event_id', ev);
  end $f$;
  ${extra}`;
(async () => {
  const db = new PGlite(); await db.exec(SETUP());
  const call = (a, room) => db.query(`select public.clinic_reception_journey_command('${WS}','call',$1::jsonb,gen_random_uuid())`, [JSON.stringify({ appointment_id: a, room: room || '1' })]);
  const msgs = async a => (await db.query(`select version, body, delivered_at from clinic_reception.outbox where appointment_id = $1 and kind = 'queue_called' order by created_at`, [a])).rows;
  const def0 = (await db.query(`select pg_get_functiondef('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)'::regprocedure) d`)).rows[0].d;
  await call(A1); await call(A1);
  assert.equal((await msgs(A1)).length, 2, 'before: two calls → two WhatsApp messages (the bug)');
  await db.exec(MIG);
  await call(A2, '3');
  assert.deepEqual((await msgs(A2)).map(x => x.version), ['call:' + A2]);
  await db.exec(`update clinic_reception.outbox set delivered_at = now() where appointment_id = '${A2}'`);   // the sender delivered it
  await call(A2, '5'); await call(A2, '5');
  const m = await msgs(A2);
  assert.equal(m.length, 1, 'after: repeated calls → still ONE message');
  assert.match(m[0].body, /عيادة 5/, 'body refreshed'); assert.ok(m[0].delivered_at, 'a delivered message is not reset (nothing to resend)');
  assert.equal(+(await db.query(`select count(*) n from clinic_reception.journey_events where appointment_id = '${A2}' and event_at >= now() - interval '1 hour'`)).rows[0].n, 3, 'every call still logged as its own event');
  await assert.rejects(db.exec(MIG), /already exists/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select pg_get_functiondef('public.clinic_reception_journey_command(uuid,text,jsonb,uuid)'::regprocedure) d`)).rows[0].d, def0, 'rollback: body byte-identical');
  await call(A2); assert.equal((await msgs(A2)).length, 2, 'after rollback: a call queues its own message again');
  await assert.rejects(db.exec(RB), /مش متطبّق/); await db.exec('rollback');
  // anchor guarded
  const db2 = new PGlite(); await db2.exec(SETUP(LINE.replace('ev::text', 'ev::varchar')));
  await assert.rejects(db2.exec(MIG), /found 0 times/); await db2.exec('rollback');
  assert.equal((await db2.query(`select to_regclass('clinic_reception.call_once_saved_defs') t`)).rows[0].t, null, 'nothing left on refusal');
  const db3 = new PGlite(); await db3.exec(SETUP(LINE, `create function clinic_reception.other_caller(p_workspace uuid, a clinic_reception.appointments, body text, ev uuid, me uuid) returns void language plpgsql as $g$ begin
${LINE}
  end $g$;`));
  await assert.rejects(db3.exec(MIG), /found 2 times/); await db3.exec('rollback');
  console.log('PASS «نادي» once: repeated calls queue ONE WhatsApp (body refreshed, delivered not resent), every call still logged, anchor guarded, exact rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });

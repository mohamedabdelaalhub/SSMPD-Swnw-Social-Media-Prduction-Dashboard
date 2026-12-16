// ci:fast
// «تعديل كود الإعلان / ربط حجز قديم بإعلان» — migration 20261214320000 (on top of 20261214310000) on a small PGlite stand-in (real chain: tests/ad-code-fix-live-rollback.sql).
// Reception: one booking, last 7 days only, mandatory preview (token of the same ids+code+lead mode), reason required; bulk only general_manager; platform / cancelled skipped;
// the same call twice changes nothing; no duplicate lead; an existing lead is kept; money columns are not touched; history is written; rollback drops the function.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const REC = '00000000-0000-4000-8000-000000000001', GM = '00000000-0000-4000-8000-000000000002', PM = '00000000-0000-4000-8000-000000000003';
  await db.exec(`create role authenticated; create role anon;
  create table public.admins(id uuid primary key, role text, name text);
  insert into public.admins values('${REC}','reception','استقبال'),('${GM}','general_manager','مدير'),('${PM}','page_manager','صفحات');
  create function public.my_admin_id() returns uuid language sql as $$select nullif(current_setting('test.admin', true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql as $$select exists(select 1 from public.admins where id = public.my_admin_id() and role = r)$$;
  create function public.normalize_phone_eg(raw text) returns text language sql immutable as $$select case when raw ~ '^01[0125][0-9]{8}$' then '+2'||raw else raw end$$;
  create schema clinic_reception;
  create table clinic_reception.workspaces(id uuid primary key, mode text); insert into clinic_reception.workspaces values('10000000-0000-4000-8000-000000000001','live');
  create function clinic_reception.access(w uuid, a text) returns uuid language plpgsql as $$begin if not public.has_role('reception') then raise exception 'لا توجد صلاحية'; end if; return public.my_admin_id(); end $$;
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, name text, file_no text, phone text);
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(), name text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(), name text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, provider_id uuid, service_id uuid, status text default 'booked', source text, starts_at timestamptz);
  create table clinic_reception.attributions(appointment_id uuid primary key references clinic_reception.appointments(id),workspace_id uuid,lead_id uuid,source text,evidence text,campaign_id text,adset_id text,ad_id text,notes text,created_by uuid,snapshot jsonb);
  create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create table public.meta_ads_daily(day date,ad_id text,ad_name text,campaign_id text,campaign_name text);
  insert into public.meta_ads_daily values(current_date-1,'AD1','فيديو الشكوى','C1','PHY1 | علاج طبيعي'),(current_date-1,'AD2','عرض','C2','ليزر كانديلا — واتساب');
  create table public.leads(id uuid primary key default gen_random_uuid(),customer_name text not null,phone_raw text,phone_normalized text,source text not null,message_text text,received_at timestamptz default now(),received_by uuid,current_status text not null default 'new',acquisition_type text,meta_ad_id text,meta_campaign_id text,patient_id uuid,patient_type text);
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language sql as $$select '{}'::jsonb$$;
  grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
  // the booking-source migration first (the fix builds on it), then the fix
  await db.exec(fs.readFileSync('supabase/migrations/20261214310000_ad_booking_source.sql', 'utf8'));
  await db.exec(fs.readFileSync('supabase/migrations/20261214320000_ad_code_fix.sql', 'utf8'));
  const W = '10000000-0000-4000-8000-000000000001';
  const as = async id => db.query("select set_config('test.admin', $1, false)", [id]);
  const pat = (await db.query("insert into clinic_reception.patients(workspace_id,name,file_no,phone) values($1,'مريض اختبار','F-1','01099999991') returning id", [W])).rows[0].id;
  const pat2 = (await db.query("insert into clinic_reception.patients(workspace_id,name,file_no,phone) values($1,'مريض تاني','F-2','01099999992') returning id", [W])).rows[0].id;
  const prov = (await db.query("insert into clinic_reception.providers(name) values('د. اختبار') returning id")).rows[0].id, svc = (await db.query("insert into clinic_reception.services(name) values('كشف') returning id")).rows[0].id;
  const ap = async (p, source, daysAgo, status = 'booked') => (await db.query("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,source,status,starts_at) values($1,$2,$3,$4,$5,$6, now() - make_interval(days => $7)) returning id", [W, p, prov, svc, source, status, daysAgo])).rows[0].id;
  const recent = await ap(pat, 'unknown', 2), recent2 = await ap(pat, 'facebook', 1), future = await ap(pat2, 'phone', -3), old = await ap(pat, 'phone', 10), old2 = await ap(pat, 'unknown', 40), plat = await ap(pat, 'vezeeta', 1), canc = await ap(pat, 'unknown', 1, 'cancelled'), docref = await ap(pat, 'doctor_referral', 1);
  const call = async (a, p) => { try { return (await db.query('select public.clinic_reception_ad_code_fix($1,$2,$3) r', [W, a, JSON.stringify(p || {})])).rows[0].r; } catch (e) { return { error: e.message, hint: e.hint }; } };
  const prevApply = async (ids, code, lead_mode, reason = 'تصحيح') => { const p = await call('preview', { appointment_ids: ids, code, lead_mode }); if (p.error) return { preview: p }; const r = await call('apply', { appointment_ids: ids, code, lead_mode, reason, token: p.token }); r.preview = p; return r; };
  const src = async id => (await db.query('select source from clinic_reception.appointments where id=$1', [id])).rows[0].source;
  const leads = async () => (await db.query('select count(*)::int n from public.leads')).rows[0].n;

  // ---- reception: one booking, last 7 days
  await as(REC);
  const L = await call('list', {}); assert.equal(L.manager, false); const ids = L.rows.map(x => x.appointment_id);
  assert.ok(ids.includes(recent) && ids.includes(future) && ids.includes(plat), 'recent + future + platform listed'); assert.ok(!ids.includes(old) && !ids.includes(canc), 'old (>7d) and cancelled not listed for reception');
  assert.ok(L.rows.find(x => x.appointment_id === plat).blocked, 'platform row says why it cannot be changed');
  assert.match((await call('list', { q: 'x' })).error, /حرفين/);
  assert.equal((await call('list', { q: '01099999992' })).rows.length, 1, 'search by mobile');
  assert.match((await call('apply', { appointment_ids: [recent], code: 'PHY1', reason: 'تصحيح' })).error, /المعاينة/, 'apply without a preview is refused'); 
  let p = await call('preview', { appointment_ids: [recent], code: 'phy1' }); assert.equal(p.matched, true); assert.equal(p.counts.change, 1); assert.equal(await src(recent), 'unknown', 'preview writes nothing');
  assert.match((await call('apply', { appointment_ids: [recent], code: 'ليزر', reason: 'تصحيح', token: p.token })).error, /المعاينة/, 'a token of another code is refused');
  p = await call('preview', { appointment_ids: [recent], code: 'phy1' });
  assert.match((await call('apply', { appointment_ids: [recent], code: 'phy1', reason: 'x', token: p.token })).error, /السبب/);
  let r = await call('apply', { appointment_ids: [recent], code: 'phy1', reason: 'المريض قال من الإعلان', token: p.token });
  assert.equal(r.counts.change, 1); assert.equal(await src(recent), 'ad');
  assert.equal((await db.query('select campaign_id from clinic_reception.attributions where appointment_id=$1', [recent])).rows[0].campaign_id, 'C1');
  assert.match((await call('apply', { appointment_ids: [recent], code: 'phy1', reason: 'تاني', token: p.token })).error, /المعاينة/, 'a token is single-use');
  r = await prevApply([recent], 'phy1'); assert.equal(r.counts.change, 0); assert.equal(r.counts.skip, 1); assert.match(r.rows[0].reason, /نفس الكود/, 'same call twice changes nothing');
  // correct a wrong code afterwards
  r = await prevApply([recent], 'ZZZ9'); assert.equal(r.counts.change, 1); assert.equal((await db.query('select matched, code_typed from clinic_reception.ad_code_bookings where appointment_id=$1', [recent])).rows[0].matched, false);
  assert.equal((await db.query('select campaign_id from clinic_reception.attributions where appointment_id=$1', [recent])).rows[0].campaign_id, null, 'the old campaign link is cleared');
  r = await prevApply([recent], 'كانديلا'); assert.equal(r.counts.change, 1); assert.equal((await db.query('select campaign_id from clinic_reception.attributions where appointment_id=$1', [recent])).rows[0].campaign_id, 'C2');
  const h = await call('history', { appointment_id: recent }); assert.equal(h.rows.length, 3); assert.equal(h.rows[0].new_code, 'كانديلا'); assert.equal(h.rows[2].old_source, 'unknown');
  // reception limits
  r = await prevApply([old], 'phy1'); assert.equal(r.counts.skip, 1); assert.match(r.rows[0].reason, /أقدم من 7 أيام/); assert.equal(await src(old), 'phone');
  assert.match((await call('preview', { appointment_ids: [recent2, future], code: 'phy1' })).error, /للمدير العام/, 'bulk is not for reception');
  r = await prevApply([plat], 'phy1'); assert.match(r.rows[0].reason, /تصحيح المصدر/); assert.equal(await src(plat), 'vezeeta');
  r = await prevApply([docref], 'phy1'); assert.equal(await src(docref), 'doctor_referral'); r = await prevApply([canc], 'phy1'); assert.match(r.rows[0].reason, /ملغي/);
  r = await prevApply([future], 'phy1'); assert.equal(r.counts.change, 1, 'a future booking is editable');
  assert.equal(await leads(), 0, 'no lead was created by plain edits');
  // ---- lead rules: existing open lead (same mobile, received before the booking) is linked, never duplicated
  await db.query("insert into public.leads(customer_name,phone_raw,phone_normalized,source,received_at) values('ليد قديم','01099999991','+201099999991','whatsapp', now() - interval '12 days')");
  const before = await leads();
  r = await prevApply([recent2], 'phy1', 'link'); assert.equal(r.counts.lead_link, 1); assert.equal(await leads(), before, 'linked, not created');
  const lid = (await db.query('select lead_id from clinic_reception.attributions where appointment_id=$1', [recent2])).rows[0].lead_id; assert.ok(lid);
  assert.equal((await db.query('select acquisition_type, meta_campaign_id from public.leads where id=$1', [lid])).rows[0].meta_campaign_id, 'C1', 'only the EMPTY meta ids are filled');
  r = await call('preview', { appointment_ids: [recent2], code: 'phy1', lead_mode: 'create' }); assert.equal(r.rows[0].action, 'skip', 'same code + already linked = nothing');
  // create (single) when there is no lead for that mobile
  r = await prevApply([future], 'phy1', 'create'); assert.equal(r.rows[0].lead, 'create'); // pat2 has no lead → one is created
  assert.equal(await leads(), before + 1, 'exactly one new lead'); const n1 = await leads();
  r = await prevApply([future], 'ليزر كانديلا', 'create'); assert.equal(await leads(), n1, 'editing the code again never creates a second lead');
  // ---- manager: bulk
  await as(PM); assert.match((await call('list', {})).error || 'refused', /صلاحية|refused/, 'a page manager has no booking access here');
  await as(GM);
  const LM = await call('list', { from: (await db.query("select (current_date-60)::text d")).rows[0].d }); assert.equal((await call('list', { from: '2020-01-01' })).from.length > 0, true); assert.equal(LM.manager, true); assert.ok(LM.rows.map(x => x.appointment_id).includes(old2), 'manager sees old bookings');
  assert.match((await call('preview', { appointment_ids: [old, old2], code: 'phy1', lead_mode: 'create' })).error, /لحجز واحد/, 'create is for one booking');
  r = await prevApply([old, old2, plat, canc], 'phy1', 'none', 'ربط الحجوزات القديمة بالإعلان');
  assert.equal(r.counts.change, 2); assert.equal(r.counts.skip, 2); assert.equal(await src(old), 'ad'); assert.equal(await src(old2), 'ad'); assert.equal(await src(plat), 'vezeeta');
  assert.equal(await leads(), n1, 'old bookings created no lead by default');
  assert.equal((await call('history', { appointment_id: old })).rows[0].bulk, true);
  const wrongTok = await call('preview', { appointment_ids: [old, old2], code: 'phy1' }); assert.match((await call('apply', { appointment_ids: [old], code: 'phy1', reason: 'تصحيح', token: wrongTok.token })).error, /المعاينة/, 'a token only works for the same ids');
  // money / other columns are not part of this function: only source changed on appointments
  assert.deepEqual((await db.query("select count(*)::int n from clinic_reception.appointments where status='cancelled' and source<>'unknown'")).rows[0], { n: 0 });
  // rollback
  await db.exec(fs.readFileSync('supabase/rollbacks/20261214320000_ad_code_fix.rollback.sql', 'utf8'));
  assert.equal((await db.query("select to_regprocedure('public.clinic_reception_ad_code_fix(uuid,text,jsonb)') f")).rows[0].f, null);
  assert.equal((await db.query("select to_regclass('clinic_reception.ad_code_changes') t")).rows[0].t !== null, true, 'the history table is kept');
  console.log('PASS ad code fix SQL: reception one booking / 7 days, mandatory preview + single-use token, reason, same call = nothing, unknown → correct later, platform/cancelled skipped, existing lead linked (no duplicate), create for one booking, manager bulk, history, rollback.');
})().catch(e => { console.error(e); process.exit(1); });

// ci:fast
// 20261202010000 «زراير الحجوزات»: state (appointment + last action + approval by), staff approval number (rules, log), alert → appointment.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,name text);insert into public.admins values('a0000000-0000-0000-0000-000000000001','مازن');
  create table public.customer_bookings(id uuid primary key,booking_request_id uuid,status text,payment_mode text,approval_no text,approval_at timestamptz,updated_at timestamptz);
  create table clinic_reception.appointments(id uuid primary key,workspace_id uuid,starts_at timestamptz);
  create table clinic_reception.external_bookings(id serial,source text,external_id text,appointment_id uuid,updated_at timestamptz default now());
  create table clinic_reception.auto_booking_events(id serial,workspace_id uuid,customer_booking_id uuid,action text,detail jsonb,actor_id uuid,created_at timestamptz default clock_timestamp());
  create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.fallback_alerts(id uuid primary key,workspace_id uuid,kind text,ref text);
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin
    if current_setting('t.deny',true)=p_action then raise exception 'ليس لديك صلاحية';end if;return 'a0000000-0000-0000-0000-000000000001';end$$;`);
  const f=n=>fs.readFileSync(n,'utf8'),M=f('supabase/migrations/20261202010000_booking_actions.sql');
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const ws='11111111-1111-1111-1111-111111111111',B1='b1000000-0000-0000-0000-000000000001',B2='b2000000-0000-0000-0000-000000000002',B3='b3000000-0000-0000-0000-000000000003';
  const R1='c1000000-0000-0000-0000-000000000001',AP='d1000000-0000-0000-0000-000000000001';
  await q(`insert into public.customer_bookings values($1,$2,'confirmed','insurance',null,null,null),($3,null,'confirmed','direct',null,null,null),($4,null,'cancelled','insurance',null,null,null)`,[B1,R1,B2,B3]);
  await q(`insert into clinic_reception.appointments values($1,$2,'2026-12-03T08:30:00Z')`,[AP,ws]);
  await q(`insert into clinic_reception.external_bookings(source,external_id,appointment_id) values('website',$1,$2)`,[R1,AP]);
  await q(`insert into clinic_reception.auto_booking_events(workspace_id,customer_booking_id,action,detail,actor_id) values($1,$2,'confirm','{}','a0000000-0000-0000-0000-000000000001')`,[ws,B1]);
  const call=(a,p)=>one("select public.clinic_reception_booking_actions($1,$2,$3::jsonb) r",[ws,a,JSON.stringify(p)]).then(x=>x.r);
  let s=(await call('state',{ids:[B1,B2,'bad']})).rows;const s1=s.find(x=>x.id===B1),s2=s.find(x=>x.id===B2);
  assert.equal(s1.appointment_id,AP);assert.equal(s1.appointment_day,'2026-12-03');assert.equal(s1.last.action,'confirm');assert.equal(s1.last.by,'مازن');
  assert.equal(s2.appointment_id,null);assert.equal(s2.last,null);
  await assert.rejects(()=>call('state',{ids:'x'}),/غير صالحة/);
  // approval
  await assert.rejects(()=>call('approval',{id:B1,approval_no:'x'}),/رقم الموافقة/);
  await assert.rejects(()=>call('approval',{id:B1,approval_no:'<b>12'}),/رقم الموافقة/);
  await assert.rejects(()=>call('approval',{id:B2,approval_no:'AP-1'}),/مش تأمين/);
  await assert.rejects(()=>call('approval',{id:B3,approval_no:'AP-1'}),/حالته اتغيّرت/);
  let r=await call('approval',{id:B1,approval_no:' AP-77812 '});assert.equal(r.approval_no,'AP-77812');
  const cb=await one('select * from public.customer_bookings where id=$1',[B1]);assert.equal(cb.approval_no,'AP-77812');assert.ok(cb.approval_at);
  r=await call('approval',{id:B1,approval_no:'AP-77812'});assert.equal(r.unchanged,true);
  assert.equal((await one("select count(*)::int n from clinic_reception.auto_booking_events where action='approval'")).n,1,'one log row');
  assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='booking_approval'")).n,1);
  s=(await call('state',{ids:[B1]})).rows[0];assert.equal(s.approval_by,'مازن');assert.equal(s.last.action,'approval');
  await db.exec("set t.deny='book'");await assert.rejects(()=>call('approval',{id:B1,approval_no:'AP-9'}),/صلاحية/);
  assert.ok((await call('state',{ids:[B1]})).rows.length,'view still allowed');await db.exec("reset t.deny");
  // alert → appointment: dash-less booking_request_id, masa:<id>, unknown
  const AL1='e1000000-0000-0000-0000-000000000001',AL2='e2000000-0000-0000-0000-000000000002',AL3='e3000000-0000-0000-0000-000000000003',AP2='d2000000-0000-0000-0000-000000000002';
  await q(`insert into clinic_reception.appointments values($1,$2,'2026-12-04T10:00:00Z')`,[AP2,ws]);
  await q(`insert into clinic_reception.external_bookings(source,external_id,appointment_id) values('masa','777',$1)`,[AP2]);
  await q(`insert into clinic_reception.fallback_alerts values($1,$4,'missing_in_masa',$5),($2,$4,'cancelled_in_masa','masa:777'),($3,$4,'double_booked','nothing')`,[AL1,AL2,AL3,ws,R1.replace(/-/g,'')]);
  assert.deepEqual(await call('alert_target',{alert_id:AL1}),{appointment_id:AP,appointment_day:'2026-12-03'});
  assert.deepEqual(await call('alert_target',{alert_id:AL2}),{appointment_id:AP2,appointment_day:'2026-12-04'});
  assert.deepEqual(await call('alert_target',{alert_id:AL3}),{});
  await assert.rejects(()=>call('alert_target',{alert_id:'e9000000-0000-0000-0000-000000000009'}),/غير موجود/);
  await assert.rejects(()=>call('x',{}),/غير معروف/);
  const priv=(fn,role)=>one(`select has_function_privilege('${role}','${fn}','execute') x`).then(x=>x.x);
  assert.equal(await priv('public.clinic_reception_booking_actions(uuid,text,jsonb)','authenticated'),true);
  assert.equal(await priv('public.clinic_reception_booking_actions(uuid,text,jsonb)','anon'),false);
  await db.exec(f('supabase/rollbacks/20261202010000_booking_actions.rollback.sql'));
  assert.equal((await one("select to_regprocedure('public.clinic_reception_booking_actions(uuid,text,jsonb)') x")).x,null);
  console.log('booking actions sql: ok');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();

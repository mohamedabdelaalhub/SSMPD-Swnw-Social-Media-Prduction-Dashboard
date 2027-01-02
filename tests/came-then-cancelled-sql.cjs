// ci:fast
// 20270104305000: a patient who came and cancelled everything («إلغاء واسترداد») is «ملغي» with the reason, never «لم يحضر»; his laser follow-up is asked for again.
// The setting is the one of tests/cancel-refund-sql.cjs (the real bridge, her own drawer, two services).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const s=fs.readFileSync(path.join(__dirname,'cancel-refund-sql.cjs'),'utf8'),a=s.indexOf('// ---- أ) nothing paid'),b=s.indexOf('`',a);assert(a>0&&b>a,'setup markers moved; update this test');
const mine=String.raw`
await q("create table if not exists clinic_reception.follow_ups(id uuid primary key default gen_random_uuid(),kind text,status text,booked_appointment_id uuid,updated_at timestamptz)");
await q("create table if not exists clinic_reception.follow_up_events(id bigint generated always as identity,follow_up_id uuid,kind text,note text,actor_id uuid)");
const H=require(path.join(R,'tests/helpers/desk-money-db.cjs'));const ID='20270104305000',UP=H.unpin(mig(ID)),DOWN=H.unpin(fs.readFileSync(path.join(R,'supabase/rollbacks/'+ID+'_came_then_cancelled.rollback.sql'),'utf8')),apply=async s=>{await db.exec('reset role');try{await db.exec(s);}catch(e){await db.exec('rollback');throw e;}};
const text=async()=>one("select pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p where p.oid='public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)'::regprocedure"),ap=async x=>{const r=await one('select status,cancel_reason from clinic_reception.appointments where id=$1',[x.a]);return [r.status,r.cancel_reason];};
const F=x=>one("insert into clinic_reception.follow_ups(kind,status,booked_appointment_id) values('laser','booked',$1) returning id",[x.a]),fu=async f=>{const r=await one('select status,booked_appointment_id b from clinic_reception.follow_ups where id=$1',[f.id]);return [r.status,r.b];};
let x=await visitOf();await pay(x,300);await CR(RC,'submit',sub(x,x.o,'cash',{expect_amount:300}));assert.deepEqual(await ap(x),['no_show',null],'the fault');
const t0=await text();await apply(UP);await assert.rejects(()=>apply(UP));assert.equal((await text()).a,t0.a,'rights kept');x=await visitOf();await pay(x,300);await CR(RC,'submit',sub(x,x.o,'cash',{expect_amount:300}));assert.deepEqual(await ap(x),['no_show',null],'the setting is off: as today');await apply(H.on('came_then_cancelled_on'));
x=await visitOf();let f=await F(x);await pay(x,300);const d0=await cash();let r=await CR(RC,'submit',sub(x,x.o,'cash',{expect_amount:300,reason_text:'مش عايز يكمّل'}));
assert.equal(r.status,'done');assert.equal(r.visit_closed,true);assert.equal(d0-await cash(),300);assert.deepEqual(await ap(x),['cancelled','المريض مش عايز يكمّل — مش عايز يكمّل']);assert.deepEqual(await fu(f),['open',null]);
assert.equal((await one('select count(*)::int c from clinic_reception.follow_up_events where follow_up_id=$1',[f.id])).c,1);
// one service of two, and a wrongly entered service: the booking and the follow-up stay
x=await visitOf([svcA,svcB]);f=await F(x);await CR(RC,'submit',sub(x,[x.o[0]]));assert.deepEqual(await ap(x),['arrived',null]);assert.deepEqual(await fu(f),['booked',x.a]);
x=await visitOf();await CR(RC,'submit',{...sub(x,x.o),reason_code:'wrong_service'});assert.deepEqual(await ap(x),['arrived',null]);
await apply(DOWN);assert.deepEqual(await text(),t0,'the exact old text');console.log('PASS came, then cancelled: «ملغي», not «لم يحضر»');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
`;
new Function('require','__dirname','process',s.slice(0,a)+mine+s.slice(b))(m=>require(m),__dirname,process);

// ci:fast
// «تحذير الزيارة الفاضية» (owner 2026-12-05) — no server change: the warning reads clinic_reception_visit_supplies('list').
// PGlite, the real reception functions, as a RECEPTION member (admin 3: view/book/execute) — proves what the screen relies on:
//   the only order cancelled → list.orders is [] and the visit is still open (→ the warning shows);
//   an executed order → list.orders has it (→ no warning); the snapshot orders carry entitlement_id (the package-session key).
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIG='supabase/migrations/20261125200000_supplies_billable_at_service.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec(`create function public.inventory_pricing_list() returns jsonb language plpgsql stable security definer as $$ begin
     return (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'pricing_kind', i.pricing_kind, 'sale_price', 0)), '[]') from public.inventory_items i); end $$;`);
 if(!(await db.query(`select 1 from pg_attribute where attrelid='public.inventory_items'::regclass and attname='pricing_kind'`)).rows.length)await db.exec(`alter table public.inventory_items add column pricing_kind text default 'supply'`);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 await as(1);const w=await call('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),snap=()=>call('clinic_reception_snapshot',[w,date,date]),list=v=>call('clinic_reception_visit_supplies',[w,'list',{visit_id:v}]);
 let s=await snap();const pat=s.patients[0].id,pro=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute']});await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
 await cmd('service',{code:'CNS',name:'كشف',department:dept,price:300,minutes:15,bom:[]});
 s=await snap();const service=s.services.find(x=>x.code==='CNS').id;
 const ag=(await cmd('agreement',{provider_id:pro,service_code:'CNS',rate:0,from:date,to:'2030-01-01',reference:'EMV-AG'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:pro,starts_at:date+'T05:00Z',ends_at:date+'T20:00Z'});
 let hour=5;const visit=async()=>{const a=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:service,starts_at:date+'T'+String(++hour).padStart(2,'0')+':00Z'})).id;const v=(await cmd('arrive',{id:a})).id;return {a,v,o:(await snap()).orders.find(x=>x.visit_id===v).id};};
 const v1=await visit(),v2=await visit();
 await as(3);
 // the package-session key is on every order the screen holds
 assert.ok('entitlement_id' in (await snap()).orders.find(x=>x.id===v1.o),'snapshot orders carry entitlement_id');
 // 1) the only service cancelled → nothing left → the screen warns
 await cmd('order_cancel',{id:v1.o,reason:'المريض مشي'});
 let l=await list(v1.v);assert.equal(l.visit.status,'open');assert.deepEqual(l.orders,[],'cancelled orders are not listed');
 // 2) executed → listed as completed → no warning
 await cmd('execute',{id:v2.o});
 l=await list(v2.v);assert.deepEqual(l.orders.map(o=>o.status),['completed']);
 // 3) still waiting → listed as ordered → no warning (the server executes the simple primary or refuses the close)
 const v3=await visit();await as(3);l=await list(v3.v);assert.deepEqual(l.orders.map(o=>o.status),['ordered']);
 // the empty visit can still be closed (warning only, never a block)
 await cmd('visit_close',{id:v1.v,reason:'المريض مشي'});assert.equal((await list(v1.v)).visit.status,'completed');
 console.log('PASS empty-visit warning (reception, real functions): cancelled-only visit → list.orders [] (warn); executed / waiting → listed (no warn); orders carry entitlement_id; the empty visit still closes.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});

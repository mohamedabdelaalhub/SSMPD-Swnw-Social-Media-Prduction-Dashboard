// ci:fast
// 20270104306000: «تنفيذ» of an included service («شاملة») never charges a supply added above the components, and an item with no sale price never blocks it. Both are settings, off as released.
// The setting is the one of tests/service-supplies-included-sql.cjs (the reception, the store, «جلسة هيدرافيشال» 600 with gel, cream and a tape that has no price).
const fs=require('fs'),assert=require('node:assert/strict'),ID='20270104306000_included_supplies_at_cost',H=require('./helpers/desk-money-db.cjs');
const src=fs.readFileSync('tests/service-supplies-included-sql.cjs','utf8'),end=src.indexOf(' // 1) default «غير شاملة»');assert(end>0,'setup marker moved; update this test');
let UP=H.unpin(fs.readFileSync(`supabase/migrations/${ID}.sql`,'utf8')),DOWN=H.unpin(fs.readFileSync(`supabase/rollbacks/${ID}.rollback.sql`,'utf8'));
const body=async t=>{const {db,as,cmd,inv,moves,visitS,visit,hyd,L1,gel,cream,tape,w}=t;
 const def=async()=>{await db.exec('reset role');const r=(await db.query(`select p.oid::regprocedure::text f,pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception') and p.prokind='f' order by 1`)).rows;await as(1);return r;};
 const file=async s=>{await db.exec('reset role');try{await db.exec(s);}catch(e){await db.exec('rollback');throw e;}finally{await as(1);}};
 const M=(...x)=>x.map(([i,q])=>({item_id:i,quantity:String(q)})),X=(o,m,ok)=>cmd('execute',{id:o,location_id:L1,materials:m,additional_confirmed:!!ok});
 const include=v=>db.exec(`reset role;update clinic_reception.services set supplies_included=${v} where id='${hyd}'`).then(()=>as(1));
 // the per-order answer of 20261206670000, without its price-list text part (that part has its own test)
 await db.exec(`reset role;create function clinic_reception.order_supplies_included(p_order uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
   select coalesce((select s.supplies_included from clinic_reception.orders o join clinic_reception.services s on s.id=o.service_id where o.id=p_order),false)
       or exists(select 1 from clinic_reception.supplies_mode_requests r where r.order_id=p_order and r.status='approved') $$;`);await as(1);
 const d0=await def();
 // before: the consent message, and a charge once consent is ticked
 await include(true);let a=await visitS(hyd);await assert.rejects(()=>X(a.o,M([gel,3],[cream,1],[tape,1])),/أكد موافقة المريض/);
 await X(a.o,M([gel,3],[cream,1],[tape,1]),true);assert.equal(Number((await inv(a.o)).amount),725,'600 + the cream (marked) 85 + 2 gel charged although the service is included');
 await include(false);a=await visitS(hyd);await assert.rejects(()=>X(a.o,M([gel,1],[cream,1],[tape,2]),true),/أكد موافقة المريض/,'consent is there, the item only has no price');
 const placed=async s=>{await db.exec('reset role');const r=await H.place(async(q,a)=>(await db.query(q,a)).rows,s);await as(1);return r;},was=UP;UP=await placed(UP);
 for(const m of was.matchAll(/\('([a-z_.]+\([a-z,]*\))', \$q\$/g)){const k=[...UP.matchAll(/\('([a-z_.]+\([a-z,]*\))', \$q\$/g)][[...was.matchAll(/\('([a-z_.]+\([a-z,]*\))', \$q\$/g)].findIndex(x=>x.index===m.index)][1];if(k!==m[1])DOWN=DOWN.split(m[1]).join(k);}
 await file(UP);await assert.rejects(()=>file(UP));
 const d1=await def();const d2=d1.filter(f=>!/_at_cost_on\(\)$/.test(f.f));assert.deepEqual(d2.map(f=>[f.f,f.a]),d0.map(f=>[f.f,f.a]),'rights kept');assert.equal(d2.filter((f,k)=>f.d!==d0[k].d).length,2,'the execution and its wrapper, nothing else');
 // both settings are off as released: the same refusals and the same charge
 await include(true);a=await visitS(hyd);await assert.rejects(()=>X(a.o,M([gel,3],[cream,1],[tape,1])),/أكد موافقة المريض/);await X(a.o,M([gel,3],[cream,1],[tape,1]),true);assert.equal(Number((await inv(a.o)).amount),725);
 await include(false);a=await visitS(hyd);await assert.rejects(()=>X(a.o,M([gel,1],[cream,1],[tape,2]),true),/أكد موافقة المريض/);
 await file(H.on('included_extra_at_cost_on')+H.on('unpriced_item_at_cost_on'));
 // included: the extra gel at cost, the marked cream still billed, consent or not
 await include(true);
 for(const ok of [false,true]){a=await visitS(hyd);await X(a.o,M([gel,3],[cream,1],[tape,2]),ok);assert.equal(Number((await inv(a.o)).amount),685,'600 + the marked cream');assert.deepEqual(await moves(a.o),['CRM:sale:1','GEL:included:3','TAP:included:2']);}
 // not included: priced pieces are billed as before; the item with no price goes at cost
 await include(false);a=await visitS(hyd);await X(a.o,M([gel,3],[cream,1],[tape,2]));assert.equal(Number((await inv(a.o)).amount),745,'600 + 3 gel + cream');assert.deepEqual(await moves(a.o),['CRM:sale:1','GEL:sale:3','TAP:included:2']);
 // not included, and a per-service exception «not billed» on the gel: the overage still needs «وافق المريض», then it is billed, as before
 await db.exec(`reset role;insert into clinic_reception.service_billing(workspace_id,service_id,item_id,billable,updated_by) values('${w}','${hyd}','${gel}',false,(select id from public.admins limit 1))`);await as(1);
 a=await visitS(hyd);await assert.rejects(()=>X(a.o,M([gel,2],[cream,1],[tape,1])),/أكد موافقة المريض/);await X(a.o,M([gel,2],[cream,1],[tape,1]),true);assert.equal(Number((await inv(a.o)).amount),705,'600 + 1 gel above the component + cream');
 await file(DOWN);assert.deepEqual(await def(),d0,'the exact old text');await assert.rejects(()=>file(DOWN));
 console.log('PASS an included service charges no added supply, and an item with no price blocks nothing');process.exit(0);
};
new Function('require','body','process',src.slice(0,end)+'\n return body({db,as,call,cmd,inv,moves,visitS,visit,hyd,L1,gel,cream,tape,SM,w,id});})().catch(e=>{console.error(e);process.exit(1);});')(m=>require(m),body,process);

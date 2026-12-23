// ci:fast
// 20261223300000: the «today» switch inside the reception snapshot. The REAL chain: tables, layers and hide-money wrapper from the migrations
// (helpers/reception-bridge + the later layers), random patients, visits, invoices, packages, balances and messages. The full snapshot does not change; every
// light row is the full row; nobody of the day is missing or half loaded; the tabs forget nobody; the live dry-run file; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8'),FL=fs.readdirSync('supabase/migrations'),M=p=>R('supabase/migrations/'+FL.find(x=>x.startsWith(p)));
const N='20261223300000_reception_day_light',MIG=M(N),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/reception-day-light-live-rollback.sql'),body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG));assert.match(LIVE.trim(),/rollback;$/);
const cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
const under=n=>`alter function public.clinic_reception_snapshot(uuid,date,date) rename to ${n};alter function public.${n}(uuid,date,date) set schema clinic_reception;`;
const pass=n=>under(n)+`create function public.clinic_reception_snapshot(p_workspace uuid,p_from date default current_date,p_to date default current_date) returns jsonb language sql security definer as $f$select clinic_reception.${n}(p_workspace,p_from,p_to)$f$;`;
(async()=>{const b=await boot(['reception_canonical_catalog','reception_management_pilot','reception_consultation_eligibility','reception_provider_service_scopes']),{db,id}=b;const q=async(s,a)=>(await db.query(s,a)).rows,one=async(s,a)=>Object.values((await q(s,a))[0])[0];
try{await db.exec('reset role');
 await db.exec(pass('snapshot_before_closures'));for(const p of ['20261117130000','20261121170000','20261122020000','20261122060000','20261122130000','20261122240000','20261127150000','20261210970000'])await db.exec(M(p));
 const ER=M('20261203010000'),MS=M('20261205210000');
 await db.exec(`set check_function_bodies=off;create function clinic_reception.provider_restricted_departments(uuid) returns text[] language sql stable as $f$select '{}'::text[]$f$;${under('snapshot_before_er_nursing')}${cut(ER,'create function public.clinic_reception_snapshot(','\nend $$;')}
  create or replace function public.money_scope() returns text language sql stable as $f$select case when public.has_role('nursing') or public.has_role('customer_service') then 'none' else 'all' end$f$;
  ${cut(MS,'create function clinic_reception.money_key(','\n$$;')}${cut(MS,'create function clinic_reception.money_strip(','\n$$;')}${cut(MS,'create function clinic_reception.money_flag(','\n$$;')}
  ${under('snapshot_before_money_scope')}${cut(MS,'create function public.clinic_reception_snapshot(','\nend $$;')}${pass('snapshot_before_post_at_finish')}${pass('snapshot_before_ortho_plan')}${pass('snapshot_before_new_year')}
  create or replace function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql as $f$begin return;end$f$;create or replace function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql as $f$begin return;end$f$;
  revoke all on all functions in schema clinic_reception from public;alter table clinic_finance.shifts add column if not exists ended_at timestamptz;create table if not exists public.admin_extra_roles(admin_id uuid,role text);alter table admins add column if not exists user_id uuid default gen_random_uuid();set session_replication_role=replica;`);
 const WS=id(500),D='2026-12-23',U=n=>id(1000+n);let seed=11;const rnd=n=>{seed=(seed*1103515245+12345)%2147483648;return Math.floor(seed/65536)%n;};
 await db.exec(`update clinic_reception.settings set live_enabled=true,cutover_at=now();insert into clinic_reception.workspaces(id,name,mode,owner_id) values('${WS}','حي','live','${id(1)}');update admins set role='reception' where id='${id(3)}';insert into admins(id,role,active) values('${id(4)}','nursing',true) on conflict(id) do update set role='nursing';insert into clinic_reception.members(workspace_id,admin_id,capabilities) values('${WS}','${id(3)}','{view,book,collect,review}'),('${WS}','${id(4)}','{view}');
  create or replace function clinic_reception.today() returns date language sql stable as $f$select date '${D}'$f$;`);
 const cols=async t=>(await q(`select column_name c from information_schema.columns where table_schema='clinic_reception' and table_name=$1 and is_nullable='NO' and column_default is null`,[t])).map(x=>x.c);
 if(process.env.COLS)for(const t of ['patients','providers','services','appointments','visits','orders','invoices','packages','payments','allocations','journal','journal_lines','outbox','package_templates','requests'])console.log(t,(await cols(t)).join(' '));
 const ins=async(t,o)=>{const k=Object.keys(o);await db.query(`insert into clinic_reception.${t}(${k.join(',')}) values(${k.map((_,i)=>'$'+(i+1)).join(',')})`,Object.values(o));};
 const NP=60;for(let i=0;i<4;i++)await ins('providers',{id:U(i),workspace_id:WS,name:'ط'+i,department:i%2?'جلدية':'أسنان',branch:'حدائق'});
 for(let i=0;i<30;i++)await ins('services',{id:U(100+i),workspace_id:WS,code:'S'+i,name:'خدمة '+i,department:i%2?'جلدية':'أسنان',price:100+i,minutes:15,placeholder:i===29});
 for(let i=0;i<NP;i++)await ins('patients',{id:U(200+i),workspace_id:WS,patient_id:U(300+i),name:'م'+i,phone:'0100000'+(1000+(i%50)),file_no:'P'+i,created_by:id(1)});
 await ins('package_templates',{id:U(400),workspace_id:WS,code:'T',version:1,name:'باكج',price:500,visits:2,validity_days:30,terms:'شروط'});
 let n=5000;const nx=()=>id(++n);const money=async(p,acc,v)=>{const j=nx();await ins('journal',{id:j,workspace_id:WS,source:'t'+n,source_id:nx(),dimensions:JSON.stringify({patient_id:p}),description:'قيد',actor_id:id(1),created_at:'2026-11-01'});await ins('journal_lines',{entry_id:j,account:acc,debit:v>0?v:0,credit:v<0?-v:0});};
 for(let i=0;i<NP;i++){const p=U(200+i),days=i<12?[D]:i<20?['2026-12-22']:['2026-11-0'+(1+i%9)];if(i%3===0)days.push('2026-10-05');if(i%7===0)days.push('2026-12-30');
  for(const d of days){const a=nx(),v=nx(),o=nx(),iv=nx();await ins('appointments',{id:a,workspace_id:WS,patient_id:p,provider_id:U(rnd(4)),service_id:U(100+rnd(28)),starts_at:d+' 12:00+02',ends_at:d+' 12:15+02',created_by:id(1)});
   await ins('outbox',{id:nx(),workspace_id:WS,appointment_id:a,kind:'reminder',version:'v'+n,body:'رسالة',status:['draft','approved','cancelled'][rnd(3)],created_by:id(1),created_at:d+' 10:00+02'});if(d>D)continue;
   await ins('visits',{id:v,workspace_id:WS,appointment_id:a,patient_id:p,opened_by:id(1),opened_at:d+' 12:01+02'});await ins('orders',{id:o,workspace_id:WS,visit_id:v,service_id:U(100+rnd(28)),provider_id:U(0),price:200,snapshot:'{"name":"خ"}',created_by:id(1)});
   await ins('invoices',{id:iv,workspace_id:WS,patient_id:p,visit_id:v,order_id:o,kind:'service',amount:200,created_at:d+' 13:00+02',description:'خدمة'});if(rnd(2)){const y=nx();await ins('payments',{id:y,workspace_id:WS,patient_id:p,method:'cash',amount:200,created_by:id(3),reference:'R'+n,created_at:d+' 14:00+02'});await ins('allocations',{id:nx(),workspace_id:WS,invoice_id:iv,payment_id:y,source:'payment',amount:200});}else await money(p,'1122',200);}
  if(i%5===0)await ins('packages',{id:nx(),workspace_id:WS,patient_id:p,template_id:U(400),name:'باكج',contract_price:500,visits:2,expires_on:'2027-06-01',terms:'شروط',created_by:id(1)});if(i%11===0)await money(p,'2150',-50);}
 // someone who paid today without a visit; a waiting request about an old invoice
 await ins('payments',{id:nx(),workspace_id:WS,patient_id:U(240),method:'cash',amount:70,created_by:id(3),reference:'ADV',created_at:D+' 15:00+02'});
 const oldInv=(await q(`select id,patient_id from clinic_reception.invoices where created_at<'2026-11-20' order by id limit 1`))[0];await ins('requests',{id:nx(),workspace_id:WS,kind:'refund',subject_id:oldInv.id,amount:10,payload:'{}',reason:'سبب',evidence:'م',created_by:id(3),status:'pending'});
 await db.exec('set session_replication_role=origin');
 const as=n=>db.exec(`select set_config('test.admin','${id(n)}',false)`),full=(f=D,t=D)=>one('select public.clinic_reception_snapshot($1,$2,$3)',[WS,f,t]),sigs=()=>q("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') order by 1");
 const norm=o=>Object.fromEntries(Object.entries(o).map(([k,v])=>[k,Array.isArray(v)?v.map(x=>JSON.stringify(x)).sort():v]).sort()),d0=await sigs(),ranges=[[D,D],['2026-12-22',D],['2026-12-30','2026-12-30'],['2026-12-01','2026-12-01']],was={};
 for(const w of [1,3,4]){await as(w);for(const r of ranges)was[w+r]=norm(await full(...r));}
 await as(1);const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW||rows.some(r=>r.ok!==true))console.table(rows);assert(rows.length>=20&&rows.every(r=>r.ok===true));assert(rows.some(r=>/no money/.test(r.chk)));assert.deepEqual(await sigs(),d0,'nothing kept');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const LISTS=['patients','services','invoices','packages','templates','outbox','provider_service_scopes','light'];let light=0,all=0;
 for(const w of [1,3,4]){await as(w);for(const r of ranges){const f=await full(...r);assert.deepEqual(norm(f),was[w+r],'the full snapshot is the same');
   const d=await one('select public.clinic_reception_day($1,$2,$3)',[WS,...r]);assert.equal(d.light,true);assert(!('provider_service_scopes' in d));const nf=norm(f),nd=norm(d);for(const k of Object.keys(f))if(!LISTS.includes(k))assert.deepEqual(nd[k],nf[k],k);
   for(const k of ['patients','services','invoices','packages','outbox']){const by=new Map(f[k].map(x=>[x.id,x]));for(const x of d[k])assert.deepEqual(x,by.get(x.id),k);light+=d[k].length;all+=f[k].length;}
   assert.equal(d.templates.length,0);const pid=new Set(d.patients.map(x=>x.id)),sid=new Set(d.services.map(x=>x.id));
   for(const x of [...f.appointments,...f.visits,...f.payments])assert(pid.has(x.patient_id));for(const x of [...f.appointments,...f.orders])assert(sid.has(x.service_id));assert(sid.has(U(129)),'«تتحدد عند الحضور»');assert(pid.has(oldInv.patient_id),'the waiting request');
   for(const k of ['invoices','packages'])assert.deepEqual(d[k].map(x=>x.id).sort(),f[k].filter(x=>pid.has(x.patient_id)).map(x=>x.id).sort(),k+' complete per patient');
   // the message panel of the day counts the same
   const pend=o=>(o.outbox||[]).filter(x=>(x.target_role||'patient')==='patient'&&x.status!=='cancelled'&&!x.delivered_at).length;assert.equal(pend(d),pend(f));}
  const f=await full();for(const set of ['balances','packages']){const t=await one('select public.clinic_reception_patients_money($1,$2)',[WS,JSON.stringify({set})]);for(const k of ['patients','invoices','packages']){const by=new Map(f[k].map(x=>[x.id,x]));for(const x of t[k])assert.deepEqual(x,by.get(x.id),set+' '+k);}
   if(set==='packages')assert.equal(t.packages.length,f.packages.length);else{const has=new Set(t.patients.map(x=>x.id)),inv=new Set(t.invoices.map(x=>x.id));for(const p of f.patients)if(+p.due||+p.credit||p.has_due||p.has_credit)assert(has.has(p.id),'balance');for(const i of f.invoices)if(+i.due>0||i.unpaid)assert(inv.has(i.id),'unpaid');
    if(w!==4){const sum=(o,k)=>o.patients.reduce((a,p)=>a+Math.max(0,+p[k]),0);assert.equal(sum(t,'due'),sum(f,'due'));assert.equal(sum(t,'credit'),sum(f,'credit'));assert(sum(t,'due')>0&&t.patients.length<f.patients.length);}}}
  const one1=await one('select public.clinic_reception_patients_money($1,$2)',[WS,JSON.stringify({ids:[U(200)]})]);assert.deepEqual(one1.patients,f.patients.filter(x=>x.id===U(200)));assert.deepEqual(one1.invoices.map(x=>x.id).sort(),f.invoices.filter(x=>x.patient_id===U(200)).map(x=>x.id).sort());
  if(w===4)assert(!JSON.stringify(one1).includes('"due"')&&'has_due' in one1.patients[0],'amounts hidden');
  assert.deepEqual(norm(await full()),was[w+[D,D]],'the switch is off again after a light call');}
 assert(light<all*0.75,light+' '+all);
 for(const p of ['{}','{"ids":[]}','{"set":"x"}'])await assert.rejects(()=>one('select public.clinic_reception_patients_money($1,$2)',[WS,p]),/اختار المريض/);await assert.rejects(()=>one('select public.clinic_reception_day($1,$2,$3)',[WS,'2026-01-01','2026-12-01']),/93/);
 await as(9);await assert.rejects(()=>one('select public.clinic_reception_day($1,$2,$2)',[WS,D]),/الدخول|صلاحية/);await as(1);
 await db.exec(RB);assert.deepEqual(await sigs(),d0,'exact rollback');await assert.rejects(()=>db.exec(RB));await db.exec('rollback');
 console.log(`PASS reception day light: 3 roles × 4 periods; full snapshot unchanged; ${light} light rows of ${all}, each = the full row; nobody missing or half loaded; tabs forget nobody; live dry-run file; exact rollback.`);
}catch(e){console.error(e.message.slice(0,1500),(e.where||'').slice(0,400),(e.stack||'').split('\n').filter(x=>x.includes('day-light')).join(' '));process.exitCode=1;}finally{await db.close();}})();

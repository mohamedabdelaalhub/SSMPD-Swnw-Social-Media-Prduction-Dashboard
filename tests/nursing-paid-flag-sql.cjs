// 20261228160000_nursing_paid_flag on PGlite: the nursing day list gains "paid" (yes / no / null when there is no visit), nothing else. The real chain up to
// 20261122310000 (as tests/nursing-attendance-routing-sql.cjs) with two layers above it, as the live server has, and the real visit_to_collect of 20261205100000.
// Same rights, wrappers and owner; refused twice, refused when the anchor is not there once; the rollback gives the exact old text; the live test carries the same bodies
// and is run here too.
require('./helpers/fixed-day.cjs');
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const da=fs.readFileSync(path.join(__dirname,'doctor-assistant-nursing-sql.cjs'),'utf8'),ar=fs.readFileSync(path.join(__dirname,'nursing-attendance-routing-sql.cjs'),'utf8');
const LAST="${mig('doctor_assistant_nursing_screen')}]",PEOPLE=JSON.parse(ar.match(/const PEOPLE=(".*?");\n/)[1]),i=ar.indexOf('const HR='),j=ar.indexOf('const setup=');
assert(da.includes(PEOPLE)&&da.includes(LAST)&&i>0&&j>i,'setup markers moved; update this test');
const HR=new Function(ar.slice(i,j)+'return HR;')();
const setup=da.slice(0,da.indexOf('const body=`')).replace(PEOPLE,()=>HR).replace(LAST,()=>"${mig('doctor_assistant_nursing_screen')},${mig('nursing_attendance_routing')}]");
/* eslint-disable no-undef */
async function bodyFn(){
const fs=require('fs'),ID='20261228160000_nursing_paid_flag',UP=fs.readFileSync('supabase/migrations/'+ID+'.sql','utf8'),DOWN=fs.readFileSync('supabase/rollbacks/'+ID+'.rollback.sql','utf8'),LIVE=fs.readFileSync('tests/nursing-paid-flag-live-rollback.sql','utf8');
const cut=(s,k)=>s.split('-- >>> '+k+' >>>')[1].split('-- <<< '+k+' <<<')[0];
assert.equal(cut(LIVE,'body'),cut(UP,'body'),'the live test carries the migration');assert.equal(cut(LIVE,'rollback'),cut(DOWN,'rollback'),'and the rollback');
const q=async(sql,a)=>{const r=await owner(sql,a);await as(1);return r;},run=async s=>{await db.exec('reset role;');try{return await db.exec(s);}catch(e){await db.exec('rollback').catch(()=>{});throw e;}finally{await as(1);}};await as(1);
await q('update clinic_reception.settings set live_enabled=true,cutover_at=coalesce(cutover_at,now())');
// what a visit still owes: the real function; credit is none here
const ca=fs.readFileSync('supabase/migrations/20261205100000_collect_at_arrival.sql','utf8');
await run("create or replace function clinic_reception.credit_free(uuid,uuid) returns numeric language sql stable as $$select 0::numeric$$;"+ca.slice(ca.indexOf('create function clinic_reception.order_patient_estimate'),ca.indexOf('create table clinic_reception.arrival_pay_later')));
// the layers of the live server above the list (20261125210000, 20261221320000)
const wrap=(to,schema)=>`alter function public.clinic_reception_nursing(uuid,text,jsonb) rename to ${to};${schema?`alter function public.${to}(uuid,text,jsonb) set schema ${schema};`:''}revoke all on function ${schema||'public'}.${to}(uuid,text,jsonb) from public,anon,authenticated;
 create function public.clinic_reception_nursing(p_workspace uuid,p_action text,p_payload jsonb default '{}') returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$begin return ${schema||'public'}.${to}(p_workspace,p_action,p_payload);end$$;
 revoke all on function public.clinic_reception_nursing(uuid,text,jsonb) from public,anon;grant execute on function public.clinic_reception_nursing(uuid,text,jsonb) to authenticated;`;
await run(wrap('nursing_before_vitals','clinic_reception')+wrap('nursing_before_doctor_scope'));
const N=async(n,a,p)=>{await as(n);try{return await call('clinic_reception_nursing',[live,a,p||{}]);}finally{await as(1);}};
const svc=(await snap(live)).services.find(x=>x.code==='DERM').id,dental=(await cmd(live,'provider',{name:'د. أسنان تجريبي',department:'الاسنان',branch:'حدائق الأهرام'})).id;
for(const [k,r] of [[42,'nursing'],[46,'head_nursing'],[45,'sono_doctor'],[47,'reception']])await q("insert into public.admins(id,email,name,role,active) values($1,$2,'حساب تجريبي',$3,true) on conflict (id) do update set role=$3,active=true",[id(k),'t'+k+'@test',r]);
for(const k of [42,45,46,47])await q("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,array['view','execute']) on conflict do nothing",[live,id(k)]).catch(()=>{});
await q("insert into clinic_people.people(admin_id,department,job_title) values($1,'التمريض','ممرضة أسنان')",[id(42)]);
const T="((clinic_reception.today()::timestamp+interval '12 hours') at time zone 'Africa/Cairo')";
const pat=(await q('select id from clinic_reception.patients where workspace_id=$1 limit 1',[live]))[0].id;
const mk=async(st)=>(await q("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,"+T+","+T+"+interval '20 minutes',$5,$6) returning id",[live,pat,dental,svc,st,id(1)]))[0].id;
const booked=await mk('booked'),owes=await mk('arrived'),free=await mk('arrived');
const visit=async ap=>(await q("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4) returning id",[live,ap,pat,id(1)]))[0].id;
const vOwes=await visit(owes);await visit(free);
const cols=(await q("select column_name c from information_schema.columns where table_schema='clinic_reception' and table_name='orders' and is_nullable='NO' and column_default is null order by ordinal_position")).map(x=>x.c);
const val={workspace_id:live,visit_id:vOwes,service_id:svc,provider_id:dental,quantity:1,price:370,discount:0,snapshot:JSON.stringify({name:'خدمة تجريبية',department:'الاسنان',bom:[]}),created_by:id(1),status:'ordered',package_id:null},use=[...new Set(cols.filter(c=>c in val).concat(['price','quantity','snapshot','status']))];
assert.deepEqual(cols.filter(c=>!(c in val)&&c!=='id'),[],'orders columns this test fills');
await q('insert into clinic_reception.orders('+use.join(',')+') values('+use.map((_,k)=>'$'+(k+1)).join(',')+')',use.map(c=>val[c]));
const by=d=>Object.fromEntries(d.appointments.map(a=>[a.id,a])),strip=d=>JSON.stringify({...d,appointments:d.appointments.map(({paid,...a})=>a).sort((a,b)=>a.id<b.id?-1:1)});
const fns=()=>q("select p.oid::regprocedure::text s,pg_get_functiondef(p.oid) d,p.proacl::text a,p.proowner o from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception') and p.prokind='f' order by 1");
const day0=await N(42,'day'),head0=await N(46,'day'),F0=await fns();assert(day0.appointments.length>=3&&!('paid' in day0.appointments[0]));
await run(UP);
const F1=await fns(),ch=F1.filter((f,k)=>f.d!==F0[k].d);assert.deepEqual(ch.map(f=>f.s),['clinic_reception.nursing_before_vitals(uuid,text,jsonb)'],'one function, the one that builds the list');assert.deepEqual(F1.map(f=>[f.s,f.a,f.o]),F0.map(f=>[f.s,f.a,f.o]),'owner and rights');
let d=await N(42,'day');assert.equal(strip(d),strip(day0),'nothing else changed');assert.equal(strip(await N(46,'day')),strip(head0));
assert.deepEqual([by(d)[owes].paid,by(d)[free].paid,by(d)[booked].paid],[false,true,null]);assert(!JSON.stringify(d).includes('370'),'no amount');
await q("update clinic_reception.orders set status='cancelled' where visit_id=$1",[vOwes]);assert.equal(by(await N(42,'day'))[owes].paid,true,'nothing left to collect');await q("update clinic_reception.orders set status='ordered' where visit_id=$1",[vOwes]);
const err=async(n,a)=>{try{await N(n,a);return 'passed';}catch(e){return e.message;}};assert.notEqual(await err(45,'day'),'passed','a doctor alone is refused as before');assert.notEqual(await err(47,'day'),'passed','reception alone is refused as before');
await as(42);await assert.rejects(()=>db.query('select clinic_reception.visit_to_collect($1)',[vOwes]),/permission denied/,'a nurse cannot ask for the amount');await as(1);
await assert.rejects(()=>run(UP),/من قبل/);
await run(DOWN);assert.deepEqual(await fns(),F0,'the exact old text');await assert.rejects(()=>run(DOWN),/0 دالة/);
// another server: the list missing, or held by two functions → refused, nothing changed
await run("create function clinic_reception.nursing_before_copy(uuid,text,jsonb) returns jsonb language sql as $z$ select null::jsonb /* 'ticket_no', x.ticket_no, 'triage', x.triage, */ $z$;");await assert.rejects(()=>run(UP),/2 دالة/);await run('drop function clinic_reception.nursing_before_copy(uuid,text,jsonb)');
assert.deepEqual(await fns(),F0);
// the live dry-run itself
await run("alter table public.admins add column if not exists user_id uuid,add column if not exists created_at timestamptz default now();update public.admins set user_id=id;");
await run("create or replace function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;");const F2=await fns();
const out=await run(LIVE),rows=out.flatMap(r=>r.rows||[]).filter(r=>r&&r.result);assert(rows.length>=14&&rows.every(r=>r.result==='PASS'),JSON.stringify(rows,null,1));assert(!/تجريبي|TEST|370/.test(JSON.stringify(rows)),'counts only');assert(rows.some(r=>/1 collected, 1 not collected, 1 without a visit/.test(r.actual)),JSON.stringify(rows));
assert.deepEqual(await fns(),F2,'nothing kept');
await db.close();console.log('PASS nursing paid flag: yes / no / null, one function changed, same rights and wrappers, no amount, refused twice and on an unknown server, exact rollback, live dry-run');}
const body='\n{'+bodyFn.toString().replace(/^async function bodyFn\(\)\{/,'').replace(/\}$/,'')+'}})().catch(e=>{console.error(e);process.exit(1);});';
const runner=da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g,'nursing-paid-run-');
const file=path.join(require('os').tmpdir(),'nursing-paid-outer-'+process.pid+'.cjs');
fs.writeFileSync(file,setup.replace(/__dirname/g,JSON.stringify(__dirname))+'const body='+JSON.stringify(body)+';\n'+runner);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}

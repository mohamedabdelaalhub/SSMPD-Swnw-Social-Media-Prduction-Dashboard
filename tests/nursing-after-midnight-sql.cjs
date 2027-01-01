// 20261228170000_nursing_after_midnight on PGlite, on a clock moved inside one run: 01:30 (the working day is still yesterday) → 04:01 → noon.
// A visit booked and arrived at 01:25 is in clinic_reception_nursing('day') and its service in clinic_reception_performer('today'), once, and can be executed;
// a 10:00 booking that has not arrived is not; at 04:01 nothing doubles; at noon both answers are what the old functions give. Real chain up to 20261127340000
// (the working day) with the real performer 'today'. Either order with 20261228160000; the live dry-run carries the same bodies and is run here too.
const RD=Date,cairo=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
let off=0;global.Date=class extends RD{constructor(...a){if(a.length)super(...a);else super(RD.now()+off);}static now(){return RD.now()+off;}};
// day = '2026-12-29': no summer-time change near it
global.__at=t=>{off=RD.parse(t+'+02:00')-RD.now();};global.__at('2026-12-28T12:00:00');
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const da=fs.readFileSync(path.join(__dirname,'doctor-assistant-nursing-sql.cjs'),'utf8'),ar=fs.readFileSync(path.join(__dirname,'nursing-attendance-routing-sql.cjs'),'utf8');
const LAST="${mig('doctor_assistant_nursing_screen')}]",PEOPLE=JSON.parse(ar.match(/const PEOPLE=(".*?");\n/)[1]),i=ar.indexOf('const HR='),j=ar.indexOf('const setup=');
assert(da.includes(PEOPLE)&&da.includes(LAST)&&i>0&&j>i,'setup markers moved; update this test');
const HR=new Function(ar.slice(i,j)+'return HR;')();
const setup=da.slice(0,da.indexOf('const body=`')).replace(PEOPLE,()=>HR).replace(LAST,()=>"${mig('doctor_assistant_nursing_screen')},${mig('nursing_attendance_routing')},${mig('business_day')}]");
/* eslint-disable no-undef */
async function bodyFn(){
const fs=require('fs'),F=(d,id,x='')=>fs.readFileSync('supabase/'+d+'/'+id+x+'.sql','utf8'),ID='20261228170000_nursing_after_midnight',PAID='20261228160000_nursing_paid_flag',UP=F('migrations',ID),DOWN=F('rollbacks',ID,'.rollback'),LIVE=fs.readFileSync('tests/nursing-after-midnight-live-rollback.sql','utf8');
const cut=(s,k)=>s.split('-- >>> '+k+' >>>')[1].split('-- <<< '+k+' <<<')[0];
assert.equal(cut(LIVE,'body'),cut(UP,'body'),'the live test carries the migration');assert.equal(cut(LIVE,'rollback'),cut(DOWN,'rollback'),'and the rollback');
const at=t=>global.__at(t),q=async(sql,a)=>{const r=await owner(sql,a);await as(1);return r;},run=async s=>{await db.exec('reset role;');try{return await db.exec(s);}catch(e){await db.exec('rollback').catch(()=>{});throw e;}finally{await as(1);}};await as(1);
await q('update clinic_reception.settings set live_enabled=true,cutover_at=coalesce(cutover_at,now())');
// the real performer list of 20261125210000 with its helpers; what it only prints is a stub (stores, billable) and execute is not part of this change
const pv=F('migrations','20261125210000_supplies_performer_vitals');
await run("create or replace function clinic_reception.performer_role_ok() returns boolean language sql stable security definer set search_path=pg_catalog,public as $$select public.has_role('nursing') or public.has_role('head_nursing') or public.has_role('super_admin')$$;"+
 "create or replace function clinic_reception.item_billable(uuid,uuid) returns boolean language sql stable as $$select false$$;create or replace function clinic_reception.consume_location_ok(uuid,text,uuid) returns boolean language sql stable as $$select true$$;create or replace function clinic_reception.performer_locations(uuid,jsonb) returns jsonb language sql stable as $$select '[]'::jsonb$$;create or replace function clinic_reception.admin_name(uuid) returns text language sql stable as $$select 'x'::text$$;alter table clinic_reception.items add column if not exists patient_billable boolean not null default false;"+
 pv.slice(pv.indexOf('create function clinic_reception.performer_scope'),pv.indexOf('-- stores the caller may pick'))+pv.slice(pv.indexOf('create function public.clinic_reception_performer('),pv.indexOf('revoke all on function public.clinic_reception_performer('))+"revoke all on function public.clinic_reception_performer(uuid,text,jsonb) from public,anon;grant execute on function public.clinic_reception_performer(uuid,text,jsonb) to authenticated;");
const C=async(f,a,p)=>{await as(42);try{return await call(f,[live,a,p||{}]);}finally{await as(1);}},list=async p=>(await C('clinic_reception_nursing','day',p)).appointments.map(x=>x.id),svcs=async()=>(await C('clinic_reception_performer','today')).orders.map(x=>x.id);
const svc=(await snap(live)).services.find(x=>x.code==='DERM').id,dental=(await cmd(live,'provider',{name:'د. أسنان تجريبي',department:'الاسنان',branch:'حدائق الأهرام'})).id;
for(const [k,r] of [[42,'nursing'],[46,'head_nursing']]){await q("insert into public.admins(id,email,name,role,active) values($1,$2,'حساب تجريبي',$3,true) on conflict (id) do update set role=$3,active=true",[id(k),'t'+k+'@test',r]);await q("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,array['view','execute']) on conflict do nothing",[live,id(k)]).catch(()=>{});}
await q("insert into clinic_people.people(admin_id,department,job_title) values($1,'التمريض','ممرضة أسنان')",[id(42)]);
const pat=(await q('select id from clinic_reception.patients where workspace_id=$1 limit 1',[live]))[0].id;
const mk=async(t,st)=>(await q("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,$5::timestamptz,$5::timestamptz+interval '20 minutes',$6,$7) returning id",[live,pat,dental,svc,t+'+02:00',st,id(1)]))[0].id;
const open=async(ap,t)=>{const v=(await q("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by,opened_at) values($1,$2,$3,$4,$5) returning id",[live,ap,pat,id(1),t+'+02:00']))[0].id;
 return (await q("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,quantity,price,discount,snapshot,status,created_by) values($1,$2,$3,$4,1,370,0,$5,'ordered',$6) returning id",[live,v,svc,dental,JSON.stringify({code:'DERM',name:'خدمة تجريبية',department:'الاسنان',bom:[]}),id(1)]))[0].id;};
const N='2026-12-29T',O='2026-12-28T';
const evening=await mk(O+'23:30:00','arrived'),oEvening=await open(evening,O+'23:25:00'),late=await mk(O+'23:50:00','arrived'),oLate=await open(late,N+'00:10:00');
const night=await mk(N+'01:25:00','arrived'),oNight=await open(night,N+'01:25:00'),finished=await mk(N+'00:40:00','completed'),booked=await mk(N+'10:00:00','booked'),noshow=await mk(N+'01:00:00','no_show'),gone=await mk(N+'01:10:00','cancelled'),nextDay=await mk('2026-12-30T01:00:00','arrived');
const same=(a,b,m)=>assert.deepEqual([...a].sort(),[...b].sort(),m),both=async()=>JSON.stringify([await C('clinic_reception_nursing','day'),await C('clinic_reception_performer','today')]);
const fns=()=>q("select p.oid::regprocedure::text s,pg_get_functiondef(p.oid) d,p.proacl::text a,p.proowner o from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception') and p.prokind='f' order by 1");
// today's behaviour
at(N+'01:30:00');assert.equal((await q("select clinic_reception.today()::text d"))[0].d,'2026-12-28');same(await list(),[evening,late],'the fault: the 01:25 visit is in no list');same(await svcs(),[oEvening]);
const old={};for(const t of [O+'15:00:00',O+'23:59:00',N+'04:01:00',N+'12:00:00']){at(t);old[t]=await both();}
const F0=await fns();await run(UP);const F1=await fns();assert.deepEqual(F1.filter((f,k)=>f.d!==F0[k].d).map(f=>f.s),['clinic_reception_nursing(uuid,text,jsonb)','clinic_reception_performer(uuid,text,jsonb)'],'two functions');assert.deepEqual(F1.map(f=>[f.s,f.a,f.o]),F0.map(f=>[f.s,f.a,f.o]),'owner and rights');
// 01:30
at(N+'01:30:00');same(await list(),[evening,late,night,finished],'who arrived on the new date, once; not the 10:00 booking, no-show, cancelled or the day after');same(await svcs(),[oEvening,oLate,oNight],'and the services of the visits opened since midnight');
assert.equal((await C('clinic_reception_nursing','day')).date,'2026-12-28','the working day itself is unchanged');same(await list({date:'2026-12-28'}),[evening,late],'a named date is only that date');
await C('clinic_reception_nursing','prep_set',{appointment_id:night,item:'استلام المريض',done:true});await C('clinic_reception_nursing','triage_save',{appointment_id:night,status:'recorded',pulse:76});const row=(await C('clinic_reception_nursing','day')).appointments.find(x=>x.id===night);assert.deepEqual([row.prep,row.triage],[['استلام المريض'],'recorded'],'steps 1 and 2 work');
await q("delete from clinic_reception.nursing_prep where appointment_id=$1",[night]);await q("delete from clinic_reception.visit_triage_log where appointment_id=$1",[night]).catch(()=>{});await q("delete from clinic_reception.visit_triage where appointment_id=$1",[night]);
// the last minute before, and the cutoff
at(N+'03:59:00');same(await list(),[evening,late,night,finished]);at(N+'04:01:00');same(await list(),[night,finished,booked,noshow],'by its own date, once');same(await svcs(),[oLate,oNight]);
for(const t in old){at(t);assert.equal(await both(),old[t],'identical to before at '+t);}
// 20261228160000 before or after this one, and both rollbacks in any order
await run("create or replace function clinic_reception.visit_to_collect(uuid) returns numeric language sql stable as $$select 0::numeric$$;");const F2=await fns();
await run(F('migrations',PAID));at(N+'01:30:00');assert.equal((await C('clinic_reception_nursing','day')).appointments.find(x=>x.id===night).paid,true);await run(DOWN);same(await list(),[evening,late]);await run(UP);await run(F('rollbacks',PAID,'.rollback'));assert.deepEqual(await fns(),F2);
await assert.rejects(()=>run(UP),/0 دالة/,'not twice');await run(DOWN);await assert.rejects(()=>run(DOWN),/0 دالة/);const F3=await fns();assert.deepEqual(F3.filter(f=>!/visit_to_collect/.test(f.s)),F0.filter(f=>!/visit_to_collect/.test(f.s)),'the exact old text');
// performer missing on a server: refused, and the nursing list is not left half changed
await run('alter function public.clinic_reception_performer(uuid,text,jsonb) rename to other_name');await assert.rejects(()=>run(UP),/رقم 2/);await run('alter function public.other_name(uuid,text,jsonb) rename to clinic_reception_performer');assert.deepEqual(await fns(),F3);
// «نفّذت ✓» at 01:30 by the nurse, through the real command
at(O+'15:00:00');const ag=(await cmd(live,'agreement',{provider_id:dental,service_code:'DERM',rate:0,from:'2026-12-01',to:'2030-01-01',reference:'TEST'})).id;await as(3);await cmd(live,'agreement_review',{id:ag,approve:true});await as(1);
await run(UP);at(N+'01:30:00');const ex=await C('clinic_reception_performer','execute',{order_id:oNight,no_materials:true,material_note:'تجربة'});assert.equal(ex.order_id,oNight);assert.equal((await C('clinic_reception_performer','today')).orders.find(x=>x.id===oNight).status,'completed');await run(DOWN);
// the live dry-run itself, in the daytime and at night
await run("alter table public.admins add column if not exists user_id uuid,add column if not exists created_at timestamptz default now();update public.admins set user_id=id;create or replace function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;");const F4=await fns();
for(const t of [N+'12:00:00',N+'01:30:00']){at(t);const rows=(await run(LIVE)).flatMap(r=>r.rows||[]).filter(r=>r&&r.result);assert(rows.length===10&&rows.every(r=>r.result==='PASS'),JSON.stringify(rows,null,1));assert.equal(rows.filter(r=>/SKIP/.test(r.actual)).length,t===N+'12:00:00'?0:2);assert(rows.some(r=>/added to the list/.test(r.step)&&r.actual==='2 added'),JSON.stringify(rows));assert(!/تجريبي|370/.test(JSON.stringify(rows)));}
assert.deepEqual(await fns(),F4,'nothing kept');
await db.close();console.log('PASS nursing after midnight: 01:30 arrived shown once with its service, not-arrived hidden, 04:01 no double, daytime identical, either order with the paid flag, exact rollback, live dry-run by day and by night');}
const body='\n{'+bodyFn.toString().replace(/^async function bodyFn\(\)\{/,'').replace(/\}$/,'')+'}})().catch(e=>{console.error(e);process.exit(1);});';
const runner=da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g,'nursing-night-run-');
const file=path.join(require('os').tmpdir(),'nursing-night-outer-'+process.pid+'.cjs');
fs.writeFileSync(file,setup.replace(/__dirname/g,JSON.stringify(__dirname))+'const body='+JSON.stringify(body)+';\n'+runner);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}

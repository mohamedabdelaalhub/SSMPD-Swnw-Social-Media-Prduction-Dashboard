// ci:fast
// 20261223290000: the server calls of the light reception screen. PGlite on the LIVE scope rule (tests/fixtures/reception-speed-round2-live-defs.sql), the real
// money and light-row functions, and a snapshot made of the real lines of 20261017041727 / 20261205210000. Random workspaces: each answer = the same rows
// of the snapshot; a doctor's list = the booking's rule on every service; rights; search; the live dry-run file; exact rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),R=f=>fs.readFileSync(f,'utf8'),M=n=>R('supabase/migrations/'+n+'.sql');
const N='20261223290000_reception_need_calls',MIG=M(N),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/reception-need-calls-live-rollback.sql'),MEASURE=R('docs/ops/2026-12-24-day-load-measure.sql');
{const g=R('tests/fixtures/doctor-contract-pair-gate.sql'),f=fs.readdirSync('supabase/migrations').find(x=>x.startsWith('20261223310000'));if(f){const m=R('supabase/migrations/'+f);for(const part of g.split(/\n(?=create function|alter )/).slice(1))assert(m.includes(part.trim()),'the #1743 fixture is word for word');}}
const body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];assert.equal(body(LIVE),body(MIG));assert.match(LIVE.trim(),/rollback;$/);assert.match(MEASURE,/begin transaction read only;/);
const old=R('tests/reception-speed-round2-sql.cjs'),cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
const {U,SETUP,scopeData}=new Function('R','LIVE','MIG','assert',old.slice(old.indexOf('const NORM ='),old.indexOf('assert.equal(LIVE.slice('))+old.slice(old.indexOf('const U = n'),old.indexOf('(async () => {'))+';return {U,SETUP,scopeData};')(R,'','',assert);
const PK=M('20261017041727_reception_services_packages'),MS=M('20261205210000_money_scope_reception'),LT=M('20261210970000_reception_snapshot_light'),AS=M('20261208130000_assistant_patient_lookup');
const PLINE=cut(PK,"'patients',(select coalesce(jsonb_agg(to_jsonb(x)-'patient_id'","where workspace_id=p_workspace)"),SLINE=LT.match(/sb text := '(.*)';/)[1].replaceAll("''","'");
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows,one=async(s,a)=>Object.values((await q(s,a))[0])[0];try{
 await db.exec(SETUP);await db.exec('set check_function_bodies=off;\n'+R('tests/fixtures/reception-speed-round2-live-defs.sql'));
 const W=Array.from({length:24},(_,i)=>U(20000+i));for(const w of W)await db.exec(scopeData(w));
 await db.exec('update clinic_reception.services s set active=false where active and exists(select 1 from clinic_reception.services x where x.workspace_id=s.workspace_id and x.code=s.code and x.active and x.version>s.version)');
 await db.exec(`do $$begin create role anon;exception when duplicate_object then null;end$$;do $$begin create role authenticated;exception when duplicate_object then null;end$$;
  alter table clinic_reception.services add column price numeric default 100,add column pricing_evidence jsonb default '{"price":5,"deep":{"a":1}}';alter table public.admins add column if not exists active boolean default true,add column if not exists user_id uuid default gen_random_uuid();
  create table clinic_reception.members(workspace_id uuid,admin_id uuid);create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table t_bal(k text,acc text,v numeric);
  create or replace function clinic_reception.balance(w uuid,a text,d text default null,v text default null) returns numeric language sql stable as $f$select coalesce((select t.v from t_bal t where t.k=$4 and t.acc=$2),0)$f$;
  create or replace function clinic_reception.access(p uuid,a text) returns uuid language plpgsql as $f$begin if current_setting('t.out',true)='1' then raise exception 'ليس لديك صلاحية هذه المساحة';end if;return '${U(1)}';end$f$;
  create or replace function public.has_role(p text) returns boolean language sql stable as $f$select coalesce(current_setting('t.role',true),'')=p$f$;create or replace function public.has_archive_access() returns boolean language sql stable as $f$select coalesce(current_setting('t.role',true),'')<>'nursing'$f$;create or replace function public.has_archive_review_access() returns boolean language sql stable as $f$select false$f$;
  create or replace function public.money_scope() returns text language sql stable as $f$select case when coalesce(current_setting('t.role',true),'') in ('customer_service','nursing') then 'none' else 'all' end$f$;
  create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql as $f$begin perform nextval('public.t_sync');end$f$;create sequence public.t_sync;
  ${cut(LT,'create function clinic_reception.snapshot_light_service','\n$$;')}${cut(AS,'create function clinic_reception.name_key','\n$$;')}
  ${cut(MS,'create function clinic_reception.money_key(','\n$$;')}${cut(MS,'create function clinic_reception.money_strip(','\n$$;')}${cut(MS,'create function clinic_reception.money_flag(','\n$$;')}
  create function clinic_reception.snapshot_before_money_scope(p_workspace uuid,p_from date,p_to date) returns jsonb language plpgsql as $f$declare v jsonb;begin perform clinic_reception.access(p_workspace,'view');
   v:=jsonb_build_object(${PLINE},${SLINE},'basic_service_ids',(select coalesce(jsonb_agg(s.id),'[]') from clinic_reception.services s where s.workspace_id=p_workspace and s.active and clinic_reception.is_basic_service(s.department,s.name)));
   return v||jsonb_build_object('patients',(select coalesce(jsonb_agg(x||jsonb_build_object('archive_patient_id',case when public.has_archive_access() or public.has_archive_review_access() then (select p.patient_id from clinic_reception.patients p where p.id=(x->>'id')::uuid) end)),'[]') from jsonb_array_elements(v->'patients') x));end$f$;
  ${cut(MS,'create function public.clinic_reception_snapshot(','\nend $$;')}
  insert into public.admins(id,role,name) select '${U(1)}','reception','x' where not exists(select 1 from public.admins where id='${U(1)}');`);
 const D=M('20261108230000_department_contracts'),PAIR=process.env.PAIR||'tests/fixtures/doctor-contract-pair-gate.sql';await db.exec(cut(D,'create function clinic_finance.doctor_contract_for_service','\n$$;'));
 let k=0;const names=['أحمد علي','احمد عادل','منى أحمد','سارة','فاطمة الزهراء','على حسن'];
 for(const w of W)for(let i=0;i<6;i++){k++;await db.exec(`insert into clinic_reception.patients(id,workspace_id,patient_id,file_no,name,phone) values('${U(50000+k)}','${w}','${U(60000+k)}','P-${k}','${names[i]}','0100000${String(1000+k)}');insert into t_bal values('${U(50000+k)}','1122',${i*50}),('${U(50000+k)}','2150',${-i*7})`);}
 const sigs=()=>q("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') order by 1"),d0=await sigs();
 // the live file expects one live workspace
 await db.exec(`update clinic_reception.workspaces set mode='x' where id<>'${W[0]}';insert into clinic_reception.members values('${W[0]}','${U(1)}')`);
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW||rows.some(r=>r.ok!==true))console.table(rows);assert(rows.length>=9&&rows.every(r=>r.ok===true));assert.deepEqual(await sigs(),d0,'nothing kept');
 await db.exec(`update clinic_reception.workspaces set mode='live'`);await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const need=(w,what,p)=>one('select public.clinic_reception_need($1,$2,$3)',[w,what,JSON.stringify(p||{})]),by=l=>Object.fromEntries(l.map(x=>[x.id,x]));
 let lists=0,rowsN=0,refused=0,insideN=0;
 const doctors=async(w,sv,all)=>{for(const p of await q('select id,active from clinic_reception.providers where workspace_id=$1',[w]))for(const day of ['2026-12-14','2026-12-25']){const r=await need(w,'services',{provider_id:p.id,day});
   const truth=(await q('select s.id from clinic_reception.services s where s.workspace_id=$1 and s.active and clinic_reception.provider_serves_code($2,s.department,s.code,$3::date) order by 1',[w,p.id,day])).map(x=>x.id);
   assert.deepEqual(r.services.map(x=>x.id).sort(),p.active?truth:[],'doctor list = the booking rule');if(sv)for(const x of r.services)assert.deepEqual(x,sv[x.id]);lists++;rowsN+=truth.length;if(all)refused+=all-truth.length;}};
 const known=()=>one('select clinic_reception.gate_known()');assert.equal(await known(),true,'the rule is the one the fast list was written from');
 for(const role of ['reception','customer_service','nursing']){await db.exec(`set t.role='${role}'`);for(const w of W){const s=await one(`select public.clinic_reception_snapshot($1,'2026-12-14','2026-12-14')`,[w]),sv=by(s.services),pt=by(s.patients);
  const deps=[...new Set(s.services.map(x=>x.department))];for(const d of deps){const r=await need(w,'services',{department:d});assert.deepEqual(by(r.services),by(s.services.filter(x=>x.department===d)));}
  assert.deepEqual(by((await need(w,'patients',{ids:Object.keys(pt)})).patients),pt,'patients '+role);
  if(role==='nursing'){assert(!('due' in s.patients[0])&&'has_due' in s.patients[0]);}
  if(role!=='reception')continue;
  await doctors(w,sv,s.services.length);
 }}
 // any change to the rule → the fast copy is not used, the list follows the changed rule; the contract rule of #1743, off then on, with one, two, wrong and department contracts
 await db.exec('begin');await db.exec(`create or replace function clinic_reception.er_nursing_serves(p_provider uuid,p_department text,p_code text) returns boolean language sql stable as $f$select p_code like '%1'$f$`);assert.equal(await known(),false);for(const w of W.slice(0,6))await doctors(w,null,0);await db.exec('rollback');assert.equal(await known(),true);
 const base=rowsN;await db.exec('begin');await db.exec(R(PAIR));assert.equal(await known(),true,'known with #1743 too');for(const w of W.slice(0,6))await doctors(w,null,0);
 await db.exec(`update clinic_reception.settings set doctor_contract_rule='refuse';insert into clinic_finance.doctor_contracts select distinct on(p.id,s.department) p.doctor_key,'قسم:'||btrim(s.department),'active',date '2026-01-01',case when random()<.5 then date '2026-12-20' else date '2026-12-31' end,case when random()<.8 then 'performed' else 'x' end,'service','none' from clinic_reception.providers p join clinic_reception.services s on s.workspace_id=p.workspace_id and s.active where p.doctor_key is not null and nullif(btrim(s.department),'') is not null and random()<.6`);
 const w0=rowsN;for(const w of W)await doctors(w,null,0);const strictN=rowsN-w0;assert(strictN>50,'some pass '+strictN);const loose=[];await db.exec(`update clinic_reception.settings set doctor_contract_rule='off'`);const w1=rowsN;for(const w of W)await doctors(w,null,0);assert(rowsN-w1>strictN+50,'the switch refuses some: '+(rowsN-w1)+' vs '+strictN);await db.exec('rollback');rowsN=base;
 await db.exec('reset t.role');assert(rowsN>300&&refused>300,rowsN+' '+refused);
 // search: Arabic letters folded, best first, 20 at most, only this workspace
 const w=W[1];for(let i=0;i<30;i++)await db.exec(`insert into clinic_reception.services(workspace_id,code,department,name,active,version,placeholder) values('${w}','Z${i}','جلدية','جلسة إزالة ${i}',true,1,false)`);await db.exec(`insert into clinic_reception.services(workspace_id,code,department,name,active,version,placeholder) values('${w}','IZ','جلدية','إزالة',true,1,false)`);
 let r=await need(w,'services',{q:'ازاله'});assert.deepEqual([r.total,r.services.length,r.more,r.services[0].code],[31,20,true,'IZ']);assert.equal((await need(w,'services',{q:'z7'})).services[0].code,'Z7');assert.equal((await need(w,'services',{q:'جلسه ازاله 12'})).services[0].code,'Z12');
 r=await need(w,'patients',{q:'أحمد'});assert.deepEqual(r.patients.map(x=>x.name).sort(),['أحمد علي','احمد عادل','منى أحمد'].sort());const f=r.patients[0];assert.deepEqual((await need(w,'patients',{q:f.file_no.toLowerCase()})).patients.map(x=>x.id),[f.id]);
 assert.deepEqual((await need(w,'patients',{phone:'+2'+f.phone})).patients.map(x=>x.id),[f.id],'a phone with the country code');assert.equal((await need(w,'patients',{phone:'01999999999'})).total,0);
 assert.equal((await need(W[2],'patients',{ids:[f.id]})).total,0,'another workspace');
 const dp=await need(w,'departments');assert.equal(dp.services,(await one(`select public.clinic_reception_snapshot($1,'2026-12-14','2026-12-14')`,[w])).services.length);assert(dp.departments.some(x=>x.name==='جلدية'&&x.services>=31));
 // a doctor with many services: the first ones only, the total said, and typing searches inside HIS services
 const big=await one(`select p.id from clinic_reception.providers p where p.workspace_id=$1 and p.active and p.department='جلدية' limit 1`,[w]);if(big){const l=await need(w,'services',{provider_id:big,limit:10}),all=await need(w,'services',{provider_id:big});assert.deepEqual([l.services.length,l.total,l.more,all.more],[10,all.total,true,false]);const h=await need(w,'services',{provider_id:big,q:'ازاله'});assert(h.total>0&&h.services.every(x=>all.services.some(y=>y.id===x.id)));}else assert.fail('no such doctor');
 // searching inside a department = its services + the basic ones + what one of its doctors does; the basic ids are named
 for(const x of W.slice(0,8)){const sn=await one(`select public.clinic_reception_snapshot($1,'2026-12-14','2026-12-14')`,[x]),deps=[...new Set((await q('select department d from clinic_reception.providers where workspace_id=$1 and active',[x])).map(r=>r.d).filter(Boolean))];
  for(const dep of deps)for(const word of ['خدمة','كشف']){const r=await need(x,'services',{q:word,in_department:dep,limit:100}),all=await need(x,'services',{q:word,limit:100});
   const want=[];for(const s of all.services)if(s.department===dep||sn.basic_service_ids.includes(s.id)||(await one('select count(*)::int from clinic_reception.providers where workspace_id=$1 and active and department=$2 and clinic_reception.provider_serves_code(id,$3,$4,clinic_reception.today())',[x,dep,s.department,s.code])))want.push(s.id);
   assert.deepEqual(r.services.map(s=>s.id).sort(),want.sort(),dep+' '+word);assert.deepEqual(r.basic.slice().sort(),r.services.map(s=>s.id).filter(i=>sn.basic_service_ids.includes(i)).sort());insideN+=want.length;}}
 assert(insideN>20,'inside '+insideN);await assert.rejects(()=>need(w,'services',{in_department:'جلدية',provider_id:big}),/اسم الخدمة/);
 // the service first, then its doctors
 for(const x of W.slice(0,8))for(const v of await q('select id,code,department from clinic_reception.services where workspace_id=$1 and active',[x]))assert.deepEqual((await need(x,'doctors',{service_id:v.id})).doctors,(await q('select id from clinic_reception.providers where workspace_id=$1 and active and clinic_reception.provider_serves_code(id,$2,$3,clinic_reception.today()) order by id',[x,v.department,v.code])).map(z=>z.id));
 assert.deepEqual((await need(W[2],'doctors',{service_id:(await need(w,'services',{q:'z7'})).services[0].id})).doctors,[],'another workspace');
 // refusals and rights
 for(const [a,b,re] of [['services',{},/اختار الطبيب/],['services',{q:'ا'},/حرفين/],['patients',{},/حرفين/],['patients',{q:'ا'},/حرفين/],['patients',{phone:'0100'},/حرفين/],['x',{},/غير معروف/]])await assert.rejects(()=>need(w,a,b),re);
 await db.exec(`set t.out='1'`);await assert.rejects(()=>need(w,'departments'),/صلاحية/);await db.exec(`set t.out='0'`);
 for(const role of ['anon','authenticated']){assert.equal(await one(`select has_function_privilege('${role}','public.clinic_reception_need(uuid,text,jsonb)','execute')`),role==='authenticated');assert.equal(await one(`select has_function_privilege('${role}','clinic_reception.need_out(text,jsonb)','execute')`),false);}
 await db.exec(RB);assert.deepEqual(await sigs(),d0,'exact rollback');
 console.log(`PASS reception need calls: services and patients = the snapshot rows for 3 roles × ${W.length} workspaces; ${lists} doctor lists = the booking rule (${rowsN} allowed, ${refused} not); search; rights; live dry-run file; exact rollback.`);
}catch(e){console.error(e.message,e.where||'',(e.stack||'').split('\n').filter(x=>x.includes('need-calls')).join(' '));process.exitCode=1;}finally{await db.close();}})();

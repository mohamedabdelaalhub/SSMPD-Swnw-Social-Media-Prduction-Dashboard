// ci:fast
// 20261223280000: a new version of a service keeps the settings of the version it replaces. PGlite on the REAL catalogue sync text (the base of
// tests/snapshot-read-no-wait-sql.cjs) and the real nursing rule; the live dry-run file and the read-only list run here too.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),{execFileSync}=require('child_process');
const R=f=>fs.readFileSync(f,'utf8'),M=n=>R('supabase/migrations/'+n+'.sql'),N='20261223280000_service_settings_follow_code';
const MIG=M(N),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/service-settings-follow-code-live-rollback.sql'),LIST=R('docs/ops/2026-12-23-follow-up-rules-on-old-versions.sql'),body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG),'live dry-run body == migration body');assert.match(LIVE.trim(),/rollback;$/);assert.match(LIST,/begin read only;/);
const cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
let S=execFileSync('node',['tests/snapshot-read-no-wait-sql.cjs'],{env:{...process.env,DUMP:'1'},encoding:'utf8',maxBuffer:1e8});
const once=(a,b)=>{assert.equal(S.split(a).length,2,a.slice(0,80));S=S.replace(a,()=>b);};
once('placeholder boolean default false);','placeholder boolean not null default false,is_home boolean not null default false,nursing boolean not null default false,supplies_included boolean not null default false,created_at timestamptz not null default clock_timestamp());');
const pick=k=>M('20261126040000_auto_book_consult_guard').match(new RegExp('\\b'+k+" constant text := '((?:[^']|'')*)';"))[1].replaceAll("''","'");once(pick('a'),pick('b'));
S=S.replace(/ insert into public\.pricing_services values[\s\S]*$/,'');
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=U(50),A=U(61),B=U(62),IT=U(91),EP=U(92),AD=U(3);
(async()=>{const db=new PGlite(),q=async s=>(await db.query(s)).rows;try{
 await db.exec(S);
 await db.exec(`${cut(M('20261202110000_nurse_performer'),'create function clinic_reception.service_nursing_default()','\nend $$;')}
  create trigger services_nursing_default before insert on clinic_reception.services for each row execute function clinic_reception.service_nursing_default();
  create table clinic_reception.follow_up_rules(service_id uuid primary key,workspace_id uuid not null,included_count int not null,valid_days int not null,active boolean not null default true,note text,updated_by uuid,updated_at timestamptz not null default now());
  create table clinic_reception.service_billing(workspace_id uuid not null,service_id uuid not null,item_id uuid not null,billable boolean not null,updated_by uuid not null,updated_at timestamptz not null default now(),primary key(service_id,item_id));
  create table clinic_reception.service_performers(id uuid primary key default gen_random_uuid(),service_id uuid not null,doctor_key text,specialty_id text,check((doctor_key is not null)<>(specialty_id is not null)));
  create table clinic_reception.service_specialties(service_id uuid not null,specialty_id text not null,primary key(service_id,specialty_id));
  create table clinic_reception.external_providers(id uuid primary key,workspace_id uuid);create table clinic_reception.provider_cost_list(provider_id uuid not null,service_id uuid not null,year int not null,cost numeric not null,primary key(provider_id,service_id,year));
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),service_id uuid,status text,entitlement_id uuid,snapshot jsonb default '{}');create table clinic_reception.visit_follow_ups(origin_order_id uuid);
  insert into public.admins values('${AD}');insert into clinic_reception.external_providers values('${EP}','${WS}');insert into clinic_reception.items(id,workspace_id,code,name) values('${IT}','${WS}','I','شاش');
  insert into public.pricing_services values('${A}','كشف',true,true,'KSHF','باطنة',15,300,'[]'),('${B}','غيار',true,true,'GHYR','طوارئ',15,100,'[]');`);
 const sync=()=>db.exec(`select clinic_reception.sync_catalog('${WS}')`),cur=async p=>(await q(`select * from clinic_reception.services where active and pricing_service_id='${p}'`))[0];
 const all=async id=>[(await q(`select included_count,valid_days,active,note from clinic_reception.follow_up_rules where service_id='${id}'`)),(await q(`select item_id,billable from clinic_reception.service_billing where service_id='${id}'`)),
  (await q(`select doctor_key,specialty_id from clinic_reception.service_performers where service_id='${id}' order by 1,2`)),(await q(`select specialty_id from clinic_reception.service_specialties where service_id='${id}'`)),(await q(`select provider_id,year,cost::float c from clinic_reception.provider_cost_list where service_id='${id}'`))];
 const price=(p,n)=>db.exec(`update public.pricing_services set base_price=${n} where id='${p}'`),set=async id=>db.exec(`insert into clinic_reception.follow_up_rules values('${id}','${WS}',3,30,true,'ملاحظة','${AD}');insert into clinic_reception.service_billing values('${WS}','${id}','${IT}',true,'${AD}');
  insert into clinic_reception.service_performers(service_id,doctor_key,specialty_id) values('${id}','d1',null),('${id}',null,'s1');insert into clinic_reception.service_specialties values('${id}','s1');insert into clinic_reception.provider_cost_list values('${EP}','${id}',2026,55)`);
 await sync();let a=await cur(A);await set(a.id);
 // BEFORE: the bug
 await price(A,310);await sync();let b=await cur(A);assert.notEqual(b.id,a.id);assert.deepEqual(await all(b.id),[[],[],[],[],[]],'the bug: a price change loses them');
 // the read-only list names it, with the treatments done since
 await db.exec(`insert into clinic_reception.orders(service_id,status) values('${b.id}','completed'),('${b.id}','cancelled')`);
 const list=async()=>(await db.exec(LIST)).filter(r=>r.fields&&r.fields.some(f=>f.name==='state')).pop().rows;let l=await list();assert.equal(l.length,1);assert.match(l[0].state,/^LOST/);assert.deepEqual([l[0].code,l[0].old_version,l[0].current_version,l[0].free_visits,l[0].days,l[0].done_since_without_follow_up],['KSHF',1,2,3,30,1]);
 await set(b.id);assert.match((await list())[0].state,/^fine: same/);
 const sigs=()=>q("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='clinic_reception' union all select tgname,tgrelid::regclass::text from pg_trigger where not tgisinternal order by 1,2"),d0=await sigs(),cnt=async()=>(await q('select (select count(*) from clinic_reception.services)::int s,(select count(*) from clinic_reception.service_performers)::int p'))[0],c0=await cnt();
 const res=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW||res.some(r=>r.ok!==true))console.table(res);assert.equal(res.length,5);assert(res.every(r=>r.ok===true));assert.deepEqual(await sigs(),d0);assert.deepEqual(await cnt(),c0,'nothing kept');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // AFTER: two price changes in a row, and a new code for the same priced service
 await db.exec(`update clinic_reception.services set supplies_included=true,nursing=true where id='${b.id}'`);const want=await all(b.id);assert(want.every(x=>x.length));
 for(const n of [320,330]){await price(A,n);await sync();const c=await cur(A);assert.equal(+c.price,n);assert.deepEqual(await all(c.id),want);assert.deepEqual([c.supplies_included,c.nursing],[true,true]);b=c;}
 await db.exec(`update public.pricing_services set booking_code='KSHF2' where id='${A}'`);await sync();b=await cur(A);assert.equal(b.code,'KSHF2');assert.deepEqual(await all(b.id),want);
 assert.deepEqual(await all(a.id),want,'the old version keeps its own');
 // switched off on purpose stays off; removed stays removed (it never reaches back to an older version)
 await db.exec(`update clinic_reception.services set supplies_included=false,nursing=false where id='${b.id}';delete from clinic_reception.follow_up_rules where service_id='${b.id}';delete from clinic_reception.service_performers where service_id='${b.id}'`);
 await price(A,340);await sync();b=await cur(A);assert.deepEqual([b.supplies_included,b.nursing],[false,false]);const x=await all(b.id);assert.equal(x[0].length,0);assert.equal(x[2].length,0);assert.equal(x[1].length,1);
 // nursing: switched off by hand on an emergency dressing stays off after a price change; a renamed service follows the name rule again
 let g=await cur(B);assert.equal(g.nursing,true);await db.exec(`update clinic_reception.services set nursing=false where id='${g.id}'`);await price(B,110);await sync();g=await cur(B);assert.equal(g.nursing,false);
 await db.exec(`update public.pricing_services set name='غيار كبير' where id='${B}'`);await sync();assert.equal((await cur(B)).nursing,true);
 // a new service starts clean; no second run writes anything
 await db.exec(`insert into public.pricing_services values('${U(63)}','جديدة',true,true,'NEW','باطنة',15,50,'[]')`);await sync();assert.deepEqual(await all((await cur(U(63))).id),[[],[],[],[],[]]);
 const n1=await cnt();await sync();assert.deepEqual(await cnt(),n1);
 await db.exec(RB);assert.deepEqual(await sigs(),d0,'exact rollback');
 console.log('PASS service settings follow the code: 5 tables + 2 switches kept over price changes and a new code; a removed or switched-off setting stays so; read-only list; live dry-run file; exact rollback.');
}catch(e){console.error(e.message,e.where||'',(e.stack||'').split('\n').filter(x=>x.includes('follow-code')).join(' '));process.exitCode=1;}finally{await db.close();}})();

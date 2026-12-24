// ci:fast
// docs/ops/2026-12-23-follow-up-restore.sql + its undo, on PGlite with the REAL follow-up tables and triggers (20261128160000): the rows it opens are
// the ones the trigger would have opened on the day; what must not be touched is not; the guards refuse; the undo is exact; the live test file runs.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),R=f=>fs.readFileSync(f,'utf8');
const RUN=R('docs/ops/2026-12-23-follow-up-restore.sql'),UN=R('docs/ops/2026-12-23-follow-up-restore-undo.sql'),LIVE=R('tests/follow-up-restore-live-rollback.sql'),part=(s,k)=>s.split('-- >>> '+k+' >>>\n')[1].split('\n-- <<< '+k+' <<<')[0];
assert.equal(part(LIVE,'body'),part(RUN,'body'));assert.equal(part(LIVE,'undo'),part(UN,'undo'));for(const s of [RUN,UN,LIVE])assert.match(s.trim().replace(/;\s+-- DRY.*$/,';'),/rollback;$/);
const commit=s=>{const t=s.replace(/rollback;[^\n]*\s*$/,'commit;\n');assert.notEqual(t,s);return t;};
const F=R('supabase/migrations/20261128160000_follow_up_visits.sql'),K=R('supabase/migrations/20261124210000_auto_book_consult_only.sql'),cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=U(1),AD=U(2),DR=U(3),DR2=U(4),P=i=>U(100+i),SV=i=>U(1000+i),NEW=i=>U(2000+i);
(async()=>{const db=new PGlite(),q=async s=>(await db.query(s)).rows,out=async s=>(await db.exec(s)).filter(r=>r.fields&&r.fields.length>2).pop().rows,no=async(s,re)=>{await assert.rejects(()=>db.exec(s),re);await db.exec('rollback');};try{
 await db.exec(`do $$begin create role anon;create role authenticated;end$$;create schema clinic_reception;set check_function_bodies=off;create table public.admins(id uuid primary key);
  create table clinic_reception.workspaces(id uuid primary key,mode text);create table clinic_reception.providers(id uuid primary key);create table clinic_reception.patients(id uuid primary key);create table clinic_reception.settings(id boolean,follow_up_fee numeric);
  create table clinic_reception.services(id uuid primary key,workspace_id uuid,code text,name text,version int,active boolean,pricing_service_id uuid,created_at timestamptz);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),follow_up_id uuid,follow_up_coverage text,follow_of_visit_id uuid,service_id uuid,status text);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,appointment_id uuid,visit_no bigint generated always as identity);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,quantity numeric default 1,price numeric,discount numeric default 0,snapshot jsonb default '{}',status text default 'ordered',entitlement_id uuid,completed_at timestamptz);
  create function clinic_reception.today() returns date language sql stable as $$select coalesce(nullif(current_setting('t.today',true),'')::date,date '2026-12-23')$$;
  ${cut(K,'create function clinic_reception.consult_kind','\n$$;')}
  ${cut(F,'create table clinic_reception.follow_up_rules(','now());')}${cut(F,'create table clinic_reception.visit_follow_ups(','now());')}${cut(F,'create table clinic_reception.follow_up_uses(','now());')}create table clinic_reception.follow_up_extensions(id uuid primary key default gen_random_uuid(),follow_up_id uuid not null);
  ${cut(F,'create function clinic_reception.follow_up_valid_until','$$;')}${cut(F,'create function clinic_reception.follow_up_left','\n$$;')}
  ${cut(F,'create function clinic_reception.follow_up_order_after()','\nend $$;')}create trigger trg_follow_up_order_upd after update of status on clinic_reception.orders for each row execute function clinic_reception.follow_up_order_after();
  insert into public.admins values('${AD}');insert into clinic_reception.workspaces values('${WS}','live');insert into clinic_reception.providers values('${DR}'),('${DR2}');insert into clinic_reception.patients select ('00000000-0000-4000-8000-'||lpad((100+g)::text,12,'0'))::uuid from generate_series(0,40) g;`);
 for(let i=0;i<27;i++)await db.exec(`insert into clinic_reception.services values('${SV(i)}','${WS}','C${i}','كشف ${i}',1,false,'${U(5000+i)}','2026-12-01'),('${NEW(i)}','${WS}','C${i}','كشف ${i}',2,true,'${U(5000+i)}','2026-12-18');insert into clinic_reception.follow_up_rules values('${SV(i)}','${WS}',1,14,true,'اجتماع','${AD}','2026-12-14')`);
 await db.exec(`insert into clinic_reception.services values('${U(9001)}','${WS}','X','أشعة',1,true,null,'2026-12-01'),('${U(9002)}','${WS}','FU','متابعة',1,true,null,'2026-12-01')`);
 let n=0;const order=async(pat,svc,day,o={})=>{const id=U(7000+ ++n),v=U(8000+n);await db.exec(`insert into clinic_reception.visits(id,workspace_id,patient_id) values('${v}','${WS}','${P(pat)}');insert into clinic_reception.orders(id,workspace_id,visit_id,service_id,provider_id,price,discount,snapshot,entitlement_id) values('${id}','${WS}','${v}','${svc}','${o.dr||DR}',${o.price??300},${o.disc||0},'${o.snap||'{}'}',${o.ent?`'${U(1)}'`:'null'});
   set t.today='${day}';update clinic_reception.orders set status='${o.status||'completed'}',completed_at='${day} 20:00+02' where id='${id}';reset t.today`);return id;};
 // 12 lost consults; and what must stay out: before the price change (opened by the trigger), a package visit, a cancelled one, another service
 const lost=[];for(let i=0;i<12;i++)lost.push(await order(i,NEW(i%3),'2026-12-'+(18+i%5)));const old=await order(20,SV(0),'2026-12-15');
 await order(21,NEW(0),'2026-12-20',{ent:true});await order(22,NEW(0),'2026-12-20',{status:'cancelled'});await order(23,U(9001),'2026-12-20');
 assert.equal((await q('select count(*)::int n from clinic_reception.visit_follow_ups'))[0].n,1);
 // came back: patient 0 (18 Dec) a second consult with the same doctor on the 22nd at 10% off (it is also a lost consult: 13); patient 1 paid the 100 fee; patient 2 saw another doctor; patient 3 an x-ray
 lost.push(await order(0,NEW(0),'2026-12-22',{disc:10}));await order(1,U(9002),'2026-12-22',{price:100,snap:'{"follow_up":{"coverage":"fee"}}'});await order(2,U(9002),'2026-12-22',{dr:DR2,snap:'{"follow_up":{}}'});await order(3,U(9001),'2026-12-22');
 const state=async()=>JSON.stringify([await q('select * from clinic_reception.follow_up_rules order by service_id'),await q('select * from clinic_reception.visit_follow_ups order by id')]),s0=await state();
 const rows=await out(LIVE);if(process.env.SHOW||rows.some(r=>r.ok!==true))console.table(rows);assert(rows.length>=7&&rows.every(r=>r.ok===true));assert.equal(await state(),s0);
 await no(RUN,/#1736/);await db.exec(`create function clinic_reception.service_settings_carry_rows() returns void language sql as 'select'`);
 const rep=await out(RUN);assert.equal(await state(),s0,'as shipped it keeps nothing');const g=w=>rep.find(r=>r.what===w);
 assert.equal(g('rules restored').n,'27');assert.equal(g('follow-ups opened, total').n,'13');assert.match(g('came back and charged: second consult').detail,/consults: 1 · amount: 270\.00/);assert.match(g('came back and charged: follow-up fee').detail,/consults: 1 · amount: 100\.00/);
 // guards
 await db.exec(`insert into clinic_reception.follow_up_rules values('${NEW(5)}','${WS}',2,30,true,null,'${AD}',now())`);await no(RUN,/عندها قاعدة متابعة على السعر الحالي/);await db.exec(`delete from clinic_reception.follow_up_rules where service_id='${NEW(5)}'`);
 await db.exec(`update clinic_reception.follow_up_rules set valid_days=30 where service_id='${SV(5)}'`);await no(RUN,/شروطها مش/);await db.exec(`update clinic_reception.follow_up_rules set valid_days=14 where service_id='${SV(5)}'`);await db.exec(`update clinic_reception.services set active=false where id='${NEW(9)}'`);await no(RUN,/مش 27/);await db.exec(`update clinic_reception.services set active=true where id='${NEW(9)}'`);
 // the real run: the same rows the trigger would have opened on the day
 await db.exec(commit(RUN));const got=await q(`select origin_order_id o,origin_visit_id v,patient_id p,provider_id d,service_id s,included i,expires_on::text e from clinic_reception.visit_follow_ups where origin_order_id<>'${old}' order by 1`);assert.deepEqual(got.map(r=>r.o),[...lost].sort());
 await db.exec(`begin;delete from clinic_reception.visit_follow_ups where origin_order_id<>'${old}'`);for(const id of lost)await db.exec(`select set_config('t.today',(completed_at at time zone 'Africa/Cairo')::date::text,true) from clinic_reception.orders where id='${id}';update clinic_reception.orders set status='ordered' where id='${id}';update clinic_reception.orders set status='completed' where id='${id}'`);
 assert.deepEqual(await q(`select origin_order_id o,origin_visit_id v,patient_id p,provider_id d,service_id s,included i,expires_on::text e from clinic_reception.visit_follow_ups where origin_order_id<>'${old}' order by 1`),got,'= the trigger');await db.exec('rollback');
 await no(RUN,/اتشغّل قبل كده/);
 // the undo refuses after a booking, else it is exact
 const f=(await q(`select id from clinic_reception.visit_follow_ups where origin_order_id='${lost[4]}'`))[0].id;await db.exec(`insert into clinic_reception.appointments(id,follow_up_id) values('${U(6000)}','${f}')`);await no(commit(UN),/اتحجزت/);await db.exec(`delete from clinic_reception.appointments`);
 await db.exec(`update clinic_reception.follow_up_rules set valid_days=20 where service_id='${NEW(1)}'`);await no(commit(UN),/اتغيّر/);await db.exec(`update clinic_reception.follow_up_rules set valid_days=14 where service_id='${NEW(1)}'`);
 await db.exec(commit(UN));assert.equal(await state(),s0,'exact undo');await no(UN,/مش متشغّل/);
 console.log('PASS follow-up restore: 27 rules, 13 follow-ups = the rows of the trigger; who came back and was charged; 5 guards; exact undo; the live test file.');
}catch(e){console.error(e.message,e.where||'',(e.stack||'').split('\n').filter(x=>x.includes('restore')).join(' '));process.exitCode=1;}finally{await db.close();}})();

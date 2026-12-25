// ci:fast
// 20261204130000 «دمج لينا»: keep EMP-000010 renamed «أ. لينا الحسيني», move the EMP-000057 schedule / Masa link / missing scopes,
// set the duplicate inactive; refused when the duplicate has bookings; applying twice refused; rollback restores everything.
// Then scripts/sql/doctor-contracts-owner-2026-12-04.sql files the right requests (C1 revise 20%→60%, C2 new 60% contracts for
// the duplicate's scopes, C3 end the duplicate's contracts, A/B كشف 50%, D end the test doctor) — RPCs stubbed, ROLLBACK default.
process.env.FIXED_DAY_NOW=process.env.FIXED_DAY_NOW||'2026-12-05T10:00:00Z';require('./helpers/fixed-day.cjs'); // the one-time script ran in December 2026; it ends a contract valid to 2026-12-31
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const A='fa459246-8db4-4495-b0f8-e2333d293ddf',D='1e95fa4c-314f-4eab-b4e7-b0cbe882db6c',WS='dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3';
(async()=>{const db=new PGlite(),one=async(s,p)=>(await db.query(s,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;create schema clinic_people;
  create table clinic_reception.providers(id uuid primary key,workspace_id uuid,doctor_key text,name text,active boolean);
  insert into clinic_reception.providers values('${A}','${WS}','EMP-000010','أ/ لينا الحسيني',true),('${D}','${WS}','EMP-000057','د.لينا الحسيني',true);
  create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text,full_name text,status text);
  insert into clinic_people.people(code,full_name,status) values('EMP-000010','أ/ لينا الحسيني','on_leave'),('EMP-000057','د.لينا الحسيني','ended');
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,doctor_name text,service_scope text,valid_from date,valid_to date,rate numeric,basis text default 'performed',base_scope text default 'service',deduction text default 'none',status text,fee_kind text default 'percent',own_patient_rate numeric,supersedes uuid,end_request_last_day date,payload jsonb default '{}');
  insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status) values
   ('EMP-000010','أ/ لينا الحسيني','0001358','2026-11-15','2027-12-31',20,'active'),('EMP-000010','أ/ لينا الحسيني','0001383','2026-11-15','2027-12-31',20,'active'),
   ('EMP-000057','د.لينا الحسيني','0001383','2026-11-09','2027-12-31',60,'active'),('EMP-000057','د.لينا الحسيني','0001393','2026-11-09','2027-12-31',60,'active'),
   ('EMP-000057','د.لينا الحسيني','قسم:النفسية والتخاطب','2026-11-09','2027-12-31',60,'active'),
   ('EMP-000036','د. داليا سعيد','قسم:الاسنان','2026-11-09','2027-12-31',30,'active'),('EMP-000059','اختبار – طبيب تجربة','0001372','2026-11-01','2026-12-31',10,'active');
  create table clinic_reception.availability(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,starts_at timestamptz,ends_at timestamptz,unique(provider_id,starts_at));
  insert into clinic_reception.availability(workspace_id,provider_id,starts_at,ends_at) values('${WS}','${D}','2026-12-09 17:00Z','2026-12-09 20:00Z'),('${WS}','${D}','2026-12-16 17:00Z','2026-12-16 20:00Z');
  create table clinic_reception.weekly_slots(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,dow int,starts time,ends time,unique(provider_id,dow,starts));
  insert into clinic_reception.weekly_slots(workspace_id,provider_id,dow,starts,ends) values('${WS}','${D}',3,'19:00','22:00');
  create table clinic_reception.masa_doctor_links(masa_doctor_id int primary key,workspace_id uuid,provider_id uuid,masa_name text not null);
  insert into clinic_reception.masa_doctor_links values(1075,'${WS}','${D}','ا/ لينا الحسيني');
  create table clinic_reception.provider_service_scopes(provider_id uuid,service_code text,primary key(provider_id,service_code));
  insert into clinic_reception.provider_service_scopes values('${A}','0001358'),('${A}','0001383'),('${D}','0001383'),('${D}','0001393'),('${D}','قسم:النفسية والتخاطب');
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),provider_id uuid,status text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),provider_id uuid);
  create table clinic_finance.desk_payouts(id uuid primary key default gen_random_uuid(),provider_id uuid);`);
 const M=fs.readFileSync('supabase/migrations/20261204130000_merge_lina_records.sql','utf8'),R=fs.readFileSync('supabase/rollbacks/20261204130000_merge_lina_records.rollback.sql','utf8');
 // refused while the duplicate carries a booking
 await db.query("insert into clinic_reception.appointments(provider_id,status) values($1,'booked')",[D]);
 await assert.rejects(()=>db.exec(M),/عليها حجوزات/);await db.exec('rollback');
 await db.query("update clinic_reception.appointments set status='cancelled'");
 await db.exec(M);
 const prov=async id=>await one('select name,active from clinic_reception.providers where id=$1',[id]);
 assert.deepEqual(await prov(A),{name:'أ. لينا الحسيني',active:true});assert.equal((await prov(D)).active,false,'duplicate inactive, kept');
 assert.equal((await one("select full_name from clinic_people.people where code='EMP-000010'")).full_name,'أ. لينا الحسيني');
 assert.equal((await one("select count(*)::int n from clinic_finance.doctor_contracts where doctor_key='EMP-000010' and doctor_name='أ. لينا الحسيني'")).n,2);
 assert.equal((await one('select count(*)::int n from clinic_reception.availability where provider_id=$1',[A])).n,2);
 assert.equal((await one('select provider_id from clinic_reception.weekly_slots')).provider_id,A);
 assert.equal((await one('select provider_id from clinic_reception.masa_doctor_links')).provider_id,A);
 assert.deepEqual((await db.query('select service_code from clinic_reception.provider_service_scopes where provider_id=$1 order by 1',[A])).rows.map(r=>r.service_code),['0001358','0001383','0001393','قسم:النفسية والتخاطب']);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // the contracts script after the merge
 await db.exec(`create table clinic_finance.log(a text,p jsonb);
  create function public.clinic_finance_doctor_command(a text,p jsonb,t uuid) returns uuid language plpgsql security definer as $$begin insert into clinic_finance.log values(a,p);return gen_random_uuid();end$$;
  create function public.clinic_finance_doctor_contract_end(a text,p jsonb,t uuid) returns uuid language plpgsql security definer as $$begin insert into clinic_finance.log values('end',p);return gen_random_uuid();end$$;
  grant usage on schema clinic_finance, clinic_people to authenticated;grant select on all tables in schema clinic_finance, clinic_people to authenticated;grant execute on all functions in schema public to authenticated;`);
 const S=fs.readFileSync('scripts/sql/doctor-contracts-owner-2026-12-04.sql','utf8');
 assert.match(S,/^rollback;/m,'dry-run by default');
 const out=await db.exec(S.replace('maker_user uuid := null','maker_user uuid := gen_random_uuid()').replace(/^rollback;.*$/m,''));
 const rows=out.filter(r=>r.rows.length&&r.rows[0].part).pop().rows,by=p=>rows.filter(r=>r.part===p);
 assert.deepEqual(by('A/B').map(r=>[r.scope,r.terms.slice(0,3)]),[['0001394','50%']]);
 assert.deepEqual(by('C1').map(r=>r.scope).sort(),['0001358','0001383'],'her 20% contracts → 60%');
 assert.deepEqual(by('C2').map(r=>r.scope).sort(),['0001393','قسم:النفسية والتخاطب'],'only scopes she did not have');
 assert.equal(by('C3').length,3,'every duplicate contract ends');assert.equal(by('D').length,1);
 assert.ok(rows.every(r=>/^طلب اتسجّل/.test(r.result)),JSON.stringify(rows));
 const log=(await db.query('select a,p from clinic_finance.log')).rows;
 const c2=log.filter(l=>l.a==='contract'&&l.p.doctor_key==='EMP-000010');
 assert.ok(c2.every(l=>l.p.rate===60&&l.p.from==='2026-11-15'&&l.p.doctor_name==='أ. لينا الحسيني'));
 assert.ok(log.filter(l=>l.a==='contract_revise').every(l=>l.p.rate===60));
 // re-run on top of what the first version already filed on live (02:57Z): nothing filed twice, the duplicate's pending
 // revision is listed for the reviewer to reject
 await db.exec(`delete from clinic_finance.log;drop table occ;
  insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status,supersedes)
   select doctor_key,doctor_name,service_scope,'2026-12-05',valid_to,60,'pending',id from clinic_finance.doctor_contracts where doctor_key in ('EMP-000010','EMP-000057') and status='active' and rate<>60 and service_scope='0001358';
  insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status,supersedes)
   select doctor_key,doctor_name,'SVC-0001396','2026-12-05','2027-12-31',60,'pending',null from clinic_finance.doctor_contracts where doctor_key='EMP-000057' limit 1;
  insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status) values('EMP-000036','د. داليا سعيد','0001394','2026-11-09','2027-12-31',50,'pending');
  update clinic_finance.doctor_contracts set end_request_last_day=current_date where doctor_key='EMP-000059';`);
 const out2=await db.exec(S.replace('maker_user uuid := null','maker_user uuid := gen_random_uuid()').replace(/^rollback;.*$/m,''));
 const rows2=out2.filter(r=>r.rows.length&&r.rows[0].part).pop().rows,by2=p=>rows2.filter(r=>r.part===p);
 assert.match(by2('A/B')[0].result,/^skip: عقد الكشف ده متسجّل قبل كده/);
 assert.match(by2('C1').find(r=>r.scope==='0001358').result,/^skip: فيه تعديل مستني/);
 assert.match(by2('D')[0].result,/^skip: فيه طلب إنهاء مستني/);
 assert.equal(by2('X').length,1);assert.match(by2('X')[0].result,/لازم المراجِع يرفضه/);
 const log2=(await db.query('select a,p from clinic_finance.log')).rows;
 assert.ok(!log2.some(l=>l.p.scope==='0001394'||l.p.supersedes&&rows2.length<0),'no duplicate kashf contract');
 assert.ok(!log2.some(l=>l.a==='end'&&l.p.reason&&/طبيب تجربة/.test(l.p.reason)),'test doctor not ended twice');
 // rollback of the merge
 await db.exec(R);
 assert.deepEqual(await prov(A),{name:'أ/ لينا الحسيني',active:true});assert.deepEqual(await prov(D),{name:'د.لينا الحسيني',active:true});
 assert.equal((await one("select full_name from clinic_people.people where code='EMP-000010'")).full_name,'أ/ لينا الحسيني');
 assert.equal((await one('select count(*)::int n from clinic_reception.availability where provider_id=$1',[D])).n,2);
 assert.equal((await one('select provider_id from clinic_reception.masa_doctor_links')).provider_id,D);
 assert.equal((await one('select count(*)::int n from clinic_reception.provider_service_scopes where provider_id=$1',[A])).n,2);
 assert.equal((await one("select to_regclass('clinic_reception.merge_lina_20261204') r")).r,null);
 await db.exec(M);assert.equal((await prov(D)).active,false,'re-apply works');
 console.log('merge lina sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});

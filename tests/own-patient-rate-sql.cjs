// ci:fast
// 20261202230000 «مريض الدكتور نفسه»: own_patient_rate comes from the contract REQUEST payload (pending → review as usual); the booking
// needs «الدكتور صاحب المريض»; the doctor fee uses own_patient_rate only when the source is own_patient AND the performer is the owner AND the executed service is a كشف (K);
// center case keeps the normal rate (د. مريم القس example: 60% / 70%); rollback restores the previous fee line and command.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const WS='11111111-1111-1111-1111-111111111111',ME='00000000-0000-0000-0000-0000000000a1';
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;create schema clinic_finance;
  create table clinic_reception.auto_time_saved_defs(name text primary key,def text not null);
  insert into clinic_reception.auto_time_saved_defs values('command_source_before_doctor_referral','-- 20261202220000');
  create table clinic_reception.workspaces(id uuid primary key);insert into clinic_reception.workspaces values('${WS}');
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,rate numeric(8,4) not null,fee_kind text not null default 'percent',payload jsonb not null default '{}');
  create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(),rate numeric(8,4),deduct_material_cost boolean default false,finance_contract_id uuid);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text default 'booked',source text not null default 'unknown',provider_id uuid);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),visit_id uuid,provider_id uuid,service_id uuid,price numeric,agreement_id uuid,doctor_fee numeric);
  create function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql as $$select 0::numeric$$;
  create function clinic_reception.referral_cut(p_order uuid) returns numeric language sql as $$select 0::numeric$$;
  -- a stand-in for the execute path: the fee line exactly as 20261126200000 left it
  create function clinic_reception.service_operation(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$
  declare o clinic_reception.orders%rowtype;agreement clinic_reception.doctor_agreements%rowtype;net numeric;included_cost numeric:=0;fee numeric;begin
   select * into o from clinic_reception.orders where id=(p_payload->>'id')::uuid;select * into agreement from clinic_reception.doctor_agreements where id=o.agreement_id;net:=o.price;
   fee:=round(greatest(0,net-clinic_reception.platform_cut(o.id,net)-clinic_reception.referral_cut(o.id)-case when agreement.deduct_material_cost then included_cost else 0 end)*agreement.rate/100,2);
   update clinic_reception.orders set doctor_fee=fee where id=o.id;return jsonb_build_object('fee',fee);end$f$;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$
  declare v uuid;begin if p_action in ('book','walk_in') then insert into clinic_reception.appointments(workspace_id,source,provider_id) values(p_workspace,coalesce(p_payload->>'source','unknown'),(p_payload->>'provider_id')::uuid) returning id into v;return jsonb_build_object('id',v);end if;
   if p_action='reschedule' then update clinic_reception.appointments set source=coalesce(p_payload->>'source',source) where id=(p_payload->>'id')::uuid;return jsonb_build_object('id',p_payload->>'id');end if;
   return jsonb_build_object('ok',p_action);end$f$;
  grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
 const cut=(f,a,b)=>{const t=fs.readFileSync('supabase/migrations/'+f,'utf8'),i=t.indexOf(a);return t.slice(i,t.indexOf(b,i)+b.length);};
 await db.exec(cut('20261124210000_auto_book_consult_only.sql','create function clinic_reception.consult_kind(p_text text)','$$;'));
 const svc=async n=>(await one('insert into clinic_reception.services(name) values($1) returning id',[n])).id;
 const KASHF=await svc('كشف استشاري'),SESSION=await svc('جلسة علاج نفسي'),ESTE=await svc('استشارة'),FOLLOW=await svc('متابعة');
 const M=fs.readFileSync('supabase/migrations/20261202230000_own_patient_rate.sql','utf8');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // 1) contract terms from the request payload
 const con=async(payload,kind='percent',rate=60)=>(await one('insert into clinic_finance.doctor_contracts(doctor_key,rate,fee_kind,payload) values($1,$2,$3,$4) returning *',['DR-1',rate,kind,JSON.stringify(payload)]));
 const cM=await con({rate:60,own_patient_rate:'70'});assert.equal(+cM.own_patient_rate,70);
 const cN=await con({rate:60});assert.equal(cN.own_patient_rate,null,'empty = normal rate');
 const cF=await con({own_patient_rate:'70'},'fixed',0);assert.equal(cF.own_patient_rate,null,'fixed contracts never carry it');
 await assert.rejects(()=>con({own_patient_rate:'150'}),/من 0 لـ 100/);
 // 2) the booking
 const P1=(await one("insert into clinic_reception.providers(workspace_id,name) values($1,'د. مريم') returning id",[WS])).id,P2=(await one("insert into clinic_reception.providers(workspace_id,name) values($1,'د. تاني') returning id",[WS])).id;
 const cmd=(a,p)=>one('select public.clinic_reception_command($1,$2,$3::jsonb,gen_random_uuid()) r',[WS,a,JSON.stringify(p)]).then(x=>x.r);
 const owner=async id=>(await one('select patient_owner_provider_id o from clinic_reception.appointments where id=$1',[id])).o;
 await assert.rejects(()=>cmd('book',{source:'own_patient',provider_id:P1}),/اختار الدكتور صاحب المريض/);
 await assert.rejects(()=>cmd('book',{source:'own_patient',provider_id:P1,patient_owner_provider_id:'x'}),/من القايمة/);
 await assert.rejects(()=>cmd('book',{source:'own_patient',provider_id:P1,patient_owner_provider_id:'99999999-9999-9999-9999-999999999999'}),/من القايمة/);
 const aOwn=(await cmd('book',{source:'own_patient',provider_id:P1,patient_owner_provider_id:P1})).id;assert.equal(await owner(aOwn),P1);
 const aCtr=(await cmd('book',{source:'phone',provider_id:P1,patient_owner_provider_id:P1})).id;assert.equal(await owner(aCtr),null,'owner only for own_patient');
 const aOther=(await cmd('book',{source:'own_patient',provider_id:P1,patient_owner_provider_id:P2})).id;
 const aSw=(await cmd('book',{source:'own_patient',provider_id:P1,patient_owner_provider_id:P1})).id;await cmd('reschedule',{id:aSw,source:'phone'});assert.equal(await owner(aSw),null,'another source clears it');
 assert.deepEqual(await cmd('cancel',{id:aSw}),{ok:'cancel'},'other actions pass through');
 // 3) the fee: center 60% vs own patient 70% (net 1000)
 const agM=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id) values(60,$1) returning id',[cM.id])).id,agN=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id) values(60,$1) returning id',[cN.id])).id;
 const fee=async(ap,ag,prov=P1,sv=KASHF)=>{const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[ap])).id;
   const o=(await one('insert into clinic_reception.orders(visit_id,provider_id,service_id,price,agreement_id) values($1,$2,$4,1000,$3) returning id',[v,prov,ag,sv])).id;
   await q("select clinic_reception.service_operation($1,'execute',$2::jsonb,gen_random_uuid())",[WS,JSON.stringify({id:o})]);return +(await one('select doctor_fee f from clinic_reception.orders where id=$1',[o])).f;};
 assert.equal(await fee(aCtr,agM),600,'center case 60%');
 assert.equal(await fee(aOwn,agM),700,'own patient 70%');
 assert.equal(await fee(aOther,agM),600,'owner is another doctor → normal rate');
 assert.equal(await fee(aOwn,agN),600,'contract without own rate → normal rate');
 // «زيادة مريض الدكتور نفسه على الكشف فقط»
 assert.equal(await fee(aOwn,agM,P1,SESSION),600,'own patient session → normal rate');
 assert.equal(await fee(aOwn,agM,P1,ESTE),600,'own patient استشارة → normal rate');
 assert.equal(await fee(aOwn,agM,P1,FOLLOW),600,'own patient متابعة → normal rate');
 // 4) rollback
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202230000_own_patient_rate.rollback.sql','utf8'));
 assert.equal(await fee(aOwn,agM),600,'fee line back to the normal rate');
 assert.ok((await cmd('book',{source:'own_patient',provider_id:P1})).id,'owner check gone');
 assert.equal(+(await con({own_patient_rate:'70'})).own_patient_rate||0,0,'payload trigger gone');
 await db.exec(M);assert.equal(await fee(aOwn,agM),700,'re-apply works');
 console.log('own patient rate sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});

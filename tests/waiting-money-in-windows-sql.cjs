// ci:fast
// 20270104304000: «تسجيل تحصيل» and «تفاصيل» count the services that wait for execution: what the patient still pays and what he paid in advance.
// The setting of tests/helpers/booking-details-db.cjs, with the server's own bodies of the two windows (desk-money-live-defs.json).
const assert=require('node:assert/strict'),boot=require('./helpers/booking-details-db.cjs'),{def,mig,rollback}=require('./helpers/desk-money-db.cjs'),N='waiting_money_in_windows';
(async()=>{const {db,id,as,q,ex,ws,book,seedPaid}=await boot(),R='clinic_reception.';
 await ex(`create schema if not exists ro_inner;create schema if not exists clinic_prices;create or replace function clinic_prices.round_patient(numeric) returns numeric language sql immutable as $$select $1$$;
  alter table ${R}orders add column if not exists discount_granted numeric,add column if not exists t_payer numeric default 0;create table if not exists ${R}line_reliefs(order_id uuid,kind text,status text,percent numeric,reason text,created_by uuid);
  create table t_money(visit_id uuid primary key,credit numeric default 0,held numeric default 0);
  -- stand-ins of the numbers the arrival window reads: the estimate, the entity's part, the extra, the credit and the money held for a visit
  create function ${R}order_patient_estimate(uuid) returns numeric language sql stable as $$select case when status='ordered' then price*quantity-t_payer else 0 end from ${R}orders where id=$1$$;
  create function ${R}order_share(uuid) returns jsonb language sql stable as $$select jsonb_build_object('patient',${R}order_patient_estimate(id),'payer',t_payer,'payer_name',case when t_payer>0 then 'جهة' end) from ${R}orders where id=$1$$;
  create function ${R}order_external_extra(uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create or replace function ${R}credit_for_visit(uuid,uuid,uuid) returns numeric language sql stable as $$select coalesce((select credit from t_money where visit_id=$3),0)$$;
  create or replace function ${R}visit_held(uuid) returns numeric language sql stable as $$select coalesce((select held from t_money where visit_id=$1),0)$$;
  create table if not exists ${R}pre_service_holds(workspace_id uuid,patient_id uuid,visit_id uuid,appointment_id uuid,amount numeric,status text);
  create function ${R}credit_free(uuid,uuid) returns numeric language sql stable as $$select coalesce((select sum(t.credit) from t_money t join ${R}visits v on v.id=t.visit_id where v.patient_id=$2 and v.status='open'),0)$$;
  create function ${R}credit_kept(uuid,uuid,uuid) returns numeric language sql stable as $$select coalesce((select sum(t.credit) from t_money t join ${R}visits v on v.id=t.visit_id where v.patient_id=$2 and v.status='open' and v.id is distinct from $3),0)$$;
  ${def('ro_inner.clinic_reception_booking_details','ro_inner.clinic_reception_collect_review')}`);
 const visit=async(credit,held,lines,st='open')=>{const a=await book('facebook'),ap=(await q(`select * from ${R}appointments where id=$1`,[a]))[0];await q(`update ${R}appointments set status='arrived' where id=$1`,[a]);
  const v=(await q(`insert into ${R}visits(workspace_id,appointment_id,patient_id,opened_by,status) values($1,$2,$3,$4,$5) returning id`,[ws,a,ap.patient_id,id(3),st]))[0].id;await q('insert into t_money values($1,$2,$3)',[v,credit,held]);
  for(const [price,payer] of lines)await q(`insert into ${R}orders(workspace_id,visit_id,service_id,provider_id,quantity,price,discount,snapshot,status,created_by,t_payer) values($1,$2,$3,$4,1,$5,0,'{"name":"كشف","code":"CONSULT"}','ordered',$6,$7)`,[ws,v,ap.service_id,ap.provider_id,price,id(1),payer||0]);
  return {a,v,p:ap.patient_id};};
 const D=async a=>{await as(1);return (await db.query('select ro_inner.clinic_reception_booking_details($1,$2) r',[ws,a])).rows[0].r;},C=async p=>{await as(1);return (await db.query('select ro_inner.clinic_reception_collect_review($1,$2) r',[ws,p])).rows[0].r.totals;};
 await ex('grant usage on schema ro_inner to authenticated;grant execute on all functions in schema ro_inner to authenticated');
 const T=async x=>{const t=(await D(x.a)).totals;return [+t.collected,+t.remaining];},shut=x=>q(`update ${R}visits set status='completed' where id=$1`,[x.v]);
 const owes=await visit(0,0,[[400]]);assert.deepEqual([await T(owes),+(await C(owes.p)).owed],[[0,0],0],'the fault: 400 is owed');
 const fns=()=>q("select p.oid::regprocedure::text f,pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','ro_inner') and p.prokind='f' order by 1"),f0=await fns();
 const paid=await seedPaid(),old=await D(paid);
 await ex(mig(N));await assert.rejects(()=>ex(mig(N)));await db.exec('rollback');
 assert.deepEqual([await T(owes),+(await C(owes.p)).owed],[[0,400],460],'nothing paid (and 60 on the executed visit)');
 const now=await D(paid);assert.equal(+now.totals.advance,0);delete now.totals.advance;now.services.forEach(s=>{assert.equal(+s.external_extra,0);delete s.external_extra;});assert.deepEqual(now,old,'an executed service is exactly as before');await q(`update ${R}visits set status='completed' where appointment_id=$1`,[paid]);await shut(owes);
 const only=async(m,l)=>{const x=await visit(...m,l),t=await T(x),c=await C(x.p),d=await D(x.a);await shut(x);return {t,owed:+c.owed-60,d};};   // 60 = still due on the executed visit above
 assert.deepEqual((r=>[r.t,r.owed])(await only([600,0],[[600]])),[[600,0],0],'600 paid in advance');assert.deepEqual((r=>[r.t,r.owed])(await only([150,0],[[400]])),[[150,250],250]);
 assert.deepEqual((r=>[r.t,r.owed])(await only([0,100],[[400]])),[[100,300],300],'money held for the visit');assert.deepEqual((r=>[r.t,r.owed])(await only([900,0],[[400]])),[[400,0],0],'more credit than the visit needs');
 const l=await only([0,0],[[500,450]]);assert.deepEqual([l.t,l.owed,l.d.insurance.map(x=>[+x.payer_amount,x.entity])],[[0,50],50,[[450,'جهة']]],'a letter');
 const closed=await visit(0,0,[[400]]);await shut(closed);assert.deepEqual(await T(closed),[0,0],'a closed visit: a service that never happened is not owed');
 await as(9);const nurse=(await db.query('select ro_inner.clinic_reception_booking_details($1,$2) r',[ws,owes.a])).rows[0].r;assert.equal(nurse.money_hidden,true);assert.equal('totals' in nurse||'insurance' in nurse,false,'no money role, no amount');
 await ex(rollback(N));assert.deepEqual(await fns(),f0,'the exact old text');
 console.log('PASS the two windows count the services that wait for execution');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});

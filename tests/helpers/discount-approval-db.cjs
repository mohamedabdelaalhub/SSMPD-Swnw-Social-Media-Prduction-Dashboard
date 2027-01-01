// The live-shaped database 20261228140000_reception_discount_approval.sql sits on, on top of a reception boot that already has the booking discounts and the
// payer (helpers/booking-wizard-harness.cjs loads them): the REAL discount chain up to the offers, the REAL exceptional discount and its three follow-ups,
// the REAL decision notices, collect review, direct manager and finance part of the inbox. Stand-ins only for what those files read around them.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),ek=require('./entity-kinds-db.cjs'),relief=require('./line-relief-prereqs.cjs');
const mig=ek.mig,ROOT=path.resolve(__dirname,'..','..');
const cut=(n,a,b)=>{const t=mig(n),i=t.indexOf(a);assert.ok(i>=0,n+': '+a);const j=t.indexOf(b,i);assert.ok(j>=0,n+': '+b);return t.slice(i,j+b.length);};
async function prereq(db,o={}){
 await ek.prereq(db,{payerKind:false,LAB:o.LAB,OFF:o.OFF});await db.exec('reset role');
 await db.exec(`drop table clinic_reception.line_reliefs;
  alter table clinic_people.people add column if not exists admin_id uuid, add column if not exists doctor_key text, add column if not exists manager_id uuid;
  create or replace function public.clinic_review_inbox() returns jsonb language sql stable security definer as $$select case when public.my_admin_id() is null then jsonb_build_object('visible',false) else
    jsonb_build_object('visible',true,'can_review',true,'shifts','[]'::jsonb,'open_shifts','[]'::jsonb,'handovers','[]'::jsonb,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3)) end$$;`);
 await relief(db);
 const run=async n=>{try{await db.exec(mig(n));}catch(e){throw new Error(n+': '+e.message);}};
 await run('20261214170000_exceptional_discount_doctor_waiver');
 await db.exec(`create function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid default null) returns jsonb language sql security definer set search_path=pg_catalog,public as $f$ select '{}'::jsonb $f$;
  create function clinic_finance.doctor_dues(p_doctor text,p_from date,p_to date) returns jsonb language sql stable as $f$ select '{}'::jsonb $f$;`);
 for(const n of ['20261214220000_doctor_waiver_followup','20261215150000_doctor_waiver_rules_a','20261215160000_doctor_waiver_stacking'])await run(n);
 // the unit tiers after a discount (20261223110000) in one line: nearest pound
 await db.exec(`create function clinic_reception.unit_after_discount(p_service uuid,p_price numeric,p_percent numeric) returns numeric language sql stable as $$select case when coalesce(p_percent,0)<=0 then p_price else round(p_price*(1-p_percent/100)) end$$;
  create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));grant select,insert on public.personal_notice_reads to authenticated;`);
 if(!(await db.query("select to_regprocedure('public.personal_home_inbox()') p")).rows[0].p)await db.exec(`create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('notices','[]'::jsonb,'unread',0,'limited',false)$$;grant execute on function public.personal_home_inbox() to authenticated;`);
 await run('20261205430000_request_decision_notices');
 if(!(await db.query("select to_regprocedure('public.clinic_reception_collect_review(uuid,uuid)') p")).rows[0].p)
  await db.exec(cut('20261127140000_review_before_money','create function public.clinic_reception_collect_review(','end $$;')+'grant execute on function public.clinic_reception_collect_review(uuid,uuid) to authenticated;');
 await db.exec(cut('20261220080000_leave_manager_step','create function clinic_people.direct_manager_admin(p_person uuid)','$$;'));
 await run('20261219390000_inbox_finance_3');
}
module.exports={prereq,mig,ROOT};

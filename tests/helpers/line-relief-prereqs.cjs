// Live-shaped prerequisites of 20261214170000 (exceptional discount + doctor waiver) on a PGlite reception database (helpers/reception.cjs
// or helpers/reception-bridge.cjs): the REAL functions cut from their migrations (consult_kind, booking_discount_max, order_is_offer,
// platform_cut, referral_cut, money_scope, report_my_doctor_keys) and the REAL live fee_rate built step by step
// (20261202230000 → 20261210900000 → 20261210910000, md5 prefixes checked against the live ones), plus service_operation's fee line read
// through fee_rate (the 20261202230000 line). Only what this boot lacks is added. Run as the database owner (reset role).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const ROOT=path.resolve(__dirname,'..','..');
const cut=(f,a,b)=>{const dir=path.join(ROOT,'supabase/migrations'),t=fs.readFileSync(path.join(dir,fs.readdirSync(dir).find(n=>n.startsWith(f))),'utf8'),i=t.indexOf(a);assert.ok(i>=0,f+': '+a);const j=t.indexOf(b,i);assert.ok(j>=0,f+': '+b);return t.slice(i,j+b.length);};
module.exports=async function(db){
 const has=async q=>!!(await db.query(q)).rows[0].x;
 await db.exec(`create schema if not exists clinic_finance;create schema if not exists clinic_people;
  alter table clinic_reception.services add column if not exists pricing_evidence jsonb;
  alter table clinic_reception.appointments add column if not exists discount_kind text, add column if not exists payer_kind text, add column if not exists patient_owner_provider_id uuid,
    add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid;
  alter table clinic_reception.providers add column if not exists doctor_key text;
  alter table clinic_reception.doctor_agreements add column if not exists finance_contract_id uuid;
  create table if not exists clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,doctor_name text,service_scope text,valid_from date,valid_to date,rate numeric,status text,created_by uuid);
  alter table clinic_finance.doctor_contracts add column if not exists fee_kind text not null default 'percent', add column if not exists own_patient_rate numeric(8,4);
  create table if not exists clinic_finance.month_end_parties(key text primary key, percent numeric);
  create table if not exists clinic_people.people(id uuid primary key default gen_random_uuid(), admin_id uuid, doctor_key text);`);
 if(!await has("select to_regprocedure('clinic_reception.consult_kind(text)') x"))await db.exec(cut('20261124210000','create function clinic_reception.consult_kind(p_text text)','$$;'));
 if(!await has("select to_regprocedure('clinic_reception.booking_discount_max()') x"))await db.exec(cut('20261121180000','create function clinic_reception.booking_discount_max()','$$;'));
 if(!await has("select to_regprocedure('clinic_reception.order_is_offer(uuid)') x"))await db.exec(cut('20261123200000','create function clinic_reception.order_is_offer(p_order uuid)','$$;'));
 if(!await has("select to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') x"))await db.exec(cut('20261126200000','create function clinic_reception.platform_cut(p_order uuid, p_net numeric)','$$;'));
 if(!await has("select to_regprocedure('clinic_reception.referral_cut(uuid)') x"))await db.exec(cut('20261126200000','create function clinic_reception.referral_cut(p_order uuid)','end $$;'));
 if(!await has("select to_regprocedure('public.money_scope()') x"))await db.exec(cut('20261201140000','create function public.money_scope()','$$;'));
 if(!await has("select to_regprocedure('public.report_my_doctor_keys()') x"))await db.exec(cut('20261120180000','create function public.report_my_doctor_keys()','$$;'));
 const md5=async()=>(await db.query("select left(md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)),8) m")).rows[0].m;
 await db.exec(cut('20261202230000','create function clinic_reception.fee_rate(','$$;'));assert.equal(await md5(),'77ee88f7','PGlite fee_rate == live text before 20261210900000');
 await db.exec(cut('20261210900000','create table clinic_reception.own_case_rate_saved_defs','revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;'));
 assert.equal(await md5(),'30c7653c','PGlite fee_rate == live text before 20261210910000');
 await db.exec(cut('20261210910000','create table clinic_finance.own_case_retro_saved_defs','revoke all on clinic_finance.own_case_retro_saved_defs from public, anon, authenticated;'));
 await db.exec(cut('20261210910000','create table if not exists clinic_finance.own_case_rate_retro','revoke all on clinic_finance.own_case_rate_retro from public, anon, authenticated;'));
 await db.exec(cut('20261210910000','create function clinic_finance.own_case_retro_rate(','$$;'));
 await db.exec(cut('20261210910000','-- ------------------------------------------------------------------------------------------------ fee_rate','revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;'));
 const d=(await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 assert.equal(d.split('*agreement.rate/100,2);').length,2,'one fee line in service_operation');
 await db.exec(d.replace('*agreement.rate/100,2);','*clinic_reception.fee_rate(o.id,agreement.finance_contract_id,agreement.rate)/100,2);'));
 return (await db.query("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).rows[0].d;
};

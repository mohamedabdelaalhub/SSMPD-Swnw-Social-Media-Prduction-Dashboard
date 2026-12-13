// ci:fast
// «إعلان» booking source — the migration 20261213930000 on a small PGlite stand-in (the real chain is proven by tests/ad-booking-source-live-rollback.sql):
// matcher (exact, normalized: case/space/Arabic digits; campaign code or ad name), unknown code never blocks, no code → refused, one lead per phone (no
// duplicate), booking linked to the lead, retry with the same call = one row, other sources untouched, read-only report, rollback file restores the old function.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite();
await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
create table public.admins(id uuid primary key,role text);
create function public.my_admin_id() returns uuid language sql as $$select '00000000-0000-4000-8000-000000000001'::uuid$$;
create function public.has_role(r text) returns boolean language sql as $$select true$$;
create function public.normalize_phone_eg(raw text) returns text language sql immutable as $$select case when raw ~ '^01[0125][0-9]{8}$' then '+2'||raw else raw end$$;
insert into public.admins values('00000000-0000-4000-8000-000000000001','reception');
create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('10000000-0000-4000-8000-000000000001','live');
create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,name text,phone text);
insert into clinic_reception.patients values('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001',null,'مريض تجريبي','01099999991');
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,status text default 'booked',source text);
create table clinic_reception.attributions(appointment_id uuid primary key references clinic_reception.appointments(id),workspace_id uuid,lead_id uuid,source text,evidence text,campaign_id text,adset_id text,ad_id text,notes text,created_by uuid,snapshot jsonb);
create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
create table public.meta_ads_daily(day date,ad_id text,ad_name text,campaign_id text,campaign_name text);
insert into public.meta_ads_daily values(current_date-1,'AD1','فيديو الشكوى','C1','PHY1 | علاج طبيعي'),(current_date-1,'AD2','عرض الشتا','C2','LZF1-F ليزر'),(current_date-3,'AD3','Z','C3','حملة من غير كود'),(current_date-1,'AD4','ريل تقويم','C4','ريل تقويم ولا زراعة — واتساب — ديسمبر 2026'),(current_date-1,'AD5','ريل كانديلا','C5','ليزر كانديلا — رسائل واتساب — ديسمبر 2026'),(current_date-1,'AD6','ريل ليزر ثاني','C6','ليزر ثاني — واتساب — ديسمبر 2026');
create table public.leads(id uuid primary key default gen_random_uuid(),customer_name text not null,phone_raw text,phone_normalized text,source text not null,message_text text,received_at timestamptz default now(),received_by uuid,current_status text not null default 'new',acquisition_type text,meta_ad_id text,meta_campaign_id text,patient_id uuid,patient_type text);
-- the previous command: a stand-in that "books" and returns the id; it fails on unknown keys to prove the wrapper strips them
create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql as $$
declare i uuid;begin if p_payload ? 'ad_code' or p_payload ? 'make_lead' then raise exception 'inner saw ad keys';end if;
 insert into clinic_reception.appointments(workspace_id,patient_id,source) values(p_workspace,(p_payload->>'patient_id')::uuid,p_payload->>'source') returning id into i;return jsonb_build_object('id',i);end $$;
grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
await db.exec(fs.readFileSync('supabase/migrations/20261213930000_ad_booking_source.sql','utf8'));
const W='10000000-0000-4000-8000-000000000001',P='20000000-0000-4000-8000-000000000001';
const book=async(pl,tok)=>{try{return (await db.query('select public.clinic_reception_command($1,$2,$3,$4) r',[W,'book',JSON.stringify({patient_id:P,...pl}),tok||crypto.randomUUID()])).rows[0].r;}catch(e){return {error:e.message,hint:e.hint};}};
const T=()=>crypto.randomUUID();
// no code
let r=await book({source:'ad'});assert.match(r.error,/اكتب كود الإعلان/);
// campaign code, normalized (case + spaces), no lead
r=await book({source:'ad',ad_code:' phy1 '});assert.ok(r.id&&r.ad_code.matched===true&&r.ad_code.lead_id===null,JSON.stringify(r));
let row=(await db.query('select * from clinic_reception.ad_code_bookings where appointment_id=$1',[r.id])).rows[0];assert.equal(row.campaign_id,'C1');assert.equal(row.code_norm,'PHY1');
assert.equal((await db.query('select campaign_id from clinic_reception.attributions where appointment_id=$1',[r.id])).rows[0].campaign_id,'C1');
// code with a dash, and an ad name
r=await book({source:'ad',ad_code:'lzf1-f'});assert.equal(r.ad_code.matched,true);assert.equal(r.ad_code.campaign_name,'LZF1-F ليزر');
r=await book({source:'ad',ad_code:'فيديو الشكوى'});assert.equal(r.ad_code.matched,true);assert.equal((await db.query('select ad_id from clinic_reception.ad_code_bookings where appointment_id=$1',[r.id])).rows[0].ad_id,'AD1');
// unknown code never blocks
r=await book({source:'ad',ad_code:'ZZZ9'});assert.ok(r.id);assert.equal(r.ad_code.matched,false);
// make_lead: creates ONE lead, links the booking
const tok=T();r=await book({source:'ad',ad_code:'PHY1',make_lead:'on'},tok);const l1=r.ad_code.lead_id;assert.ok(l1&&r.ad_code.lead_new===true,JSON.stringify(r));
const ld=(await db.query('select * from public.leads where id=$1',[l1])).rows[0];assert.equal(ld.source,'clinic');assert.equal(ld.acquisition_type,'ad');assert.equal(ld.meta_campaign_id,'C1');assert.equal(ld.phone_normalized,'+201099999991');
assert.equal((await db.query('select lead_id from clinic_reception.attributions where appointment_id=$1',[r.id])).rows[0].lead_id,l1);
// the same mobile again → the SAME lead
const r3=await book({source:'ad',ad_code:'PHY1',make_lead:'true'});assert.equal(r3.ad_code.lead_id,l1);assert.equal(r3.ad_code.lead_new,false);
assert.equal((await db.query("select count(*)::int n from public.leads")).rows[0].n,1,'no duplicate lead');
// unknown code + make_lead → still a lead, booking linked, «كود غير معروف»
const r4=await book({source:'ad',ad_code:'QQQ1',make_lead:'on'});assert.equal(r4.ad_code.matched,false);assert.equal(r4.ad_code.lead_id,l1);
assert.match((await db.query('select notes from clinic_reception.attributions where appointment_id=$1',[r4.id])).rows[0].notes,/كود غير معروف/);
// another source: untouched, extra ad keys are stripped for the inner function (it would have raised)
const r5=await book({source:'phone',ad_code:'PHY1'});assert.ok(r5.id&&!r5.ad_code);assert.equal((await db.query('select count(*)::int n from clinic_reception.ad_code_bookings where appointment_id=$1',[r5.id])).rows[0].n,0);
// free-text names the owner may send: exact campaign name, exact ad name, a unique part; an ambiguous part is NOT guessed
let q=await book({source:'ad',ad_code:'ريل تقويم ولا زراعة — واتساب — ديسمبر 2026'});assert.equal(q.ad_code.matched,true);assert.equal((await db.query('select campaign_id from clinic_reception.ad_code_bookings where appointment_id=$1',[q.id])).rows[0].campaign_id,'C4');
q=await book({source:'ad',ad_code:'ريل كانديلا'});assert.equal(q.ad_code.matched,true);assert.equal((await db.query('select ad_id from clinic_reception.ad_code_bookings where appointment_id=$1',[q.id])).rows[0].ad_id,'AD5');
q=await book({source:'ad',ad_code:'كانديلا'});assert.equal(q.ad_code.matched,true);assert.equal(q.ad_code.campaign_name.includes('كانديلا'),true);
q=await book({source:'ad',ad_code:'واتساب'});assert.equal(q.ad_code.matched,false,'a part that points to several campaigns is not guessed');
q=await book({source:'ad',ad_code:'ليز'});assert.equal(q.ad_code.matched,false,'under 4 characters is never a part-match');
// the read-only report
const rep=(await db.query('select public.ads_code_bookings(current_date-1,current_date+1) r')).rows[0].r;
assert.equal(rep.total,12);assert.equal(rep.unknown,4);assert.equal(rep.with_lead,3);assert.equal(rep.campaigns.find(c=>c.campaign_id==='C1').bookings,4);assert.ok(rep.unknown_codes.some(c=>c.code_typed==='ZZZ9'));
// rollback restores the old function and keeps the history table
await db.exec(fs.readFileSync('supabase/rollbacks/20261213930000_ad_booking_source.rollback.sql','utf8'));
const old=(await db.query("select public.clinic_reception_command($1,'book',$2,$3) r",[W,JSON.stringify({patient_id:P,source:'phone'}),T()])).rows[0].r;assert.ok(old.id);
assert.equal((await db.query("select to_regclass('clinic_reception.ad_code_bookings') t")).rows[0].t!==null,true);
console.log('PASS ad booking source SQL: matcher (normalized, exact, campaign code / ad name), unknown code never blocks, no code refused, one lead per mobile, booking linked, other sources untouched, report, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});

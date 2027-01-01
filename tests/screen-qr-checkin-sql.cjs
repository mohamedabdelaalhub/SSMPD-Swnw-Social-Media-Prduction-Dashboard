// ci:fast
// 20261231970000: «تسجيل الوصول» from the QR on the entrance screen records the arrival (it always failed on an ambiguous name), and the number is found as 01…, +20…, 0020… or in Arabic digits. Real functions, invented rows.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),{JSDOM}=require('./helpers/page-jsdom.cjs'),{make,def,mig,rollback,id,WS}=require('./helpers/patient-safety-db.cjs'),M='screen_qr_checkin';
const D='double precision,double precision,double precision)',S='public.clinic_reception_checkin_static(uuid,text,'+D,C='public.clinic_reception_checkin_candidates(text,'+D,V='public.clinic_reception_checkin_candidates_screen(uuid,text,'+D;
(async()=>{const {db,val,body}=await make(`alter table clinic_reception.workspaces add column owner_id uuid default '${id(11)}',add column created_at timestamptz default now();
 create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;
 create table clinic_reception.settings(id uuid,live_enabled boolean);insert into clinic_reception.settings values('${WS}',true);
 create table clinic_reception.providers(id uuid,name text);create table clinic_reception.services(id uuid,name text);insert into clinic_reception.providers values('${id(21)}','د. أ');insert into clinic_reception.services values('${id(22)}','كشف');
 create table clinic_reception.journey_settings(workspace_id uuid,qr_enabled boolean,location_required boolean,clinic_lat double precision,clinic_lng double precision,radius_meters numeric);insert into clinic_reception.journey_settings values('${WS}',true,true,30,31,150);
 create table clinic_reception.display_sessions(id uuid,revoked_at timestamptz,expires_at timestamptz);create table clinic_reception.display_qr_tokens(token uuid,session_id uuid,workspace_id uuid,expires_at timestamptz);
 insert into clinic_reception.display_sessions values('${id(31)}',null,now()+interval '1 hour');insert into clinic_reception.display_qr_tokens values('${id(32)}','${id(31)}','${WS}',now()+interval '1 minute');
 create table clinic_reception.checkin_tokens(token uuid default gen_random_uuid(),workspace_id uuid,appointment_id uuid,expires_at timestamptz,created_by uuid);
 create function public.clinic_reception_checkin_public(p_token uuid,p_lat double precision,p_lng double precision,p_accuracy double precision) returns jsonb language sql as $$update clinic_reception.appointments a set status='arrived' from clinic_reception.checkin_tokens t where t.token=p_token and a.id=t.appointment_id returning jsonb_build_object('ok',true,'appointment_id',a.id)$$;
 insert into clinic_reception.patients(id,workspace_id,name,phone) values('${id(41)}','${WS}','مريضة تجربة','01000000001'),('${id(42)}','${WS}','مريض تجربة','01000000002');
 insert into clinic_reception.appointments(id,workspace_id,patient_id,provider_id,service_id) values('${id(51)}','${WS}','${id(41)}','${id(21)}','${id(22)}'),('${id(52)}','${WS}','${id(42)}','${id(21)}','${id(22)}');
 ${def('phone_key','clinic_reception_checkin_static','clinic_reception_checkin_candidates','clinic_reception_checkin_candidates_screen')}`);
 const press=(a,ph)=>val('select public.clinic_reception_checkin_static($1,$2,30,31,5)',[a,ph]),find=async(ph,lat=30)=>(await val('select public.clinic_reception_checkin_candidates_screen($1,$2,$3,31,5)',[id(32),ph,lat])).map(x=>x.appointment_id);
 await assert.rejects(()=>press(id(51),'01000000001'),/ambiguous/,'the fault exists before the migration');assert.deepEqual(await find('+201000000001'),[]);
 const all=async()=>(await Promise.all([S,C,V].map(body))).join('\n'),before=await all();await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 for(const f of ['01000000001','+201000000001','00201000000001','0100 000 0001','1000000001'])assert.deepEqual(await find(f),[id(51)],f);
 for(const f of ['01000000003','0000001',''])assert.deepEqual(await find(f),[],'no booking for «'+f+'»');await assert.rejects(()=>find('01000000001',31),/خارج نطاق/);
 assert.equal((await val("select public.clinic_reception_checkin_candidates('+201000000001',30,31,5)")).length,1,'the search without a screen compares the same way');
 for(const f of ['01000000002','0000001',null])await assert.rejects(()=>press(id(51),f),/لم نجد حجز اليوم/,'another number');assert.equal(await val('select status from clinic_reception.appointments where id=$1',[id(51)]),'booked');
 assert.deepEqual(await press(id(51),'+201000000001'),{ok:true,appointment_id:id(51)});assert.equal(await val('select status from clinic_reception.appointments where id=$1',[id(51)]),'arrived');
 await db.query("update clinic_reception.appointments set status='cancelled' where id=$1",[id(52)]);await assert.rejects(()=>press(id(52),'01000000002'),/لم نجد حجز اليوم/);
 await db.exec(rollback(M));assert.equal(await all(),before,'rollback letter for letter');await db.close();
 // the page: Arabic digits are turned to 0-9 before the search
 const HTML=fs.readFileSync(path.join(__dirname,'../patient-checkin.html'),'utf8'),w=new JSDOM(HTML.replace(/<script[\s\S]*?<\/script>/g,''),{url:'https://x.test/patient-checkin.html?screen='+id(32),runScripts:'outside-only'}).window,calls=[];
 w.supabase={createClient:()=>({rpc:(n,a)=>{calls.push([n,a.p_phone]);return Promise.resolve({data:[],error:null});}})};Object.defineProperty(w.navigator,'geolocation',{value:{getCurrentPosition:ok=>ok({coords:{latitude:30,longitude:31,accuracy:5}})}});
 w.eval(HTML.slice(HTML.lastIndexOf('<script>')+8,HTML.lastIndexOf('</script>')));w.document.querySelector('[data-phone]').value='٠١٠٠٠٠٠٠٠٠١';w.document.querySelector('[data-find]').click();await new Promise(r=>setTimeout(r,30));
 assert.deepEqual(calls,[['clinic_reception_checkin_candidates_screen','01000000001']]);
 console.log('PASS screen QR check-in: the arrival is recorded, the number is found however it is typed, wrong number / place / cancelled booking refused, rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});

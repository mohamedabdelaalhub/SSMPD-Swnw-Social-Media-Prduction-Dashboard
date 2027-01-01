// ci:fast
// 20270104120000: «احجز للمريض» never opens on another person's file by the phone alone. Real clinic_reception_prepare_lead, invented rows (one family phone).
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS,N1}=require('./helpers/patient-safety-db.cjs'),M='lead_booking_who',F='public.clinic_reception_prepare_lead(uuid,jsonb)';
(async()=>{const {db,as,val,body}=await make(`create schema psychcare;
 create function public.can_access_leads() returns boolean language sql stable as $$select public.my_admin_id() is not null$$;create function public.patient_branch_ok(b uuid) returns boolean language sql stable as $$select b is distinct from '${id(99)}'$$;
 create table public.patients(id uuid primary key default gen_random_uuid(),full_name text,phone text,phone_normalized text,age integer,status text default 'active',patient_code text default 'P-'||left(gen_random_uuid()::text,8),branch_id uuid,created_by uuid,created_at timestamptz default clock_timestamp());
 create table public.leads(id uuid primary key default gen_random_uuid(),customer_name text,phone_raw text,phone_normalized text,assigned_to uuid,patient_id uuid,patient_type text);
 create table clinic_reception.settings(id boolean default true,live_enabled boolean default true);insert into clinic_reception.settings default values;
 create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
 create function clinic_reception.access(uuid,text) returns void language sql as $$select null::void$$;
 create function psychcare.check_basics(n text,ph text,a integer) returns void language plpgsql as $$begin if a is null then raise exception 'سن المريض مطلوب'; end if; end$$;
 create function public.clinic_reception_command(uuid,text,p jsonb,uuid) returns jsonb language sql as $$select jsonb_build_object('id',p->>'patient_id')$$;
 update public.admins set role='reception';${def('name','phone','clinic_reception_prepare_lead')}`);
 const pat=(name,ph='01000000001',age=30,status='active',branch=null)=>val('insert into patients(full_name,phone,age,status,branch_id) values($1,$2,$3,$4,$5) returning id',[name,ph,age,status,branch]);
 const lead=(name,link=null,ph='01000000001',type=link?'existing':'new')=>val('insert into leads(customer_name,phone_raw,patient_id,patient_type) values($1,$2,$3,$4) returning id',[name,ph,link,type]);
 const book=(l,d={})=>val('select '+F.replace('uuid,jsonb','$1,$2'),[l,JSON.stringify(d)]),row=async l=>(await db.query('select patient_id,patient_type from leads where id=$1',[l])).rows[0];
 const mum=await pat('أم تجربة أولى');await as(N1);let l=await lead('ابن تجربة تاني',mum);
 assert.equal((await book(l)).patient_id,mum,'the fault exists before the migration');
 const before=await body(F);await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 // same name (whole, first words, other spelling of the letters) → straight on, no question
 for(const n of ['أم تجربة أولى','ام  تجربة اولي','أم تجربة','أم تجربة أولى رابع']){l=await lead(n,mum);const r=await book(l);assert.equal(r.needs_details,false,n);assert.equal(r.patient_id,mum);}
 // another name → asked, nothing written
 l=await lead('ابن تجربة تاني',mum);let r=await book(l);assert.equal(r.ask_who,true);assert.equal(r.needs_details,true,'an old page shows the details form');assert.equal(r.patient_id,null);assert.equal(r.full_name,'ابن تجربة تاني');
 assert.deepEqual(r.files.map(f=>[f.patient_id,f.linked,f.fits]),[[mum,true,false]]);assert.deepEqual(await row(l),{patient_id:mum,patient_type:'existing'});
 // the person says: this file
 r=await book(l,{patient_id:mum});assert.equal(r.needs_details,false);assert.equal(r.patient_id,mum);
 // the person says: somebody else → a new file, the lead moves to it
 l=await lead('ابن تجربة تاني',mum);await assert.rejects(()=>book(l,{full_name:'ابن تجربة تاني',phone:'01000000001',age:'',patient_id:null}),/سن المريض/);
 r=await book(l,{full_name:'ابن تجربة تاني',phone:'01000000001',age:'9',patient_id:null});const son=r.patient_id;assert.equal(r.created,true);assert.notEqual(son,mum);assert.deepEqual(await row(l),{patient_id:son,patient_type:'new'});assert.equal(await val('select full_name from patients where id=$1',[mum]),'أم تجربة أولى');
 assert.equal((await book(l)).patient_id,son,'the next booking knows him');
 // two files on the phone: one carries the name → it, though the link is to the other; none → both offered; one of them picked
 l=await lead('ابن تجربة تاني',mum);assert.equal((await book(l)).patient_id,son);l=await lead('عميل');r=await book(l);assert.equal(r.ask_who,true);assert.deepEqual(r.files.map(f=>f.patient_id),[mum,son]);
 assert.equal((await book(l,{patient_id:son})).patient_id,son);assert.deepEqual(await row(l),{patient_id:son,patient_type:'existing'});
 // two files with the same name: the linked one, else asked
 const twin=await pat('ابن تجربة تاني');l=await lead('ابن تجربة تاني',twin);assert.equal((await book(l)).patient_id,twin);l=await lead('ابن تجربة تاني');assert.equal((await book(l)).ask_who,true);
 // a picked file with no age → the details form on that file
 const old=await pat('خال تجربة تالت','01000000002',null);l=await lead('شخص آخر',null,'01000000002');assert.equal((await book(l)).ask_who,true);r=await book(l,{patient_id:old});assert.equal(r.needs_details,true);assert.equal(r.ask_who,undefined);assert.equal(r.patient_id,old);
 // neighbours: no file → the old details form; a file of another branch or an archived one on the phone is not offered; a linked archived file still stops
 l=await lead('عميل جديد تجربة',null,'01000000003');r=await book(l);assert.equal(r.needs_details,true);assert.equal(r.ask_who,undefined);await pat('فرع تاني تجربة','01000000003',30,'active',id(99));const gone=await pat('ملف قديم تجربة','01000000003',30,'archived');assert.equal((await book(l)).ask_who,undefined);
 l=await lead('ملف قديم تجربة',gone,'01000000003');await assert.rejects(()=>book(l),/غير متاح/);await as('');await assert.rejects(()=>book(l),/صلاحية/);
 await db.exec(rollback(M));assert.equal(await body(F),before,'rollback letter for letter');await db.close();
 // the screen: the question is shown, the answer decides, nothing is booked before it
 const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),path=require('path'),SRC=fs.readFileSync(path.join(__dirname,'../assets/js/reception/reception-workspace.js'),'utf8'),wait=()=>new Promise(r=>setTimeout(r,30));
 const screen=async()=>{const w=new JSDOM('<button data-goto="reception_services"></button>',{url:'https://example.test/?frame=1',runScripts:'outside-only'}).window,D=w.document,calls=[];let opened=0;D.querySelector('button').onclick=()=>opened++;w.SSMPDAuth={currentAdmin:{id:'staff'}};w.SSMPDRoles={canSeeTab:()=>true};
  w.SSMPDDb={receptionPrepareLead:async(x,d)=>{calls.push(JSON.parse(JSON.stringify(d)));return d.patient_id||d.age?{needs_details:false,workspace:'live',reception_patient_id:'r'}:{needs_details:true,ask_who:true,workspace:'live',full_name:'ابن <b>تجربة</b>',phone:'01000000001',files:[{patient_id:'mum',full_name:'أم تجربة',patient_code:'P-1',age:40,linked:true}]};}};
  w.eval(SRC);await w.SSMPDReception.openForLead('lead');const go=async v=>{D.querySelector('.rx-modal [name="who"][value="'+v+'"]').checked=true;D.querySelector('.rx-modal form').dispatchEvent(new w.Event('submit',{cancelable:true}));await wait();};return {w,D,calls,go,opened:()=>opened};};
 let s=await screen();assert.match(s.D.querySelector('.rx-modal').textContent,/الحجز لمين؟[\s\S]*ابن <b>تجربة<\/b>[\s\S]*أم تجربة — P-1 — 40 سنة/);assert.equal(s.opened(),0);await s.go('mum');assert.deepEqual(s.calls,[{},{patient_id:'mum'}]);assert.equal(s.opened(),1);
 s=await screen();await s.go('other');assert.equal(s.opened(),0);const f=s.D.querySelector('.rx-modal form');assert.equal(f.elements.full_name.value,'ابن <b>تجربة</b>');f.elements.age.value='9';f.dispatchEvent(new s.w.Event('submit',{cancelable:true}));await wait();assert.equal(s.calls[1].patient_id,null);assert.equal(s.opened(),1);
 console.log('PASS booking from a lead: same name goes on, another name is asked, the answer decides the file, rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
